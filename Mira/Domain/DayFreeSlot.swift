import Foundation

/// The longest single stretch of free waking time in a day, answering
/// "can this event fit?" rather than the whole-day 余白 feeling.
/// It shares the 余白 meter's waking window (07:00–23:00) and treats the
/// same things as free, but counts event buffers as taken because an event
/// cannot be placed inside another event's travel time.
struct DayFreeSlot: Equatable, Sendable {
    let longestMinutes: Int

    init(
        date: Date,
        items: [CalendarItemSnapshot],
        baseRules: [BaseAvailabilityRule],
        notBefore: Date? = nil,
        calendar: Calendar = .mira,
        workDays: WorkDayResolver = WorkDayResolver()
    ) {
        let events = items.filter(\.countsAgainstWhitespace).map(\.occupiedInterval)
        longestMinutes = Self.freeIntervals(
            on: date, occupied: events, baseRules: baseRules,
            notBefore: notBefore, calendar: calendar, workDays: workDays
        ).map { Int($0.duration / 60) }.max() ?? 0
    }

    static func freeIntervals(
        on date: Date,
        occupied: [DateInterval],
        baseRules: [BaseAvailabilityRule],
        notBefore: Date?,
        calendar: Calendar,
        workDays: WorkDayResolver
    ) -> [DateInterval] {
        let day = calendar.startOfDay(for: date)
        let awakeStart = day.setting(hour: 7, calendar: calendar)
        let end = day.setting(hour: 23, calendar: calendar)
        let start = max(awakeStart, notBefore ?? awakeStart)
        guard end > start else { return [] }

        let baseIntervals = workDays.intervals(on: day, rules: baseRules, calendar: calendar)
        let busy = (baseIntervals + occupied).compactMap { interval -> DateInterval? in
            let from = max(start, interval.start)
            let to = min(end, interval.end)
            return to > from ? DateInterval(start: from, end: to) : nil
        }.sorted { $0.start < $1.start }

        var cursor = start
        var free: [DateInterval] = []
        for interval in busy {
            if interval.start > cursor { free.append(DateInterval(start: cursor, end: interval.start)) }
            cursor = max(cursor, interval.end)
        }
        if end > cursor { free.append(DateInterval(start: cursor, end: end)) }
        return free
    }

    func fits(minutes: Int) -> Bool {
        minutes > 0 && longestMinutes >= minutes
    }
}
