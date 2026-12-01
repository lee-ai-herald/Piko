import Cocoa
import SwiftUI

@MainActor
final class QuickNotesStore: ObservableObject {
    static let shared = QuickNotesStore(baseDirectory: AppStoragePaths.applicationSupportDirectory)

    @Published private(set) var notes: [QuickNoteItem] = []
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?
    @Published var selectedNoteId: UUID?
    @Published var lastCopiedNoteId: UUID?

    /// Tracks which editor instance originated the most recent mutation to a note so that
    /// the originating `NSTextView` skips redundant reloads while the paired window syncs full RTF.
    private(set) var lastEditOriginByNoteId: [UUID: UUID] = [:]

    private var copiedToastWork: DispatchWorkItem?
    private var pendingSave: Task<Void, Never>?
    private var unsavedRevision: UUID?
    private var deletedImages: Set<String> = []
    private var editorFlushHandlers: [UUID: () -> Void] = [:]
    private let ioQueue = DispatchQueue(label: "piko.notes.io", qos: .utility)
    private let notesFileURL: URL
    private let imagesDirectory: URL
    private let imageCache = NSCache<NSString, NSImage>()
    private static let maxImageEdgePixels: CGFloat = 2400

    init(baseDirectory: URL) {
        self.notesFileURL = baseDirectory.appendingPathComponent("quick_notes.json")
        let imgDir = baseDirectory.appendingPathComponent("NoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        self.imagesDirectory = imgDir
        self.imageCache.countLimit = 60
        loadFromDisk()
    }

    var sortedNotes: [QuickNoteItem] {
        notes.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            if lhs.manualOrder != rhs.manualOrder {
                if let left = lhs.manualOrder, let right = rhs.manualOrder { return left < right }
                return lhs.manualOrder == nil
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    var selectedNote: QuickNoteItem? {
        if let selectedNoteId, let found = notes.first(where: { $0.id == selectedNoteId }) {
            return found
        }
        return sortedNotes.first
    }

    @discardableResult
    func createNote(
        title: String = "",
        content: String = "",
        colorTag: NoteColorTag? = nil
    ) -> QuickNoteItem? {
        guard loadError == nil else { return nil }
        let note = QuickNoteItem(
            title: title,
            content: content,
            colorTag: colorTag ?? UserPreferences.shared.defaultNoteColorTag
        )
        if notes.contains(where: { $0.manualOrder != nil }) {
            applyManualOrder([note] + sortedNotes)
        } else {
            notes.insert(note, at: 0)
        }
        selectedNoteId = note.id
        scheduleSave(immediate: true)
        return note
    }

    func moveNote(_ id: UUID, relativeTo target: UUID, after: Bool) {
        var ordered = sortedNotes
        guard id != target,
              let from = ordered.firstIndex(where: { $0.id == id }),
              let to = ordered.firstIndex(where: { $0.id == target }) else { return }
        var moved = ordered.remove(at: from)
        let insertAt = to - (from < to ? 1 : 0) + (after ? 1 : 0)
        guard insertAt != from else { return }
        // Crossing into a pin group adopts its status. Either status fits at the boundary.
        if insertAt < ordered.count && ordered[insertAt].isPinned {
            moved.isPinned = true
        } else if insertAt > 0 && !ordered[insertAt - 1].isPinned {
            moved.isPinned = false
        }
        ordered.insert(moved, at: insertAt)
        applyManualOrder(ordered)
        scheduleSave(immediate: true)
    }

    private func applyManualOrder(_ ordered: [QuickNoteItem]) {
        notes = ordered.enumerated().map { index, note in
            var ranked = note
            ranked.manualOrder = index
            return ranked
        }
    }

    func updateNote(
        id: UUID,
        title: String? = nil,
        content: String? = nil,
        rtfData: Data?? = nil,
        imageFileNames: [String]? = nil,
        colorTag: NoteColorTag? = nil,
        originEditorId: UUID? = nil
    ) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var changed = false
        var bodyChanged = false
        if let title, notes[index].title != title {
            notes[index].title = title
            changed = true
        }
        if let content, notes[index].content != content {
            notes[index].content = content
            changed = true
            bodyChanged = true
        }
        if let rtfData, notes[index].rtfData != rtfData {
            notes[index].rtfData = rtfData
            changed = true
            bodyChanged = true
        }
        if let imageFileNames, notes[index].imageFileNames != imageFileNames {
            notes[index].imageFileNames = imageFileNames
            changed = true
            bodyChanged = true
        }
        if let colorTag, notes[index].colorTag != colorTag {
            notes[index].colorTag = colorTag
            changed = true
        }
        if changed {
            if bodyChanged {
                notes[index].revision += 1
                if let originEditorId {
                    lastEditOriginByNoteId[id] = originEditorId
                } else {
                    lastEditOriginByNoteId.removeValue(forKey: id)
                }
            }
            notes[index].updatedAt = Date()
            scheduleSave(immediate: !bodyChanged)
        }
    }

    func togglePin(id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].isPinned.toggle()
        scheduleSave(immediate: true)
    }

    func deleteNote(id: UUID) {
        let removedImages = notes.first(where: { $0.id == id })?.imageFileNames ?? []
        notes.removeAll { $0.id == id }
        lastEditOriginByNoteId.removeValue(forKey: id)
        if selectedNoteId == id {
            selectedNoteId = sortedNotes.first?.id
        }
        deletedImages.formUnion(removedImages)
        scheduleSave(immediate: true)
    }

    // MARK: - Inline Note Images

    func imageURL(for fileName: String) -> URL {
        imagesDirectory.appendingPathComponent(fileName)
    }

    func image(for fileName: String) -> NSImage? {
        let key = fileName as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        let url = imageURL(for: fileName)
        guard let loaded = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(loaded, forKey: key)
        return loaded
    }

    /// Caches the image immediately for 0ms paste responsiveness and writes the PNG asynchronously on serial `ioQueue`.
    func storeImage(_ rawImage: NSImage, rawPNGData: Data? = nil) -> (fileName: String, image: NSImage)? {
        guard rawImage.size.width > 0, rawImage.size.height > 0 else { return nil }

        let (displayImage, pngBytes, cgForAsyncPNG) = Self.prepareImageForStorage(
            rawImage,
            rawPNGData: rawPNGData,
            maxEdgePixels: Self.maxImageEdgePixels
        )
        let fileName = "\(UUID().uuidString).png"
        let fileURL = imageURL(for: fileName)
        imageCache.setObject(displayImage, forKey: fileName as NSString)

        if let pngBytes {
            ioQueue.async {
                try? pngBytes.write(to: fileURL, options: .atomic)
            }
        } else if let cgForAsyncPNG {
            ioQueue.async {
                let rep = NSBitmapImageRep(cgImage: cgForAsyncPNG)
                guard let encoded = rep.representation(using: .png, properties: [:]) else { return }
                try? encoded.write(to: fileURL, options: .atomic)
            }
        } else if let tiff = displayImage.tiffRepresentation {
            ioQueue.async {
                guard let rep = NSBitmapImageRep(data: tiff),
                      let encoded = rep.representation(using: .png, properties: [:]) else { return }
                try? encoded.write(to: fileURL, options: .atomic)
            }
        }
        return (fileName, displayImage)
    }

    private func cleanupOrphanedImagesAsync() {
        let referenced = Set(notes.flatMap(\.imageFileNames))
        let imgDir = imagesDirectory
        ioQueue.async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: imgDir, includingPropertiesForKeys: nil) else { return }
            for file in files where Self.isManagedImage(file.lastPathComponent) && !referenced.contains(file.lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }
    }

    nonisolated private static func isManagedImage(_ name: String) -> Bool {
        name.hasSuffix(".png") && UUID(uuidString: String(name.dropLast(4))) != nil
    }

    nonisolated private static func prepareImageForStorage(
        _ image: NSImage,
        rawPNGData: Data?,
        maxEdgePixels: CGFloat
    ) -> (NSImage, Data?, CGImage?) {
        // Determine backing pixel dimensions so Retina screenshots stay sharp without exploding file sizes.
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return (image, rawPNGData, nil)
        }

        let pxW = CGFloat(cgImage.width)
        let pxH = CGFloat(cgImage.height)
        let maxDim = max(pxW, pxH)

        if maxDim <= maxEdgePixels {
            // Keep original PNG bytes when already compact; defer TIFF->PNG encoding to `ioQueue`.
            let pointSize = (image.size.width > 0 && image.size.height > 0)
                ? image.size
                : NSSize(width: pxW, height: pxH)
            let normalized = NSImage(cgImage: cgImage, size: pointSize)
            return (normalized, rawPNGData, rawPNGData == nil ? cgImage : nil)
        }

        let scale = maxEdgePixels / maxDim
        let newW = max(1, Int((pxW * scale).rounded()))
        let newH = max(1, Int((pxH * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: newW,
            pixelsHigh: newH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return (image, rawPNGData, rawPNGData == nil ? cgImage : nil)
        }
        rep.size = NSSize(width: CGFloat(newW), height: CGFloat(newH))

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            NSImage(cgImage: cgImage, size: NSSize(width: pxW, height: pxH)).draw(
                in: NSRect(x: 0, y: 0, width: CGFloat(newW), height: CGFloat(newH)),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let downscaled = NSImage(size: NSSize(width: CGFloat(newW) / 2, height: CGFloat(newH) / 2))
        downscaled.addRepresentation(rep)
        return (downscaled, nil, rep.cgImage)
    }

    func registerEditorFlushHandler(id: UUID, handler: @escaping () -> Void) {
        editorFlushHandlers[id] = handler
    }

    func unregisterEditorFlushHandler(id: UUID) {
        editorFlushHandlers.removeValue(forKey: id)
    }

    func flushActiveEditors() {
        for handler in Array(editorFlushHandlers.values) {
            handler()
        }
    }

    func copyNote(_ note: QuickNoteItem) {
        flushActiveEditors()
        let latest = notes.first(where: { $0.id == note.id }) ?? note
        let text = latest.fullCopyableText
        guard !text.isEmpty else { return }
        writeToPasteboardAndToast(text, noteId: latest.id)
    }

    func copyNoteAsMarkdown(_ note: QuickNoteItem) {
        flushActiveEditors()
        let latest = notes.first(where: { $0.id == note.id }) ?? note
        let bodyMd = NoteMarkdownConverter.markdownSource(
            for: latest,
            imageURLResolver: { [weak self] name in
                self?.imageURL(for: name)
            }
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = latest.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined: String
        if trimmedTitle.isEmpty {
            combined = bodyMd
        } else if bodyMd.isEmpty {
            combined = "# \(trimmedTitle)"
        } else {
            combined = "# \(trimmedTitle)\n\n\(bodyMd)"
        }
        guard !combined.isEmpty else { return }
        writeToPasteboardAndToast(combined, noteId: latest.id)
    }

    func flushPendingSave() {
        flushActiveEditors()
        pendingSave?.cancel()
        pendingSave = nil
        if let revision = unsavedRevision {
            persist(revision, synchronously: true)
        } else {
            // A queued image encoding job can outlive the text debounce.
            ioQueue.sync {}
        }
    }

    private func writeToPasteboardAndToast(_ text: String, noteId: UUID) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        lastCopiedNoteId = noteId
        copiedToastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                if self?.lastCopiedNoteId == noteId {
                    self?.lastCopiedNoteId = nil
                }
            }
        }
        copiedToastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    // MARK: - Persistence

    func retryLoad() {
        if loadError != nil { loadFromDisk() }
    }

    private func loadFromDisk() {
        do {
            let data = try Data(contentsOf: notesFileURL)
            notes = try JSONDecoder().decode([QuickNoteItem].self, from: data)
            cleanupOrphanedImagesAsync()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // First launch has no index. Its absence cannot prove existing images are orphans.
        } catch {
            loadError = error.localizedDescription
            return
        }
        loadError = nil
        selectedNoteId = sortedNotes.first?.id
    }

    private func scheduleSave(immediate: Bool) {
        pendingSave?.cancel()
        let revision = UUID()
        unsavedRevision = revision
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: immediate ? 50_000_000 : 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingSave = nil
            self.persist(revision, synchronously: false)
        }
    }

    private func persist(_ revision: UUID, synchronously: Bool) {
        let snapshot = notes
        let removed = deletedImages
        let urls = removed.subtracting(snapshot.flatMap(\.imageFileNames))
            .filter(Self.isManagedImage).map { imageURL(for: $0) }
        let url = notesFileURL
        let write: @Sendable () -> String? = {
            do {
                try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                for image in urls { try? FileManager.default.removeItem(at: image) }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if synchronously {
            didSave(revision, error: ioQueue.sync(execute: write))
        } else {
            ioQueue.async { [weak self] in
                let error = write()
                Task { @MainActor in self?.didSave(revision, error: error) }
            }
        }
    }

    private func didSave(_ revision: UUID, error: String?) {
        guard revision == unsavedRevision else { return }
        if saveError != error { saveError = error }
        if error == nil {
            unsavedRevision = nil
            deletedImages.removeAll()
        }
    }
}
