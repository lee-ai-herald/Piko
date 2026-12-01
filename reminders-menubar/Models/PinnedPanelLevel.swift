import Foundation

enum CalendarScaleMode: String, Codable, CaseIterable, Identifiable {
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week:
            return "周"
        case .month:
            return "月"
        case .year:
            return "年"
        }
    }
}

enum CompletedTimeRange: String, Codable, CaseIterable, Identifiable {
    case today
    case last7Days
    case last30Days
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .all: return "全部"
        }
    }

    var shortTitle: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近7天"
        case .last30Days: return "近30天"
        case .all: return "全部"
        }
    }

    var startDate: Date? {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        switch self {
        case .today:
            return todayStart
        case .last7Days:
            return cal.date(byAdding: .day, value: -6, to: todayStart)
        case .last30Days:
            return cal.date(byAdding: .day, value: -29, to: todayStart)
        case .all:
            return nil
        }
    }

    func includes(_ date: Date?) -> Bool {
        guard let start = startDate else { return true }
        guard let date else { return false }
        return date >= start
    }
}

struct DayTimeSlot: Codable, Equatable {
    /// Minutes from 00:00 (0...1425), snapped to 15-minute increments.
    var startMinute: Int
    /// Execution duration in minutes (15...480), snapped to 15-minute increments.
    var durationMinutes: Int

    init(startMinute: Int, durationMinutes: Int = 60) {
        let clampedStart = max(0, min(24 * 60 - 15, DayTimeSlot.snap(startMinute)))
        let maxDuration = max(15, min(480, 24 * 60 - clampedStart))
        self.startMinute = clampedStart
        self.durationMinutes = max(15, min(maxDuration, DayTimeSlot.snap(durationMinutes)))
    }

    var endMinute: Int {
        min(24 * 60, startMinute + durationMinutes)
    }

    var timeRangeText: String {
        "\(Self.formatMinute(startMinute))–\(Self.formatMinute(endMinute))"
    }

    var durationText: String {
        Self.formatDuration(durationMinutes)
    }

    static func snap(_ minutes: Int) -> Int {
        Int((Double(minutes) / 15.0).rounded()) * 15
    }

    static func formatMinute(_ totalMinutes: Int) -> String {
        let clamped = max(0, min(24 * 60, totalMinutes))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    static func formatDuration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let mins = minutes % 60
        if hours == 0 {
            return "\(mins)m"
        } else if mins == 0 {
            return "\(hours)h"
        } else if mins == 30 {
            return "\(hours).5h"
        } else {
            return "\(hours)h\(mins)m"
        }
    }
}

struct ReminderDeadline: Codable, Equatable {
    private let components: DateComponents?

    init(_ dueDateComponents: DateComponents?) {
        components = dueDateComponents.map { due in
            let hasTime = due.hour != nil
            return DateComponents(
                timeZone: hasTime ? due.timeZone : nil,
                era: due.era ?? 1,
                year: due.year,
                month: due.month,
                day: due.day,
                hour: due.hour,
                minute: hasTime ? due.minute ?? 0 : nil,
                second: hasTime ? due.second ?? 0 : nil
            )
        }
    }

    var slotStartMinute: Int? {
        guard let components, components.hour != nil else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        guard let date = gregorian.date(from: components) else { return nil }
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        let slot = DayTimeSlot(startMinute: (time.hour ?? 0) * 60 + (time.minute ?? 0))
        return slot.startMinute
    }
}

struct PinnedTaskSchedule: Codable, Equatable {
    var reminderId: String
    /// Start day of the multi-day occupancy span (`yyyy-MM-dd`), or `nil` if not placed on any day.
    var startDateKey: String?
    /// Inclusive number of days occupied (1 = single day, 3 = 3 consecutive days).
    var spanDays: Int
    /// Per-day hourly execution slots keyed by `yyyy-MM-dd`.
    var daySlots: [String: DayTimeSlot]
    /// `nil` only when no Apple Reminders deadline has been recorded for this schedule yet.
    var syncedDeadline: ReminderDeadline?

    init(
        reminderId: String,
        startDateKey: String? = nil,
        spanDays: Int = 1,
        daySlots: [String: DayTimeSlot] = [:]
    ) {
        self.reminderId = reminderId
        self.startDateKey = startDateKey
        self.spanDays = max(1, min(30, spanDays))
        self.daySlots = daySlots
    }

    // Custom decoding for backward compatibility with older stored schedules
    private enum CodingKeys: String, CodingKey {
        case reminderId
        case startDateKey
        case spanDays
        case daySlots
        case syncedDeadline
        case scheduledDateKey
        case startMinute
        case durationMinutes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.reminderId = try container.decode(String.self, forKey: .reminderId)
        self.syncedDeadline = try container.decodeIfPresent(ReminderDeadline.self, forKey: .syncedDeadline)

        if let slots = try container.decodeIfPresent([String: DayTimeSlot].self, forKey: .daySlots) {
            self.startDateKey = try container.decodeIfPresent(String.self, forKey: .startDateKey)
            self.spanDays = max(1, min(30, try container.decodeIfPresent(Int.self, forKey: .spanDays) ?? 1))
            self.daySlots = slots
        } else {
            // Migrate v1 single-slot schedule seamlessly
            let oldDate = try container.decodeIfPresent(String.self, forKey: .scheduledDateKey)
            let oldStart = try container.decodeIfPresent(Int.self, forKey: .startMinute)
            let oldDur = try container.decodeIfPresent(Int.self, forKey: .durationMinutes) ?? 60
            self.startDateKey = oldDate
            self.spanDays = 1
            if let oldDate, let oldStart {
                self.daySlots = [oldDate: DayTimeSlot(startMinute: oldStart, durationMinutes: oldDur)]
            } else {
                self.daySlots = [:]
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(reminderId, forKey: .reminderId)
        try container.encodeIfPresent(startDateKey, forKey: .startDateKey)
        try container.encode(spanDays, forKey: .spanDays)
        try container.encode(daySlots, forKey: .daySlots)
        try container.encodeIfPresent(syncedDeadline, forKey: .syncedDeadline)
    }

    var startDate: Date? {
        guard let startDateKey else { return nil }
        return Self.date(fromKey: startDateKey)
    }

    var endDate: Date? {
        guard let start = startDate else { return nil }
        return Calendar.current.date(byAdding: .day, value: max(0, spanDays - 1), to: start)
    }

    mutating func resizeDaySpan(startingAt newStart: Date, spanDays newSpan: Int) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: newStart)
        startDateKey = Self.dateKey(for: start)
        spanDays = max(1, min(30, newSpan))
        guard let end = endDate else { return }
        daySlots = daySlots.filter { key, _ in
            guard let day = Self.date(fromKey: key) else { return false }
            return day >= start && day <= end
        }
    }

    mutating func moveDaySpan(to newStart: Date) {
        guard let oldStart = startDate else {
            resizeDaySpan(startingAt: newStart, spanDays: 1)
            return
        }
        let dayOffset = Self.dayDifference(from: oldStart, to: newStart)
        guard dayOffset != 0 else { return }
        let cal = Calendar.current
        var movedSlots: [String: DayTimeSlot] = [:]
        for (key, slot) in daySlots {
            guard let oldDay = Self.date(fromKey: key),
                  let newDay = cal.date(byAdding: .day, value: dayOffset, to: oldDay) else { continue }
            movedSlots[Self.dateKey(for: newDay)] = slot
        }
        daySlots = movedSlots
        resizeDaySpan(startingAt: newStart, spanDays: spanDays)
    }

    mutating func reconcileDeadline(_ deadline: ReminderDeadline, appleSchedule: PinnedTaskSchedule) {
        defer { syncedDeadline = deadline }
        // Older schedules have no saved baseline. Keep their local detail on the first refresh.
        guard let previousDeadline = syncedDeadline, previousDeadline != deadline else { return }
        guard let dueDate = appleSchedule.startDate, let dueDay = appleSchedule.startDateKey else {
            startDateKey = nil
            spanDays = 1
            daySlots.removeAll()
            return
        }

        let newStart = Calendar.current.date(byAdding: .day, value: 1 - spanDays, to: dueDate) ?? dueDate
        moveDaySpan(to: newStart)
        let endSlot = daySlots[dueDay]
        let previousStart = previousDeadline.slotStartMinute
        // An independently scheduled last-day block on a multi-day task stays on its own time.
        guard spanDays == 1 || endSlot == nil || endSlot?.startMinute == previousStart else { return }
        if let appleSlot = appleSchedule.daySlots[dueDay] {
            daySlots[dueDay] = DayTimeSlot(
                startMinute: appleSlot.startMinute,
                durationMinutes: endSlot?.durationMinutes ?? appleSlot.durationMinutes
            )
        } else if previousStart != nil {
            daySlots.removeValue(forKey: dueDay)
        }
    }

    func covers(date: Date) -> Bool {
        if daySlots[Self.dateKey(for: date)] != nil {
            return true
        }
        guard let start = startDate, let end = endDate else { return false }
        let cal = Calendar.current
        let target = cal.startOfDay(for: date)
        return target >= cal.startOfDay(for: start) && target <= cal.startOfDay(for: end)
    }

    var daySpanLabel: String? {
        guard let start = startDate, let end = endDate else { return nil }
        if spanDays <= 1 {
            return "\(RmbFormatters.monthDay.string(from: start)) · 1天"
        }
        return "\(RmbFormatters.monthDay.string(from: start))–\(RmbFormatters.monthDay.string(from: end)) · \(spanDays)天"
    }

    private static func gregorianCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    static func dateKey(for date: Date) -> String {
        let comps = gregorianCalendar().dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    static func date(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        return gregorianCalendar().date(from: comps)
    }

    static func dayDifference(from start: Date, to end: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0
    }
}
