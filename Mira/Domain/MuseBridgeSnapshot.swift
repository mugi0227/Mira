import Foundation

/// What Mira shares with an outside AI agent (such as Meta's Muse) through the
/// Mira server's MCP bridge. Built on the device; the server only reads it,
/// and the agent can only read it or send proposals back.
struct MuseBridgeSnapshot: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var title: String
        var start: String
        var end: String
        var allDay: Bool
        var kind: String
        var load: String?
        var busy: Bool
    }

    struct Slot: Codable, Equatable, Sendable {
        var start: String
        var end: String
    }

    struct Goal: Codable, Equatable, Sendable {
        var month: String
        var title: String
        var current: Int
        var target: Int
    }

    var generatedAt: String
    var timeZone: String
    var freeWindow: String
    var items: [Item]
    var freeSlots: [Slot]
    var goals: [Goal]

    static let pastDays = 7
    static let futureDays = 92
    static let goalMonths = 3
    static let minimumFreeMinutes = 30
    static let maximumItems = 2000

    /// Everything except the generation time, so an unchanged calendar is not re-sent.
    var contentSignature: Int {
        var hasher = Hasher()
        hasher.combine(items.map { "\($0.title)|\($0.start)|\($0.end)|\($0.kind)|\($0.load ?? "")|\($0.busy)" })
        hasher.combine(freeSlots.map { "\($0.start)|\($0.end)" })
        hasher.combine(goals.map { "\($0.month)|\($0.title)|\($0.current)|\($0.target)" })
        return hasher.finalize()
    }

    static func make(
        items: [CalendarItemSnapshot],
        goals: [MarginGoalSnapshot],
        progress: [UUID: (current: Int, target: Int)],
        baseRules: [BaseAvailabilityRule],
        workDays: WorkDayResolver,
        now: Date,
        calendar: Calendar = .mira
    ) -> MuseBridgeSnapshot {
        let formatter = isoFormatter(calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let windowStart = calendar.date(byAdding: .day, value: -pastDays, to: today) ?? today
        let windowEnd = calendar.date(byAdding: .day, value: futureDays, to: today) ?? today

        let shared = items
            .filter { $0.startDate < windowEnd && $0.endDate > windowStart }
            .sorted { $0.startDate < $1.startDate }
            .prefix(maximumItems)
            .map { item in
                Item(
                    title: item.title,
                    start: formatter.string(from: item.startDate),
                    end: formatter.string(from: item.endDate),
                    allDay: item.isAllDay,
                    kind: item.kind == .margin ? "margin" : (item.kind == .birthday ? "birthday" : "plan"),
                    load: item.kind == .confirmed ? item.loadClass.rawValue : nil,
                    busy: item.countsAgainstWhitespace
                )
            }

        var slots: [Slot] = []
        for offset in 0..<futureDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            let dayItems = items.filter { $0.startDate < dayEnd && $0.endDate > day }
            for interval in freeIntervals(on: day, items: dayItems, baseRules: baseRules, notBefore: now,
                                          calendar: calendar, workDays: workDays) {
                slots.append(Slot(start: formatter.string(from: interval.start), end: formatter.string(from: interval.end)))
            }
        }

        var months: [MonthKey] = []
        for offset in 0..<goalMonths {
            if let date = calendar.date(byAdding: .month, value: offset, to: today) {
                months.append(MonthKey(date: date, calendar: calendar))
            }
        }
        let sharedGoals = goals
            .filter { goal in goal.isEnabled && months.contains(MonthKey(year: goal.year, month: goal.month)) }
            .sorted { ($0.year, $0.month, -$0.priority) < ($1.year, $1.month, -$1.priority) }
            .map { goal -> Goal in
                let value = progress[goal.id] ?? (current: 0, target: goal.targetCount)
                return Goal(month: String(format: "%04d-%02d", goal.year, goal.month), title: goal.title,
                            current: value.current, target: value.target)
            }

        return MuseBridgeSnapshot(
            generatedAt: formatter.string(from: now),
            timeZone: calendar.timeZone.identifier,
            freeWindow: "7:00〜23:00",
            items: Array(shared),
            freeSlots: slots,
            goals: sharedGoals
        )
    }

    /// Waking-time stretches (07:00–23:00, as the 余白 meter) with no plan,
    /// base hours, event buffers or 余白 in them.
    static func freeIntervals(
        on date: Date,
        items: [CalendarItemSnapshot],
        baseRules: [BaseAvailabilityRule],
        notBefore: Date? = nil,
        calendar: Calendar = .mira,
        workDays: WorkDayResolver = WorkDayResolver()
    ) -> [DateInterval] {
        let day = calendar.startOfDay(for: date)
        let awakeStart = day.setting(hour: 7, calendar: calendar)
        let end = day.setting(hour: 23, calendar: calendar)
        let start = max(awakeStart, notBefore ?? awakeStart)
        guard end > start else { return [] }

        let baseIntervals = workDays.intervals(on: day, rules: baseRules, calendar: calendar)
        let taken = items.filter { $0.countsAgainstWhitespace || $0.kind == .margin }.map(\.occupiedInterval)
        let busy = (baseIntervals + taken).compactMap { interval -> DateInterval? in
            let from = max(start, interval.start)
            let to = min(end, interval.end)
            return to > from ? DateInterval(start: from, end: to) : nil
        }.sorted { $0.start < $1.start }

        var result: [DateInterval] = []
        var cursor = start
        let minimum = TimeInterval(minimumFreeMinutes * 60)
        for interval in busy {
            if interval.start.timeIntervalSince(cursor) >= minimum {
                result.append(DateInterval(start: cursor, end: interval.start))
            }
            cursor = max(cursor, interval.end)
        }
        if end.timeIntervalSince(cursor) >= minimum {
            result.append(DateInterval(start: cursor, end: end))
        }
        return result
    }

    static func isoFormatter(calendar: Calendar = .mira) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }
}
