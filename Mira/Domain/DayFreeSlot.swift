import Foundation

/// The longest single stretch of free waking time starting on a day, answering
/// "can this event fit?" rather than the whole-day 余白 feeling.
/// It shares the 余白 meter's waking hours and treats the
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
        workDays: WorkDayResolver = WorkDayResolver(),
        sleepSchedule: SleepSchedule = .standard
    ) {
        let nextDay = calendar.startOfDay(for: date).addingDays(1, calendar: calendar)
        let events = items.filter(\.countsAgainstWhitespace).map(\.occupiedInterval)
        longestMinutes = Self.freeIntervals(
            on: date, occupied: events, baseRules: baseRules,
            notBefore: notBefore, calendar: calendar, workDays: workDays, sleepSchedule: sleepSchedule
        ).filter { $0.start < nextDay }.map { Int($0.duration / 60) }.max() ?? 0
    }

    static func freeIntervals(
        on date: Date,
        occupied: [DateInterval],
        baseRules: [BaseAvailabilityRule],
        notBefore: Date?,
        calendar: Calendar,
        workDays: WorkDayResolver,
        sleepSchedule: SleepSchedule
    ) -> [DateInterval] {
        let window = sleepSchedule.wakingWindow(on: date, calendar: calendar)
        let end = window.end
        let start = max(window.start, notBefore ?? window.start)
        guard end > start else { return [] }

        let baseIntervals = workDays.intervals(overlapping: window, rules: baseRules, calendar: calendar)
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
