import Foundation

protocol MiraClock: Sendable {
    var now: Date { get }
    var calendar: Calendar { get }
}

struct SystemClock: MiraClock {
    var now: Date { .now }
    var calendar: Calendar { .mira }
}

struct DemoClock: MiraClock {
    let now: Date
    var calendar: Calendar { .mira }

    static var standard: DemoClock {
        let components = DateComponents(year: 2026, month: 9, day: 1, hour: 10)
        return DemoClock(now: Calendar.mira.date(from: components) ?? .now)
    }
}
