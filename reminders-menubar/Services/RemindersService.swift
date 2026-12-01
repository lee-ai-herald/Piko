import EventKit

enum ReminderWriteError: LocalizedError {
    case noWritableList
    case reminderUnavailable

    var errorDescription: String? {
        switch self {
        case .noWritableList:
            return "请先在同步设置中启用一个可编辑的 Apple 提醒事项列表。"
        case .reminderUnavailable:
            return "Apple 提醒事项中已无法访问这项任务。"
        }
    }
}

struct ReminderCompletion: Equatable {
    let id: String
    let date: Date
}

@MainActor
class RemindersService {
    static let shared = RemindersService()

    private let eventStore = EKEventStore()
    private var wasAuthorized = false

    private init() {
        wasAuthorized = Self.currentAuthorizationGranted()
    }

    private static func currentAuthorizationGranted() -> Bool {
        if #available(macOS 14.0, *) {
            return EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        } else {
            return EKEventStore.authorizationStatus(for: .reminder) == .authorized
        }
    }

    var isAuthorized: Bool {
        let authorized = Self.currentAuthorizationGranted()
        if authorized && !wasAuthorized {
            wasAuthorized = true
            eventStore.reset()
        } else if !authorized && wasAuthorized {
            wasAuthorized = false
        }
        return authorized
    }

    func requestAccess(completion: @escaping (Bool, String?) -> Void) {
        if #available(macOS 14.0, *) {
            eventStore.requestFullAccessToReminders { [weak self] granted, error in
                Task { @MainActor in
                    if granted {
                        self?.eventStore.reset()
                    }
                    completion(granted, error?.localizedDescription)
                }
            }
        } else {
            eventStore.requestAccess(to: .reminder) { [weak self] granted, error in
                Task { @MainActor in
                    if granted {
                        self?.eventStore.reset()
                    }
                    completion(granted, error?.localizedDescription)
                }
            }
        }
    }

    func getCalendars() -> [EKCalendar] {
        eventStore.calendars(for: .reminder)
    }

    func getDefaultCalendar() -> EKCalendar? {
        eventStore.defaultCalendarForNewReminders() ?? eventStore.calendars(for: .reminder).first
    }

    /// Returns `nil` if EventKit reports a fetch error (distinct from an empty `[]` result).
    private func fetchReminders(matching predicate: NSPredicate) async -> [EKReminder]? {
        await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { allReminders in
                continuation.resume(returning: allReminders)
            }
        }
    }

    func getUpcomingReminders(
        _ interval: ReminderInterval,
        for calendarIdentifiers: [String]? = nil
    ) async -> [ReminderItem] {
        var calendars: [EKCalendar]?
        if let calendarIdentifiers {
            if calendarIdentifiers.isEmpty {
                return []
            }
            let matched = getCalendars().filter { calendarIdentifiers.contains($0.calendarIdentifier) }
            if matched.isEmpty {
                return []
            }
            calendars = matched
        }

        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: interval.endingDate,
            calendars: calendars
        )
        var reminders = (await fetchReminders(matching: predicate) ?? []).map { ReminderItem(for: $0) }
        if interval == .due {
            reminders = reminders.filter { $0.reminder.isExpired }
        }
        return reminders.sortedUpcomingReminders
    }

    func fetchIncompleteReminders(for calendars: [EKCalendar]? = nil) async -> [EKReminder]? {
        if let calendars, calendars.isEmpty {
            return []
        }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: calendars
        )
        return await fetchReminders(matching: predicate)
    }

    func fetchRecentCompletedReminders(daysBack: Int? = 30, for calendars: [EKCalendar]? = nil) async -> [EKReminder]? {
        if let calendars, calendars.isEmpty {
            return []
        }
        let startDate: Date? = daysBack.flatMap { days in
            Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: Date()))
        }
        let predicate = eventStore.predicateForCompletedReminders(
            withCompletionDateStarting: startDate,
            ending: nil,
            calendars: calendars
        )
        guard let fetched = await fetchReminders(matching: predicate) else {
            return nil
        }
        return fetched.sorted {
            ($0.completionDate ?? .distantPast) > ($1.completionDate ?? .distantPast)
        }
    }

    func save(reminder: EKReminder) throws {
        do {
            try eventStore.save(reminder, commit: true)
        } catch {
            reminder.rollback()
            throw error
        }
    }

    func createNew(with rmbReminder: RmbReminder, in calendar: EKCalendar) throws -> EKReminder {
        let newReminder = EKReminder(eventStore: eventStore)
        newReminder.update(with: rmbReminder)
        newReminder.calendar = calendar
        try save(reminder: newReminder)
        return newReminder
    }

    func createQuickReminder(
        title: String,
        notes: String? = nil,
        dueDate: Date? = nil,
        in calendar: EKCalendar
    ) throws -> EKReminder {
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let notes {
            let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNotes.isEmpty {
                reminder.notes = trimmedNotes
            }
        }
        reminder.calendar = calendar
        if let dueDate {
            reminder.addDueDateAndAlarm(for: dueDate, withTime: false)
        }
        try save(reminder: reminder)
        return reminder
    }

    func updateDeadline(
        for reminder: EKReminder,
        date: Date?,
        withTime: Bool = false,
        clearRecurrence: Bool = false
    ) throws {
        if clearRecurrence {
            reminder.removeAllRecurrenceRules()
        }
        reminder.removeDueDateAndAlarms()
        if let date {
            reminder.addDueDateAndAlarm(for: date, withTime: withTime)
        }
        try save(reminder: reminder)
        NotificationCenter.default.post(name: .remindersDataShouldUpdate, object: nil)
    }

    func clearDeadlineTime(for reminder: EKReminder) throws {
        guard let dueDate = reminder.resolvedDueDate else { return }
        if let dueAlarm = reminder.alarms?.first(where: { $0.absoluteDate == dueDate }) {
            reminder.removeAlarm(dueAlarm)
        }
        let allDay = dueDate.dateComponents(withTime: false)
        if reminder.hasRecurrenceRules, reminder.startDateComponents == reminder.dueDateComponents {
            reminder.startDateComponents = allDay
        }
        reminder.dueDateComponents = allDay
        try save(reminder: reminder)
        NotificationCenter.default.post(name: .remindersDataShouldUpdate, object: nil)
    }

    func complete(reminderItem: ReminderItem) throws -> [ReminderCompletion] {
        try withCompletionStore { store in
            guard let parent = store.calendarItem(withIdentifier: reminderItem.id) as? EKReminder else {
                throw ReminderWriteError.reminderUnavailable
            }
            guard !parent.isCompleted else { return [] }

            let children = reminderItem.childReminders.compactMap { item -> EKReminder? in
                guard let child = store.calendarItem(withIdentifier: item.id) as? EKReminder,
                      child.parentId == reminderItem.id, !child.isCompleted else { return nil }
                return child
            }
            let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let reminders = children + [parent]
            for reminder in reminders {
                reminder.isCompleted = true
                reminder.completionDate = date
                try store.save(reminder, commit: false)
            }
            try store.commit()
            return reminders.map { ReminderCompletion(id: $0.calendarItemIdentifier, date: $0.completionDate ?? date) }
        }
    }

    func uncomplete(reminderId: String, undoing completions: [ReminderCompletion]? = nil) throws {
        try withCompletionStore { store in
            guard let parent = store.calendarItem(withIdentifier: reminderId) as? EKReminder else {
                throw ReminderWriteError.reminderUnavailable
            }
            let reminders: [EKReminder]
            if let completions {
                reminders = completions.compactMap { completion in
                    guard let reminder = store.calendarItem(withIdentifier: completion.id) as? EKReminder,
                          reminder.isCompleted, reminder.completionDate == completion.date else { return nil }
                    return reminder
                }
            } else {
                reminders = parent.isCompleted ? [parent] : []
            }
            guard !reminders.isEmpty else { return }

            for reminder in reminders {
                reminder.isCompleted = false
                reminder.completionDate = nil
                try store.save(reminder, commit: false)
            }
            try store.commit()
        }
    }

    private func withCompletionStore<T>(_ perform: (EKEventStore) throws -> T) throws -> T {
        // A failed batch cannot leave edits pending in the store used by later saves or invalidate the board's objects.
        let transactionStore = EKEventStore()
        do {
            return try perform(transactionStore)
        } catch {
            transactionStore.reset()
            throw error
        }
    }

    func remove(reminder: EKReminder) throws {
        try eventStore.remove(reminder, commit: true)
    }
}
