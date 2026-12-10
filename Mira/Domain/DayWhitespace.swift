import Foundation

enum WhitespaceMeterDirection: String, CaseIterable, Identifiable {
    case remaining, occupied

    var id: Self { self }

    var title: String {
        switch self {
        case .remaining: "減る（空き時間）"
        case .occupied: "たまる（埋まった時間）"
        }
    }

    var timeLabel: String {
        switch self {
        case .remaining: "余白"
        case .occupied: "埋まった時間"
        }
    }

    var explanation: String {
        switch self {
        case .remaining: "日ごとのリングは、起きている時間のうち、予定や基本時間で埋まっていない時間の割合です。予定が増えるほど、リングが減ります。"
        case .occupied: "日ごとのリングは、起きている時間のうち、予定や基本時間で埋まっている時間の割合です。予定が増えるほど、リングがたまります。"
        }
    }
}

struct SleepSchedule: Equatable, Sendable {
    var wakeMinute: Int
    var bedtimeMinute: Int

    static let standard = Self(wakeMinute: 7 * 60, bedtimeMinute: 23 * 60)

    var isValid: Bool {
        (0..<1440).contains(wakeMinute) && (0..<1440).contains(bedtimeMinute)
            && wakeMinute != bedtimeMinute
    }

    func wakingIntervals(on date: Date, calendar: Calendar) -> [DateInterval] {
        let schedule = isValid ? self : .standard
        let day = calendar.startOfDay(for: date)
        let tomorrow = day.addingDays(1, calendar: calendar)
        let wake = day.setting(hour: schedule.wakeMinute / 60, minute: schedule.wakeMinute % 60, calendar: calendar)
        let bed = day.setting(hour: schedule.bedtimeMinute / 60, minute: schedule.bedtimeMinute % 60, calendar: calendar)
        let ranges = schedule.wakeMinute < schedule.bedtimeMinute ? [(wake, bed)] : [(day, bed), (wake, tomorrow)]
        return ranges.compactMap { start, end in
            start < end ? DateInterval(start: start, end: end) : nil
        }
    }
}

/// A whole-day feeling of breathing room, not a goal score or a countdown.
struct DayWhitespace: Equatable, Sendable {
    let availableMinutes: Int
    let awakeMinutes: Int

    var fraction: Double {
        fraction(for: .remaining)
    }

    func fraction(for direction: WhitespaceMeterDirection) -> Double {
        awakeMinutes > 0 ? Double(minutes(for: direction)) / Double(awakeMinutes) : 0
    }

    func durationText(for direction: WhitespaceMeterDirection) -> String {
        let duration = minutes(for: direction)
        let hours = duration / 60
        let minutes = duration % 60
        return minutes == 0 ? "\(hours)時間" : "\(hours)時間\(minutes)分"
    }

    private func minutes(for direction: WhitespaceMeterDirection) -> Int {
        switch direction {
        case .remaining: availableMinutes
        case .occupied: awakeMinutes - availableMinutes
        }
    }

    init(date: Date, items: [CalendarItemSnapshot], baseRules: [BaseAvailabilityRule], calendar: Calendar = .mira, workDays: WorkDayResolver = WorkDayResolver(), sleepSchedule: SleepSchedule = .standard) {
        let day = calendar.startOfDay(for: date)
        let waking = sleepSchedule.wakingIntervals(on: day, calendar: calendar)
        awakeMinutes = Int(waking.reduce(0) { $0 + $1.duration } / 60)
        let baseIntervals = workDays.intervals(on: day, rules: baseRules, calendar: calendar)
        // Buffers are reserved breathing room, so only the actual event time
        // reduces this meter. Margins remain the person's own time.
        let events = items.filter(\.countsAgainstWhitespace).compactMap { item -> DateInterval? in
            guard item.endDate > item.startDate else { return nil }
            return DateInterval(start: item.startDate, end: item.endDate)
        }
        let intervals = waking.flatMap { window in
            (baseIntervals + events).compactMap { interval -> DateInterval? in
                let from = max(window.start, interval.start)
                let to = min(window.end, interval.end)
                return to > from ? DateInterval(start: from, end: to) : nil
            }
        }.sorted { $0.start < $1.start }
        var merged: [DateInterval] = []
        for interval in intervals {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        let occupiedSeconds = merged.reduce(0) { $0 + $1.duration }
        availableMinutes = max(0, awakeMinutes - Int((occupiedSeconds / 60).rounded()))
    }
}
