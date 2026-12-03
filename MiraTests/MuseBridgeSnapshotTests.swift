import XCTest
@testable import Mira

final class MuseBridgeSnapshotTests: XCTestCase {
    private let day = TestFixtures.date(day: 2)

    func testFreeTimeAvoidsPlansBaseHoursAndMargins() {
        let work = BaseAvailabilityRule(weekday: 4, startMinute: 540, endMinute: 1080)
        let dinner = TestFixtures.event(day: 2, hour: 19, duration: 2)
        let rest = TestFixtures.event(day: 2, hour: 7, duration: 1, kind: .margin, marginKind: .rest)
        var memo = TestFixtures.event(day: 2, hour: 18, duration: 1)
        memo.occupiesTime = false
        // Free 8–9 and 18–19 (the memo doesn't take time) and 21–23.
        let free = MuseBridgeSnapshot.freeIntervals(on: day, items: [dinner, rest, memo], baseRules: [work])
        XCTAssertEqual(free.map { hours($0) }, [[8, 9], [18, 19], [21, 23]])
    }

    func testShortGapsAreLeftOut() {
        var a = TestFixtures.event(day: 2, hour: 7, duration: 3)
        a.endDate = a.endDate.addingTimeInterval(-20 * 60)   // ends 9:40
        let b = TestFixtures.event(day: 2, hour: 10, duration: 13)
        XCTAssertTrue(MuseBridgeSnapshot.freeIntervals(on: day, items: [a, b], baseRules: []).isEmpty)
    }

    func testSnapshotSharesTheWindowInJapanTimeWithGoalProgress() {
        let now = TestFixtures.date(day: 2, hour: 8)
        let plan = TestFixtures.event(title: "歯医者", day: 3, hour: 10, duration: 1, load: .heavy)
        let rest = TestFixtures.event(title: "休息", day: 3, hour: 14, duration: 2, kind: .margin, marginKind: .rest)
        let old = TestFixtures.event(title: "ずっと前", day: 1, hour: 10)
        let goal = TestFixtures.goal(.rest, count: 4)
        let snapshot = MuseBridgeSnapshot.make(
            items: [plan, rest, old],
            goals: [goal],
            progress: [goal.id: (current: 1, target: 4)],
            baseRules: [],
            workDays: WorkDayResolver(),
            now: now
        )
        XCTAssertEqual(snapshot.items.map(\.title), ["ずっと前", "歯医者", "休息"])
        let dentist = snapshot.items[1]
        XCTAssertEqual(dentist.start, "2026-09-03T10:00:00+09:00")
        XCTAssertEqual(dentist.kind, "plan")
        XCTAssertEqual(dentist.load, "heavy")
        XCTAssertTrue(dentist.busy)
        XCTAssertEqual(snapshot.items[2].kind, "margin")
        XCTAssertNil(snapshot.items[2].load)
        XCTAssertEqual(snapshot.goals, [MuseBridgeSnapshot.Goal(month: "2026-09", title: goal.title, current: 1, target: 4)])
        // Today starts from now, not 7:00.
        XCTAssertEqual(snapshot.freeSlots.first?.start, "2026-09-02T08:00:00+09:00")
        XCTAssertEqual(snapshot.generatedAt, "2026-09-02T08:00:00+09:00")
    }

    func testSignatureIgnoresOnlyTheGenerationTime() {
        let goal = TestFixtures.goal(.rest, count: 4)
        func make(at hour: Int, items: [CalendarItemSnapshot]) -> MuseBridgeSnapshot {
            MuseBridgeSnapshot.make(items: items, goals: [goal], progress: [:], baseRules: [],
                                    workDays: WorkDayResolver(), now: TestFixtures.date(day: 2, hour: 0).addingTimeInterval(Double(hour)))
        }
        let plan = TestFixtures.event(day: 5, hour: 10)
        XCTAssertEqual(make(at: 0, items: [plan]).contentSignature, make(at: 1, items: [plan]).contentSignature)
        XCTAssertNotEqual(make(at: 0, items: [plan]).contentSignature, make(at: 0, items: []).contentSignature)
    }

    private func hours(_ interval: DateInterval) -> [Int] {
        [interval.start, interval.end].map { Calendar.mira.component(.hour, from: $0) }
    }
}
