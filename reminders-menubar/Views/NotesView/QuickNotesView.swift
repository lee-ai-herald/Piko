import SwiftUI
import UniformTypeIdentifiers

// MARK: - Full Workspace Quick Notes View (随笔记事)

@MainActor
struct QuickNotesView: View {
    var isActiveTab: Bool = true

    @ObservedObject private var store = QuickNotesStore.shared
    @State private var searchText = ""
    @State private var showPinnedOnly = false
    @State private var compactShowingEditor = false

    private var filteredNotes: [QuickNoteItem] {
        let base = showPinnedOnly ? store.sortedNotes.filter(\.isPinned) : store.sortedNotes
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }
        return base.filter { $0.searchableText.lowercased().contains(query) }
    }

    private var activeNote: QuickNoteItem? {
        if let id = store.selectedNoteId, let found = store.notes.first(where: { $0.id == id }) {
            return found
        }
        return filteredNotes.first ?? store.sortedNotes.first
    }

    var body: some View {
        GeometryReader { geo in
            if let error = store.loadError {
                NotesLoadErrorView(message: error, retry: store.retryLoad)
            } else if geo.size.width >= 520 {
                let sidebarWidth = max(210, min(268, geo.size.width * 0.34))
                HStack(spacing: 0) {
                    noteListSidebar(isCompactMode: false)
                        .frame(width: sidebarWidth)

                    Divider().opacity(0.42)

                    if let note = activeNote {
                        NoteEditorPane(note: note, isMiniMode: false, isActiveTab: isActiveTab, onBackToList: nil)
                            .id(note.id)
                    } else {
                        emptyEditorPlaceholder
                    }
                }
            } else {
                if compactShowingEditor, let note = activeNote {
                    NoteEditorPane(note: note, isMiniMode: false, isActiveTab: isActiveTab) {
                        compactShowingEditor = false
                    }
                    .id(note.id)
                } else {
                    noteListSidebar(isCompactMode: true)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = store.saveError {
                NotesSaveErrorView(message: message, retry: store.flushPendingSave)
            }
        }
        .onAppear {
            if store.selectedNoteId == nil {
                store.selectedNoteId = store.sortedNotes.first?.id
            }
        }
    }

    private func noteListSidebar(isCompactMode: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)

                        TextField("搜索随笔…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                    Button {
                        showPinnedOnly.toggle()
                    } label: {
                        Image(systemName: showPinnedOnly ? "pin.fill" : "pin")
                            .font(.system(size: 11))
                            .foregroundColor(showPinnedOnly ? NoteColorTag.yellow.accentColor : .secondary)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(showPinnedOnly ? NoteColorTag.yellow.accentColor.opacity(0.15) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showPinnedOnly ? "显示全部随笔" : "只看已置顶")
                }

                Button {
                    searchText = ""
                    showPinnedOnly = false
                    guard let created = store.createNote() else { return }
                    store.selectedNoteId = created.id
                    if isCompactMode {
                        compactShowingEditor = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11, weight: .semibold))
                        Text("新建便签随笔")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(NoteColorTag.yellow.accentColor)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            Divider().opacity(0.38)

            if filteredNotes.isEmpty {
                let emptyTitle: String = {
                    if !searchText.isEmpty { return "没有找到匹配的随笔" }
                    return showPinnedOnly ? "暂无已置顶随笔" : "暂无随笔记录"
                }()
                let emptySubtitle: String = {
                    if !searchText.isEmpty { return "换个关键词试试" }
                    return showPinnedOnly ? "点击便签右上角图钉可置顶常用便签" : "点击上方按钮新建一张便签"
                }()
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: showPinnedOnly && searchText.isEmpty ? "pin" : "note.text")
                        .font(.system(size: 24))
                        .foregroundColor(.secondary.opacity(0.55))
                    Text(emptyTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.primary)
                    Text(emptySubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredNotes) { note in
                            QuickNoteCardRow(
                                note: note,
                                isSelected: activeNote?.id == note.id && !isCompactMode
                            ) {
                                store.selectedNoteId = note.id
                                if isCompactMode {
                                    compactShowingEditor = true
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                }
            }
        }
        .background(Color.primary.opacity(0.015))
    }

    private var emptyEditorPlaceholder: some View {
        VStack(spacing: 12) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(NoteColorTag.yellow.accentColor.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: "note.text.badge.plus")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(NoteColorTag.yellow.accentColor)
            }

            Text("随时记录灵感与备忘")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)

            Text("像桌面便签一样，记录临时信息、会议要点、常用命令或草稿，自动保存不丢失。")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)

            Button {
                guard let created = store.createNote() else { return }
                store.selectedNoteId = created.id
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text("写下第一条随笔")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(NoteColorTag.yellow.accentColor))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

private struct NotesSaveErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack {
            Text("随笔尚未保存").help(message)
            Button("重试", action: retry)
        }
        .font(.caption)
        .padding(5)
    }
}

private struct NotesLoadErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("随笔文件读取失败").font(.headline)
            Text(message).font(.caption).foregroundColor(.secondary)
            Button("重新读取", action: retry)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar Note Card Row

@MainActor
private struct QuickNoteCardRow: View {
    let note: QuickNoteItem
    let isSelected: Bool
    let onSelect: () -> Void

    @ObservedObject private var store = QuickNotesStore.shared
    @State private var isHovered = false
    @State private var rowHeight: CGFloat = 0
    @State private var dropAfter: Bool?

    private var isJustCopied: Bool {
        store.lastCopiedNoteId == note.id
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(note.colorTag.accentColor)
                .frame(width: 3)
                .padding(.vertical, 5)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5))
                            .foregroundColor(note.colorTag.accentColor)
                    }

                    Text(note.displayTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // Fixed-size trailing slot with opacity-only swap guarantees 0.0px hover jitter.
                    ZStack(alignment: .trailing) {
                        Text("已复制")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.green)
                            .opacity(isJustCopied ? 1 : 0)

                        HStack(spacing: 3) {
                            Button {
                                store.copyNote(note)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 18, height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("复制全文")

                            Button {
                                store.deleteNote(id: note.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .frame(width: 18, height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("删除随笔")
                        }
                        .opacity(!isJustCopied && isHovered ? 1 : 0)
                        .allowsHitTesting(!isJustCopied && isHovered)
                    }
                    .frame(width: 40, height: 18, alignment: .trailing)
                }
                .frame(height: 18)

                Text(note.previewText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 5) {
                    Text(note.relativeTimeText)
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary.opacity(0.8))

                    if note.characterCount > 0 {
                        Text("· \(note.characterCount) 字")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }

                    if !note.imageFileNames.isEmpty {
                        HStack(spacing: 2) {
                            Image(systemName: "photo")
                                .font(.system(size: 8.5))
                            Text("\(note.imageFileNames.count)")
                                .font(.system(size: 9.5, design: .monospaced))
                        }
                        .foregroundColor(.secondary.opacity(0.78))
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(
                    isSelected
                        ? note.colorTag.accentColor.opacity(0.16)
                        : (isHovered ? note.colorTag.accentColor.opacity(0.12) : note.colorTag.cardTint)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(
                    isSelected ? note.colorTag.accentColor.opacity(0.65) : note.colorTag.borderTint,
                    lineWidth: isSelected ? 1.15 : 0.75
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .transaction { $0.animation = nil }
        .contextMenu {
            Button(note.isPinned ? "取消置顶" : "置顶便签") {
                store.togglePin(id: note.id)
            }
            Menu("切换便签颜色") {
                ForEach(NoteColorTag.allCases) { color in
                    Button {
                        store.updateNote(id: note.id, colorTag: color)
                    } label: {
                        HStack {
                            Text(color.title)
                            if note.colorTag == color {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Button("复制全文") {
                store.copyNote(note)
            }
            Button("复制为 Markdown") {
                store.copyNoteAsMarkdown(note)
            }
            Button("添加到规划板") {
                store.flushActiveEditors()
                let latest = store.notes.first(where: { $0.id == note.id }) ?? note
                let text = latest.fullCopyableText
                guard !text.isEmpty else { return }
                guard RemindersService.shared.isAuthorized else {
                    AppDelegate.shared?.openRemindersPermissionFlow()
                    return
                }
                guard !PinnedRemindersStore.shared.allCalendarsExcluded else { return }
                PinnedRemindersStore.shared.quickCreateFromSelection(text, splitByLine: false)
            }
            Divider()
            Button("删除随笔", role: .destructive) {
                store.deleteNote(id: note.id)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { rowHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { rowHeight = $0 }
        })
        .overlay(alignment: dropAfter == true ? .bottom : .top) {
            if dropAfter != nil {
                Capsule().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false)
            }
        }
        .onDrag { NoteCardDrop.provider(for: note.id) }
        .onDrop(of: [NoteCardDrop.type], delegate: NoteCardDrop(
            target: note.id, height: rowHeight, dropAfter: $dropAfter, store: store
        ))
        .help("拖到另一张卡片的上半部或下半部排序。拖入置顶区可置顶")
    }
}

private struct NoteCardDrop: DropDelegate {
    static let type = UTType(exportedAs: "br.com.damascenorafael.reminders-menubar.note-card")
    let target: UUID
    let height: CGFloat
    @Binding var dropAfter: Bool?
    let store: QuickNotesStore

    static func provider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    func dropEntered(info: DropInfo) {
        dropAfter = info.location.y >= height / 2
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropAfter = info.location.y >= height / 2
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropAfter = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        dropAfter = nil
        guard let provider = info.itemProviders(for: [Self.type]).first else { return false }
        let after = info.location.y >= height / 2
        provider.loadDataRepresentation(forTypeIdentifier: Self.type.identifier) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
            Task { @MainActor in store.moveNote(id, relativeTo: target, after: after) }
        }
        return true
    }
}

// MARK: - Sticky Note Editor Pane (Shared between Full & Mini Views)

@MainActor
private struct NoteEditorPane: View {
    let note: QuickNoteItem
    let isMiniMode: Bool
    let isActiveTab: Bool
    let onBackToList: (() -> Void)?
    var onCreateNote: (() -> Void)? = nil

    @ObservedObject private var store = QuickNotesStore.shared
    @ObservedObject private var userPreferences = UserPreferences.shared
    /// Intentionally stored in `@State` (not `@StateObject`) so high-frequency cursor/format/selection
    /// updates only redraw `NoteEditorBottomBar` and `NoteEditorFloatingPickerOverlay`, never the full
    /// `NoteEditorPane` or `PlaceholderNoteTextView.updateNSView`.
    @State private var formattingController = NoteFormattingController()
    @State private var editorId = UUID()
    @State private var titleText: String
    @State private var bodyText: String
    @State private var sentToBoardMessage: String?
    @State private var sentToBoardIsError = false
    @State private var toastWorkItem: DispatchWorkItem?

    init(
        note: QuickNoteItem,
        isMiniMode: Bool,
        isActiveTab: Bool = true,
        onBackToList: (() -> Void)?,
        onCreateNote: (() -> Void)? = nil
    ) {
        self.note = note
        self.isMiniMode = isMiniMode
        self.isActiveTab = isActiveTab
        self.onBackToList = onBackToList
        self.onCreateNote = onCreateNote
        _titleText = State(initialValue: note.title)
        _bodyText = State(initialValue: note.content)
    }

    private var liveNote: QuickNoteItem {
        store.notes.first(where: { $0.id == note.id }) ?? note
    }

    private var isJustCopied: Bool {
        store.lastCopiedNoteId == note.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Single compact top toolbar (merged in mini mode so writing area stays tall & open)
            topToolbar

            Divider().opacity(0.28)

            // Seamless sticky-note paper: Title flows directly into WYSIWYG Body
            ZStack(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("便签标题（可选）", text: $titleText)
                        .textFieldStyle(.plain)
                        .font(.system(size: isMiniMode ? 13.5 : 15.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .padding(.horizontal, isMiniMode ? 12 : 16)
                        .padding(.top, isMiniMode ? 10 : 14)
                        .padding(.bottom, 4)
                        .onChange(of: titleText) { newValue in
                            formattingController.dismissPicker()
                            store.updateNote(id: note.id, title: newValue)
                        }

                    PlaceholderNoteTextView(
                        text: $bodyText,
                        placeholder: userPreferences.isNoteMarkdownEnabled
                            ? "支持粘贴图片与 Markdown：# 标题、- [ ] 待办、**加粗**、==高亮==、`代码`"
                            : "随便记点什么… 支持 ⌘V 粘贴图片、选中文字加粗或加入规划板",
                        fontSize: isMiniMode ? 12.5 : 13,
                        horizontalInset: isMiniMode ? 8 : 12,
                        verticalInset: 4,
                        lineSpacing: 3.5,
                        isRichTextEnabled: true,
                        isLiveMarkdownEnabled: userPreferences.isNoteMarkdownEnabled,
                        allowImageAttachments: true,
                        isActive: isActiveTab,
                        noteRevision: liveNote.revision,
                        editorId: editorId,
                        lastEditOriginId: store.lastEditOriginByNoteId[note.id],
                        initialRTFData: liveNote.rtfData,
                        initialImageFileNames: liveNote.imageFileNames,
                        formattingController: formattingController,
                        imageLoader: { fileName in
                            QuickNotesStore.shared.image(for: fileName)
                        },
                        imageURLResolver: { fileName in
                            QuickNotesStore.shared.imageURL(for: fileName)
                        },
                        onStoreImage: { image, rawPNG in
                            QuickNotesStore.shared.storeImage(image, rawPNGData: rawPNG)
                        },
                        onRichContentChanged: { plain, rtf, images in
                            store.updateNote(
                                id: note.id,
                                content: plain,
                                rtfData: .some(rtf),
                                imageFileNames: images,
                                originEditorId: editorId
                            )
                        },
                        onSendSelectionToBoard: { selected, splitByLine in
                            sendTextToBoard(selected, splitByLine: splitByLine)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Isolated 120Hz floating glass palette for Highlight colors & Paragraph styles
                // (never triggers NSMenu modal freeze or dims NSTextView selection).
                NoteEditorFloatingPickerOverlay(
                    formattingController: formattingController,
                    accentColor: liveNote.colorTag.accentColor,
                    isMiniMode: isMiniMode
                )
            }

            Divider().opacity(0.24)

            // Isolated Bottom Bar: Formatting Controls + Selection-to-Board / Live Status
            NoteEditorBottomBar(
                formattingController: formattingController,
                isMiniMode: isMiniMode,
                accentColor: liveNote.colorTag.accentColor,
                titleCharCount: titleText.count,
                imageCount: liveNote.imageFileNames.count,
                relativeTimeText: liveNote.relativeTimeText,
                sentToBoardMessage: sentToBoardMessage,
                sentToBoardIsError: sentToBoardIsError,
                onPickImages: pickAndInsertImages,
                onSendSelectionToBoard: sendTextToBoard
            )
        }
        .background(liveNote.colorTag.paperTint)
        .onChange(of: liveNote.title) { external in
            if external != titleText { titleText = external }
        }
        .onChange(of: liveNote.content) { external in
            if external != bodyText { bodyText = external }
        }
        .onChange(of: isActiveTab) { active in
            if !active {
                formattingController.dismissPicker()
                formattingController.flushPendingSync()
            }
        }
        .onDisappear {
            formattingController.dismissPicker()
            formattingController.flushPendingSync()
            store.flushPendingSave()
        }
    }

    // MARK: - Top Toolbar (Merged Single Row in Mini Mode)

    private var topToolbar: some View {
        HStack(spacing: isMiniMode ? 5 : 8) {
            if isMiniMode {
                if let onBackToList {
                    Button(action: onBackToList) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("全部 (\(store.notes.count))")
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.065)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("查看全部随笔")
                }

                // Compact color picker menu in mini mode
                Menu {
                    ForEach(NoteColorTag.allCases) { tag in
                        Button {
                            store.updateNote(id: note.id, colorTag: tag)
                        } label: {
                            HStack {
                                Text(tag.title)
                                if liveNote.colorTag == tag {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(liveNote.colorTag.accentColor)
                            .frame(width: 12, height: 12)
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1.2)
                            .frame(width: 17, height: 17)
                    }
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
                }
                .modifier(RmbPlainMenuStyle())
                .fixedSize()
                .help("切换便签颜色（当前：\(liveNote.colorTag.title)）")
            } else {
                if let onBackToList {
                    Button(action: onBackToList) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("全部随笔")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                // Full 6 sticky-note color dots in wide window
                HStack(spacing: 5) {
                    ForEach(NoteColorTag.allCases) { tag in
                        let selected = liveNote.colorTag == tag
                        Button {
                            formattingController.dismissPicker()
                            store.updateNote(id: note.id, colorTag: tag)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(tag.accentColor)
                                    .frame(width: selected ? 13 : 11, height: selected ? 13 : 11)
                                if selected {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5)
                                        .frame(width: 17, height: 17)
                                }
                            }
                            .frame(width: 18, height: 18)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("便签颜色：\(tag.title)")
                    }
                }
            }

            Spacer(minLength: 4)

            if isMiniMode, let onCreateNote {
                Button {
                    formattingController.dismissPicker()
                    onCreateNote()
                } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                        Text("新建")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(liveNote.colorTag.accentColor))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("新建便签随笔")
            }

            Button {
                formattingController.dismissPicker()
                userPreferences.isNoteMarkdownEnabled.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(userPreferences.isNoteMarkdownEnabled ? liveNote.colorTag.accentColor : Color.secondary.opacity(0.4))
                        .frame(width: 5, height: 5)
                    Text("MD")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                }
                .foregroundColor(userPreferences.isNoteMarkdownEnabled ? liveNote.colorTag.accentColor : .secondary)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(userPreferences.isNoteMarkdownEnabled ? liveNote.colorTag.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(
                            userPreferences.isNoteMarkdownEnabled ? liveNote.colorTag.accentColor.opacity(0.35) : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(userPreferences.isNoteMarkdownEnabled
                  ? "Markdown 所写即所见：已开启（点击关闭）"
                  : "Markdown 所写即所见：已关闭（点击开启）")

            Button {
                formattingController.dismissPicker()
                store.togglePin(id: note.id)
            } label: {
                Image(systemName: liveNote.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 10.5))
                    .foregroundColor(liveNote.isPinned ? liveNote.colorTag.accentColor : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5)
                            .fill(liveNote.isPinned ? liveNote.colorTag.accentColor.opacity(0.16) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(liveNote.isPinned ? "取消置顶" : "置顶便签")

            Button {
                formattingController.dismissPicker()
                store.copyNote(liveNote)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isJustCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                    if isJustCopied && !isMiniMode {
                        Text("已复制")
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .foregroundColor(isJustCopied ? .green : .secondary)
                .padding(.horizontal, isJustCopied && !isMiniMode ? 6 : 5)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5.5)
                        .fill(isJustCopied ? Color.green.opacity(0.14) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isJustCopied ? "已复制全文" : "复制全文")

            Button {
                formattingController.dismissPicker()
                store.deleteNote(id: note.id)
                if !isMiniMode, onBackToList != nil {
                    onBackToList?()
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除随笔")
        }
        .padding(.horizontal, isMiniMode ? 9 : 14)
        .padding(.vertical, isMiniMode ? 6 : 8)
        .background(liveNote.colorTag.accentColor.opacity(0.08))
    }

    private func pickAndInsertImages() {
        formattingController.dismissPicker()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                guard let data = try? Data(contentsOf: url),
                      data.count <= 32 * 1024 * 1024,
                      let image = NSImage(data: data) else { continue }
                let rawPNG = url.pathExtension.lowercased() == "png" ? data : nil
                formattingController.apply(.insertImage(image, rawPNG))
            }
        }
    }

    private func sendTextToBoard(_ text: String, splitByLine: Bool) {
        formattingController.dismissPicker()
        guard RemindersService.shared.isAuthorized else {
            showToast(isMiniMode ? "需先授权提醒" : "请先授予提醒事项权限", isError: true)
            return
        }
        guard !PinnedRemindersStore.shared.allCalendarsExcluded else {
            showToast(isMiniMode ? "未开启同步列表" : "请先在设置中开启至少一个同步列表", isError: true)
            return
        }
        let count = PinnedRemindersStore.shared.quickCreateFromSelection(text, splitByLine: splitByLine)
        guard count > 0 else { return }
        showToast(count == 1 ? "已添加到规划板" : "已添加 \(count) 条任务", isError: false)
    }

    private func showToast(_ message: String, isError: Bool) {
        sentToBoardMessage = message
        sentToBoardIsError = isError
        toastWorkItem?.cancel()
        let work = DispatchWorkItem {
            sentToBoardMessage = nil
            sentToBoardIsError = false
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }
}

// MARK: - Isolated Bottom Formatting Bar & 120Hz Floating Glass Palettes

@MainActor
private struct NoteEditorBottomBar: View {
    @ObservedObject var formattingController: NoteFormattingController
    @ObservedObject private var userPreferences = UserPreferences.shared

    let isMiniMode: Bool
    let accentColor: Color
    let titleCharCount: Int
    let imageCount: Int
    let relativeTimeText: String
    let sentToBoardMessage: String?
    let sentToBoardIsError: Bool
    let onPickImages: () -> Void
    let onSendSelectionToBoard: (String, Bool) -> Void

    private var selectedText: String {
        formattingController.selectedText
    }

    private var selectedNonEmptyLineCount: Int {
        selectedText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .count
    }

    var body: some View {
        let format = formattingController.activeFormat
        let btnW: CGFloat = isMiniMode ? 20 : 23
        let canClear = format.hasAnyStyle || !selectedText.isEmpty

        HStack(spacing: isMiniMode ? 3 : 5) {
            // Left: Fixed-width formatting cluster (zero layout shift while selecting text)
            HStack(spacing: isMiniMode ? 1.5 : 2) {
                NoteFormatToggleButton(
                    symbol: "bold",
                    width: btnW,
                    isActive: format.isBold,
                    activeFill: accentColor.opacity(0.22),
                    activeForeground: accentColor,
                    helpText: "加粗 (⌘B)"
                ) {
                    formattingController.dismissPicker()
                    formattingController.apply(.toggleBold)
                }

                NoteFormatToggleButton(
                    symbol: "italic",
                    width: btnW,
                    isActive: format.isItalic,
                    activeFill: accentColor.opacity(0.22),
                    activeForeground: accentColor,
                    helpText: "斜体 (⌘I)"
                ) {
                    formattingController.dismissPicker()
                    formattingController.apply(.toggleItalic)
                }

                NoteFormatToggleButton(
                    symbol: "underline",
                    width: btnW,
                    isActive: format.isUnderlined,
                    activeFill: accentColor.opacity(0.22),
                    activeForeground: accentColor,
                    helpText: "下划线 (⌘U)"
                ) {
                    formattingController.dismissPicker()
                    formattingController.apply(.toggleUnderline)
                }

                NoteFormatToggleButton(
                    symbol: "strikethrough",
                    width: btnW,
                    isActive: format.isStrikethrough,
                    activeFill: accentColor.opacity(0.22),
                    activeForeground: accentColor,
                    helpText: "删除线 (⇧⌘X)"
                ) {
                    formattingController.dismissPicker()
                    formattingController.apply(.toggleStrikethrough)
                }

                // Multi-Color Highlighter Split Button (instant 1-click toggle + 120Hz floating palette)
                NoteHighlightToggleButton(
                    activeColor: format.highlightColor,
                    preferredColor: userPreferences.preferredNoteHighlightColor,
                    isPaletteOpen: formattingController.activePicker == .highlight,
                    width: btnW,
                    onQuickToggle: {
                        formattingController.dismissPicker()
                        formattingController.apply(.toggleHighlight(nil))
                    },
                    onTogglePalette: {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                            formattingController.togglePicker(.highlight)
                        }
                    }
                )

                // Insert Image from Disk
                NoteFormatToggleButton(
                    symbol: "photo",
                    width: btnW,
                    isActive: false,
                    activeFill: Color.primary.opacity(0.10),
                    activeForeground: .primary,
                    helpText: "插入图片（也支持 ⌘V 粘贴或拖入）"
                ) {
                    onPickImages()
                }

                // Paragraph & Heading Formatting Button (replaces misleading Chinese-localized "大小" symbol)
                NoteParagraphStyleButton(
                    headingLevel: format.headingLevel,
                    blockKind: format.blockKind,
                    isInlineCode: format.isInlineCode,
                    isPaletteOpen: formattingController.activePicker == .paragraph,
                    accentColor: accentColor,
                    width: btnW
                ) {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                        formattingController.togglePicker(.paragraph)
                    }
                }

                // Stable-slot Clear Formatting button (dimmed instead of disappearing to eliminate toolbar jitter)
                NoteFormatToggleButton(
                    symbol: "eraser",
                    width: btnW,
                    isActive: false,
                    activeFill: Color.primary.opacity(0.10),
                    activeForeground: .primary,
                    helpText: "清除文字样式 (⌘\\)"
                ) {
                    formattingController.dismissPicker()
                    formattingController.apply(.clearFormatting)
                }
                .opacity(canClear ? 1.0 : 0.30)
                .disabled(!canClear)
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 4)

            // Right: Contextual Toast / Selection-to-Board / Live Word Count
            if let toast = sentToBoardMessage {
                HStack(spacing: 4) {
                    Image(systemName: sentToBoardIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(sentToBoardIsError ? .orange : .green)
                    Text(sentToBoardIsError ? toast : (isMiniMode ? "已加入" : toast))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(sentToBoardIsError ? .orange : .green)
                        .lineLimit(1)

                    if !sentToBoardIsError {
                        Button("查看") {
                            if PinnedPanelController.shared.isCornerMiniMode {
                                PinnedPanelController.shared.switchCornerMiniTab(.board)
                            } else {
                                PinnedRemindersStore.shared.activeTab = .board
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.accentColor)
                    }
                }
            } else if !selectedText.isEmpty {
                HStack(spacing: 4) {
                    Button {
                        onSendSelectionToBoard(selectedText, false)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 9.5))
                            Text(isMiniMode ? "规划板" : (selectedNonEmptyLineCount > 1 ? "合为1条加入" : "加入规划板"))
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, isMiniMode ? 6.5 : 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.accentColor))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("将选中内容添加为规划板待办任务")

                    if selectedNonEmptyLineCount > 1 {
                        Button {
                            onSendSelectionToBoard(selectedText, true)
                        } label: {
                            Text("拆分(\(selectedNonEmptyLineCount))")
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, isMiniMode ? 5 : 6)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("按行拆分为 \(selectedNonEmptyLineCount) 条独立任务添加到规划板")
                    }
                }
            } else {
                let charCount = titleCharCount + formattingController.bodyCharacterCount
                let countSummary: String = {
                    if imageCount > 0 {
                        return charCount > 0 ? "\(charCount) 字 · \(imageCount) 图" : "\(imageCount) 张图片"
                    }
                    return "\(charCount) 字"
                }()
                Text(isMiniMode
                     ? countSummary
                     : "\(countSummary) · \(relativeTimeText)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.75))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, isMiniMode ? 8 : 13)
        .padding(.vertical, 5.5)
        .frame(minHeight: 32)
        .background(accentColor.opacity(0.055))
        .contentShape(Rectangle())
    }
}

@MainActor
private struct NoteEditorFloatingPickerOverlay: View {
    @ObservedObject var formattingController: NoteFormattingController
    @ObservedObject private var userPreferences = UserPreferences.shared

    let accentColor: Color
    let isMiniMode: Bool

    var body: some View {
        if let picker = formattingController.activePicker {
            Group {
                switch picker {
                case .highlight:
                    highlightColorPalette
                case .paragraph:
                    paragraphStylePalette
                }
            }
            .padding(.leading, isMiniMode ? 8 : 12)
            .padding(.bottom, 7)
            .transition(.scale(scale: 0.94, anchor: .bottomLeading).combined(with: .opacity))
            .zIndex(20)
        }
    }

    private var highlightColorPalette: some View {
        let activeColor = formattingController.activeFormat.highlightColor
        let canClearHighlight = activeColor != nil || !formattingController.selectedText.isEmpty

        return HStack(spacing: 2) {
            ForEach(NoteHighlightColor.allCases) { color in
                HighlightColorSwatchButton(
                    color: color,
                    isSelected: activeColor == color,
                    isPreferred: activeColor == nil && userPreferences.preferredNoteHighlightColor == color
                ) {
                    userPreferences.preferredNoteHighlightColor = color
                    formattingController.apply(.toggleHighlight(color))
                    withAnimation(.easeOut(duration: 0.14)) {
                        formattingController.dismissPicker()
                    }
                }
            }

            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 0.75, height: 24)
                .padding(.horizontal, 2)

            ClearHighlightSwatchButton(isEnabled: canClearHighlight) {
                formattingController.apply(.removeHighlight)
                withAnimation(.easeOut(duration: 0.14)) {
                    formattingController.dismissPicker()
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            FloatingOverlayCursorShieldView(controller: formattingController)
        )
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.92))
        )
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
        .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
    }

    private var paragraphStylePalette: some View {
        let format = formattingController.activeFormat

        return VStack(alignment: .leading, spacing: 6) {
            // Row 1: Heading Level Segmented Pills (正文 / H1 / H2 / H3)
            HStack(spacing: 4) {
                ParagraphHeadingPill(
                    title: "正文",
                    fontSize: 11,
                    isSelected: format.headingLevel == 0 && format.blockKind == .none,
                    accentColor: accentColor,
                    helpText: "恢复普通正文"
                ) {
                    applySnippetAndClose(.body)
                }

                ParagraphHeadingPill(
                    title: "H1",
                    fontSize: 12.5,
                    isSelected: format.headingLevel == 1,
                    accentColor: accentColor,
                    helpText: "大标题（# + 空格）"
                ) {
                    applySnippetAndClose(.heading1)
                }

                ParagraphHeadingPill(
                    title: "H2",
                    fontSize: 11.5,
                    isSelected: format.headingLevel == 2,
                    accentColor: accentColor,
                    helpText: "副标题（## + 空格）"
                ) {
                    applySnippetAndClose(.heading2)
                }

                ParagraphHeadingPill(
                    title: "H3",
                    fontSize: 10.5,
                    isSelected: format.headingLevel == 3,
                    accentColor: accentColor,
                    helpText: "小标题（### + 空格）"
                ) {
                    applySnippetAndClose(.heading3)
                }
            }

            Divider().opacity(0.32)

            // Row 2: Block & Inline Insert Chips
            HStack(spacing: 3) {
                ParagraphBlockChipButton(
                    symbol: "checklist",
                    label: "待办",
                    isActive: format.blockKind == .checkbox,
                    accentColor: accentColor,
                    helpText: "可勾选待办（- [ ] + 空格）"
                ) {
                    applySnippetAndClose(.checkbox)
                }

                ParagraphBlockChipButton(
                    symbol: "list.bullet",
                    label: "列表",
                    isActive: format.blockKind == .bullet,
                    accentColor: accentColor,
                    helpText: "圆点列表（- + 空格）"
                ) {
                    applySnippetAndClose(.bullet)
                }

                ParagraphBlockChipButton(
                    symbol: "quote.opening",
                    label: "引用",
                    isActive: format.blockKind == .quote,
                    accentColor: accentColor,
                    helpText: "引用块（> + 空格）"
                ) {
                    applySnippetAndClose(.quote)
                }

                ParagraphBlockChipButton(
                    symbol: "chevron.left.forwardslash.chevron.right",
                    label: "代码",
                    isActive: format.isInlineCode,
                    accentColor: accentColor,
                    helpText: "行内代码"
                ) {
                    applySnippetAndClose(.inlineCode)
                }

                ParagraphBlockChipButton(
                    symbol: "minus",
                    label: "分割线",
                    isActive: false,
                    accentColor: accentColor,
                    helpText: "分割线（--- + 回车）"
                ) {
                    applySnippetAndClose(.divider)
                }
            }
        }
        .frame(width: 232)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            FloatingOverlayCursorShieldView(controller: formattingController)
        )
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.92))
        )
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
        .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
    }

    private func applySnippetAndClose(_ snippet: MarkdownSnippet) {
        formattingController.apply(.insertMarkdown(snippet))
        withAnimation(.easeOut(duration: 0.14)) {
            formattingController.dismissPicker()
        }
    }
}

private struct HighlightColorSwatchButton: View {
    let color: NoteHighlightColor
    let isSelected: Bool
    let isPreferred: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Circle()
                        .fill(color.swatchColor)
                        .frame(width: 16, height: 16)
                        .shadow(color: color.swatchColor.opacity(0.32), radius: isHovered ? 3 : 1, y: 1)

                    if isSelected {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.4)
                            .frame(width: 20, height: 20)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(color == .yellow ? Color(red: 0.42, green: 0.28, blue: 0.0) : .white)
                    } else if isPreferred {
                        Circle()
                            .strokeBorder(color.swatchColor.opacity(0.75), lineWidth: 1.2)
                            .frame(width: 20, height: 20)
                    }
                }
                .frame(width: 21, height: 21)
                .scaleEffect(isHovered ? 1.10 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isHovered)

                Text(color.title)
                    .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 34, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? color.swatchColor.opacity(0.14) : (isSelected ? color.swatchColor.opacity(0.10) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct ClearHighlightSwatchButton: View {
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(isEnabled ? 0.55 : 0.28), lineWidth: 1.1)
                        .frame(width: 16, height: 16)
                    Rectangle()
                        .fill(Color.red.opacity(isEnabled ? 0.72 : 0.35))
                        .frame(width: 12, height: 1.2)
                        .rotationEffect(.degrees(-45))
                }
                .frame(width: 21, height: 21)

                Text("无色")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(isEnabled ? .secondary : .secondary.opacity(0.45))
                    .lineLimit(1)
            }
            .frame(width: 32, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered && isEnabled ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .help("取消高亮")
    }
}

private struct ParagraphHeadingPill: View {
    let title: String
    let fontSize: CGFloat
    let isSelected: Bool
    let accentColor: Color
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: isSelected ? .bold : .semibold, design: .rounded))
                .foregroundColor(isSelected ? .white : (isHovered ? .primary : .secondary))
                .frame(minWidth: 46, maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(isSelected ? accentColor : (isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.045)))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct ParagraphBlockChipButton: View {
    let symbol: String
    let label: String
    let isActive: Bool
    let accentColor: Color
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: isActive ? .bold : .medium))
                Text(label)
                    .font(.system(size: 9.5, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundColor(isActive ? accentColor : (isHovered ? .primary : .secondary))
            .frame(width: 44, height: 34)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? accentColor.opacity(0.18) : (isHovered ? Color.primary.opacity(0.08) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isActive ? accentColor.opacity(0.40) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct NoteParagraphStyleButton: View {
    let headingLevel: Int
    let blockKind: NoteBlockKind
    let isInlineCode: Bool
    let isPaletteOpen: Bool
    let accentColor: Color
    var width: CGFloat = 23
    let action: () -> Void

    @State private var isHovered = false

    private var isHighlighted: Bool {
        headingLevel > 0 || blockKind != .none || isInlineCode || isPaletteOpen
    }

    private var activeSymbolName: String {
        switch blockKind {
        case .checkbox:
            return "checklist"
        case .bullet:
            return "list.bullet"
        case .quote:
            return "quote.opening"
        case .none:
            return isInlineCode ? "chevron.left.forwardslash.chevron.right" : "text.badge.plus"
        }
    }

    var body: some View {
        Button(action: action) {
            Group {
                if headingLevel > 0 {
                    Text("H\(headingLevel)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                } else {
                    Image(systemName: activeSymbolName)
                        .font(.system(size: 10.5, weight: isHighlighted ? .bold : .medium))
                }
            }
            .foregroundColor(isHighlighted ? accentColor : (isHovered ? .primary : .secondary))
            .frame(width: width + 2, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(isHighlighted ? accentColor.opacity(0.20) : (isHovered ? Color.primary.opacity(0.08) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(isHighlighted ? accentColor.opacity(0.42) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("标题与段落排版（正文 / H1-H3 / 待办 / 列表 / 引用 / 代码 / 分割线）")
    }
}

private struct NoteFormatToggleButton: View {
    let symbol: String
    var width: CGFloat = 23
    let isActive: Bool
    let activeFill: Color
    let activeForeground: Color
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: isActive ? .bold : .medium))
                .foregroundColor(isActive ? activeForeground : (isHovered ? .primary : .secondary))
                .frame(width: width, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(isActive ? activeFill : (isHovered ? Color.primary.opacity(0.08) : Color.clear))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(isActive ? activeForeground.opacity(0.42) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct NoteHighlightToggleButton: View {
    let activeColor: NoteHighlightColor?
    let preferredColor: NoteHighlightColor
    let isPaletteOpen: Bool
    var width: CGFloat = 23
    let onQuickToggle: () -> Void
    let onTogglePalette: () -> Void

    @State private var isHovered = false
    @State private var isPickerHovered = false

    private var isActive: Bool {
        activeColor != nil
    }

    private var displayedColor: NoteHighlightColor {
        activeColor ?? preferredColor
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onQuickToggle) {
                VStack(spacing: 1.5) {
                    Image(systemName: "highlighter")
                        .font(.system(size: 10, weight: .semibold))
                    Capsule()
                        .fill(displayedColor.swatchColor)
                        .frame(width: 11, height: 2.2)
                        .opacity(isActive ? 0.98 : 0.88)
                }
                .foregroundColor(isActive ? displayedColor.activeForeground : (isHovered ? .primary : .secondary))
                .frame(width: width + 1, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help("高亮：\(displayedColor.title) (⇧⌘H)")

            Rectangle()
                .fill(isActive || isPaletteOpen ? displayedColor.swatchColor.opacity(0.45) : Color.primary.opacity(isHovered || isPickerHovered ? 0.16 : 0.08))
                .frame(width: 0.75, height: 11)

            Button(action: onTogglePalette) {
                Image(systemName: isPaletteOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundColor(isActive || isPaletteOpen ? displayedColor.activeForeground : (isPickerHovered ? .primary : .secondary.opacity(0.85)))
                    .frame(width: 13, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isPickerHovered = $0 }
            .help("切换高亮颜色")
        }
        .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(
                    isActive
                        ? displayedColor.activeButtonFill
                        : ((isHovered || isPickerHovered || isPaletteOpen) ? displayedColor.swatchColor.opacity(0.16) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .strokeBorder(
                    (isActive || isPaletteOpen) ? displayedColor.swatchColor.opacity(0.72) : Color.clear,
                    lineWidth: 0.75
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
    }
}

// MARK: - Top-Right Corner Mini Window Quick Notes View

@MainActor
struct MiniQuickNotesView: View {
    var isActiveTab: Bool = true

    @ObservedObject private var store = QuickNotesStore.shared
    @State private var isShowingList = false
    @State private var searchText = ""

    private var filteredNotes: [QuickNoteItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.sortedNotes }
        return store.sortedNotes.filter { $0.searchableText.lowercased().contains(query) }
    }

    private var activeNote: QuickNoteItem? {
        store.selectedNote
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = store.loadError {
                NotesLoadErrorView(message: error, retry: store.retryLoad)
            } else if isShowingList || activeNote == nil {
                miniListView
            } else if let note = activeNote {
                NoteEditorPane(
                    note: note,
                    isMiniMode: true,
                    isActiveTab: isActiveTab,
                    onBackToList: {
                        isShowingList = true
                    },
                    onCreateNote: {
                        searchText = ""
                        guard let created = store.createNote() else { return }
                        store.selectedNoteId = created.id
                        isShowingList = false
                    }
                )
                .id(note.id)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = store.saveError {
                NotesSaveErrorView(message: message, retry: store.flushPendingSave)
            }
        }
        .onAppear {
            if store.selectedNoteId == nil {
                store.selectedNoteId = store.sortedNotes.first?.id
            }
        }
    }

    private var miniListView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    TextField("搜索随笔…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                Button {
                    searchText = ""
                    guard let created = store.createNote() else { return }
                    store.selectedNoteId = created.id
                    isShowingList = false
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("新建")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4.5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(NoteColorTag.yellow.accentColor))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.35)

            if filteredNotes.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "note.text")
                        .font(.system(size: 24))
                        .foregroundColor(NoteColorTag.yellow.accentColor.opacity(0.75))
                    Text(searchText.isEmpty ? "还没有随笔便签" : "没有找到匹配内容")
                        .font(.system(size: 12.5, weight: .medium))
                    if searchText.isEmpty {
                        Button {
                            guard let created = store.createNote() else { return }
                            store.selectedNoteId = created.id
                            isShowingList = false
                        } label: {
                            Text("立即新建便签")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(NoteColorTag.yellow.accentColor))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredNotes) { note in
                            QuickNoteCardRow(note: note, isSelected: false) {
                                store.selectedNoteId = note.id
                                isShowingList = false
                            }
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                }
            }
        }
    }
}
