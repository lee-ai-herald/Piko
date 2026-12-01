import Foundation

// The note store's only preference dependency. Test data never uses the shared store.
enum UserPreferences {
    static let shared = Defaults()
    struct Defaults {
        let defaultNoteColorTag = NoteColorTag.yellow
    }
}

@main
struct LocalStateChecks {
    @MainActor
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try checkNoteOrderingAndRecovery(in: directory)
        try checkScheduleMoves()
        print("随笔排序、持久化、附件保护与多日排期检查通过")
    }

    @MainActor
    private static func checkNoteOrderingAndRecovery(in directory: URL) throws {
        let files = FileManager.default
        let index = directory.appendingPathComponent("quick_notes.json")
        let images = directory.appendingPathComponent("NoteImages")
        try files.createDirectory(at: images, withIntermediateDirectories: false)
        let image = images.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: image)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: index)
        let store = QuickNotesStore(baseDirectory: directory)
        precondition(store.loadError != nil && store.createNote() == nil)
        store.flushPendingSave()
        let preserved = try Data(contentsOf: index)
        precondition(preserved == damaged && files.fileExists(atPath: image.path))

        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let first = QuickNoteItem(title: "first", imageFileNames: [image.lastPathComponent], updatedAt: earlier)
        let second = QuickNoteItem(title: "second", updatedAt: earlier.addingTimeInterval(60))
        let pinned = QuickNoteItem(title: "pinned", isPinned: true, updatedAt: earlier)
        try JSONEncoder().encode([first, second, pinned]).write(to: index, options: .atomic)
        store.retryLoad()
        precondition(store.sortedNotes.map(\.id) == [pinned.id, second.id, first.id])
        store.selectedNoteId = second.id
        store.moveNote(first.id, relativeTo: second.id, after: false)
        store.updateNote(id: second.id, content: "edited")
        precondition(store.sortedNotes.map(\.id) == [pinned.id, first.id, second.id])
        precondition(store.selectedNoteId == second.id)
        precondition(store.sortedNotes[1].updatedAt == earlier)
        store.moveNote(first.id, relativeTo: pinned.id, after: false)
        precondition(store.sortedNotes.first?.id == first.id && store.sortedNotes.first?.isPinned == true)
        store.moveNote(first.id, relativeTo: second.id, after: true)
        precondition(store.sortedNotes.last?.id == first.id && store.sortedNotes.last?.isPinned == false)
        let new = store.createNote(title: "new")!
        let expected = [pinned.id, new.id, second.id, first.id]
        store.flushPendingSave()
        let reopened = QuickNotesStore(baseDirectory: directory)
        precondition(reopened.sortedNotes.map(\.id) == expected)

        // Force the atomic index replacement to fail. The old index must still be recoverable with its image.
        let previous = try Data(contentsOf: index)
        try files.removeItem(at: index)
        try files.createDirectory(at: index, withIntermediateDirectories: false)
        reopened.deleteNote(id: first.id)
        reopened.flushPendingSave()
        precondition(reopened.saveError != nil && files.fileExists(atPath: image.path))
        try files.removeItem(at: index)
        try previous.write(to: index)
        reopened.flushPendingSave()
        precondition(reopened.saveError == nil && !files.fileExists(atPath: image.path))
        let latest = try JSONDecoder().decode([QuickNoteItem].self, from: Data(contentsOf: index))
        precondition(!latest.contains { $0.id == first.id })
    }

    private static func checkScheduleMoves() throws {
        let first = DayTimeSlot(startMinute: 540, durationMinutes: 45)
        let last = DayTimeSlot(startMinute: 960, durationMinutes: 120)
        var schedule = PinnedTaskSchedule(
            reminderId: "sample", startDateKey: "2026-03-07", spanDays: 3,
            daySlots: ["2026-03-07": first, "2026-03-09": last]
        )
        schedule.moveDaySpan(to: PinnedTaskSchedule.date(fromKey: "2026-03-14")!)
        precondition(schedule.daySlots == ["2026-03-14": first, "2026-03-16": last])
        schedule.resizeDaySpan(startingAt: PinnedTaskSchedule.date(fromKey: "2026-03-15")!, spanDays: 2)
        precondition(schedule.daySlots == ["2026-03-16": last])
        let baseline = ReminderDeadline(DateComponents(year: 2026, month: 3, day: 16, hour: 16))
        schedule.syncedDeadline = baseline
        let decoded = try JSONDecoder().decode(PinnedTaskSchedule.self, from: JSONEncoder().encode(schedule))
        precondition(decoded == schedule)
        schedule.reconcileDeadline(ReminderDeadline(nil), appleSchedule: PinnedTaskSchedule(reminderId: "sample"))
        precondition(schedule.startDateKey == nil && schedule.daySlots.isEmpty)
    }
}
