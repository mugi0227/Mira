import Foundation

/// The longest single stretch of free waking time in a day, answering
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
        let day = calendar.startOfDay(for: date)
        let baseIntervals = workDays.intervals(on: day, rules: baseRules, calendar: calendar)
        let events = items.filter(\.countsAgainstWhitespace).map(\.occupiedInterval)
        let busy = (baseIntervals + events).sorted { $0.start < $1.start }

        var longest: TimeInterval = 0
        for window in sleepSchedule.wakingIntervals(on: day, calendar: calendar) {
            var cursor = max(window.start, notBefore ?? window.start)
            guard cursor < window.end else { continue }
            for interval in busy where interval.end > cursor && interval.start < window.end {
                longest = max(longest, interval.start.timeIntervalSince(cursor))
                cursor = max(cursor, interval.end)
            }
            longest = max(longest, window.end.timeIntervalSince(cursor))
        }
        longestMinutes = Int((longest / 60).rounded(.down))
    }

    func fits(minutes: Int) -> Bool {
        minutes > 0 && longestMinutes >= minutes
    }
}
