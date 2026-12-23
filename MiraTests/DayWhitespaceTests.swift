import XCTest
@testable import Mira

final class DayWhitespaceTests: XCTestCase {
    private let day = TestFixtures.date(day: 2)

    func testEmptyDayIsSixteenHoursAndFullRing() {
        let value = measure([])
        XCTAssertEqual(value.availableMinutes, 960)
        XCTAssertEqual(value.fraction, 1)
    }

    func testMeterDirectionShowsComplementaryFractionsAndDurations() {
        let empty = measure([])
        let partial = measure([TestFixtures.event(day: 2, hour: 10, duration: 4)])
        let full = measure([TestFixtures.event(day: 2, hour: 7, duration: 16)])

        XCTAssertEqual([empty, partial, full].map { $0.fraction(for: .remaining) }, [1, 0.75, 0])
        XCTAssertEqual([empty, partial, full].map { $0.fraction(for: .occupied) }, [0, 0.25, 1])
        XCTAssertEqual(partial.durationText(for: .remaining), "12時間")
        XCTAssertEqual(partial.durationText(for: .occupied), "4時間")
    }

    func testRingFillsAndDrainsFromTheTopClockwise() {
        let days = [
            measure([]),
            measure([TestFixtures.event(day: 2, hour: 10, duration: 4)]),
            measure([TestFixtures.event(day: 2, hour: 10, duration: 12)]),
            measure([TestFixtures.event(day: 2, hour: 7, duration: 16)])
        ]

        XCTAssertEqual(days.map { WhitespaceRing.activeArc(fraction: $0.fraction(for: .remaining), direction: .remaining) },
                       [0...1, 0.25...1, 0.75...1, 1...1])
        XCTAssertEqual(days.map { WhitespaceRing.activeArc(fraction: $0.fraction(for: .occupied), direction: .occupied) },
                       [0...0, 0...0.25, 0...0.75, 0...1])
    }

    func testWorkAndOverlappingEventsAreOnlyCountedOnce() {
        let events = [TestFixtures.event(day: 2, hour: 10, duration: 2),
                      TestFixtures.event(day: 2, hour: 17, duration: 3)]
        let rules = [BaseAvailabilityRule(weekday: 4, startMinute: 540, endMinute: 1080)]
        let value = measure(events, rules: rules)
        XCTAssertEqual(value.availableMinutes, 300) // 7–9 and 20–23
        XCTAssertEqual(value.fraction, 5.0 / 16, accuracy: 0.001)
    }

    func testMemosBirthdaysProtectedTimeAndBuffersDoNotConsumeWhitespace() {
        var memo = TestFixtures.event(day: 2)
        memo.occupiesTime = false
        var allDay = TestFixtures.event(day: 2, hour: 0, duration: 24)
        allDay.isAllDay = true
        allDay.occupiesTime = false
        let birthday = TestFixtures.event(day: 2, kind: .birthday)
        let rest = TestFixtures.event(day: 2, kind: .margin, marginKind: .rest)
        var actualEvent = TestFixtures.event(day: 2, hour: 18, duration: 1)
        actualEvent.bufferBeforeMinutes = 60
        actualEvent.bufferAfterMinutes = 60
        XCTAssertEqual(measure([memo, allDay, birthday, rest, actualEvent]).availableMinutes, 900)
        allDay.occupiesTime = nil
        XCTAssertEqual(measure([allDay]).availableMinutes, 0)
    }

    func testClipsOvernightEventsAndExcludesOtherDays() {
        let overnight = TestFixtures.event(day: 1, hour: 22, duration: 11)
        let late = TestFixtures.event(day: 2, hour: 22, duration: 5)
        let tomorrow = TestFixtures.event(day: 3)
        XCTAssertEqual(measure([overnight, late, tomorrow]).availableMinutes, 780)
    }

    func testBaseRulesOutsideAwakeWindowAndDuplicatesAreClipped() {
        let rules = [BaseAvailabilityRule(weekday: 4, startMinute: 0, endMinute: 480),
                     BaseAvailabilityRule(weekday: 4, startMinute: 0, endMinute: 480),
                     BaseAvailabilityRule(weekday: 4, startMinute: 1320, endMinute: 1440),
                     BaseAvailabilityRule(weekday: 5, startMinute: 540, endMinute: 1080)]
        XCTAssertEqual(measure([], rules: rules).availableMinutes, 840)
    }

    @MainActor
    func testOccupancyChoiceSurvivesEntityRoundTripAndOldJSON() throws {
        var event = TestFixtures.event(day: 2)
        event.occupiesTime = false
        let entity = CalendarItemEntity(snapshot: event)
        XCTAssertFalse(entity.snapshot.countsAgainstWhitespace)
        event.occupiesTime = true
        entity.apply(event)
        XCTAssertTrue(entity.snapshot.countsAgainstWhitespace)
        let encoded = try JSONEncoder().encode(event)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "occupiesTime")
        let old = try JSONDecoder().decode(CalendarItemSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(old.countsAgainstWhitespace)
    }

    func testCustomHoursClipEventsAndSupportBeingAwakeAfterMidnight() {
        let day = TestFixtures.date(day: 2)
        let events = [TestFixtures.event(day: 2, hour: 1, duration: 2),
                      TestFixtures.event(day: 2, hour: 7, duration: 2),
                      TestFixtures.event(day: 2, hour: 18, duration: 4),
                      TestFixtures.event(day: 3, hour: 0, duration: 2)]
        let early = DayWhitespace(date: day, items: events, baseRules: [],
                                  sleepSchedule: SleepSchedule(wakeMinute: 8 * 60, bedtimeMinute: 20 * 60))
        XCTAssertEqual(early.awakeMinutes, 720)
        XCTAssertEqual(early.availableMinutes, 540)
        let overnight = DayWhitespace(date: day, items: events, baseRules: [],
                                      sleepSchedule: SleepSchedule(wakeMinute: 20 * 60, bedtimeMinute: 2 * 60))
        XCTAssertEqual(overnight.awakeMinutes, 360)
        XCTAssertEqual(overnight.availableMinutes, 120)
    }

    private func measure(_ items: [CalendarItemSnapshot], rules: [BaseAvailabilityRule] = []) -> DayWhitespace {
        DayWhitespace(date: day, items: items, baseRules: rules)
    }
}
