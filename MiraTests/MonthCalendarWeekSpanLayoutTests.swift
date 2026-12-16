import SwiftUI
import XCTest
@testable import Mira

final class MonthCalendarWeekSpanLayoutTests: XCTestCase {
    func testTimedEventSpansTwoDaysWithinWeek() throws {
        let event = TestFixtures.event(day: 2, hour: 23, duration: 2)
        let segment = try XCTUnwrap(layout([event]).segments.first)

        XCTAssertEqual(segment.id, event.id)
        XCTAssertEqual(segment.columns, 2...3)
        XCTAssertFalse(segment.continuesBefore)
        XCTAssertFalse(segment.continuesAfter)
    }

    func testAllDayMemoSpansThroughLastOccupiedDay() throws {
        var memo = TestFixtures.event(day: 2, hour: 0, duration: 72, occupiesTime: false)
        memo.isAllDay = true
        let segment = try XCTUnwrap(layout([memo]).segments.first)

        XCTAssertFalse(segment.item.countsAgainstWhitespace)
        XCTAssertEqual(segment.columns, 2...4)
    }

    func testAllDayEventWrapsWithoutCreatingAChipOnItsExclusiveEndDate() throws {
        var event = TestFixtures.event(day: 6, hour: 0, duration: 48, occupiesTime: true)
        event.isAllDay = true
        let firstWeek = try XCTUnwrap(layout([event]).segments.first)
        let nextWeek = try XCTUnwrap(layout([event], weekStart: 7).segments.first)

        XCTAssertEqual(firstWeek.columns, 6...6)
        XCTAssertFalse(firstWeek.continuesBefore)
        XCTAssertTrue(firstWeek.continuesAfter)
        XCTAssertEqual(nextWeek.columns, 0...0)
        XCTAssertTrue(nextWeek.continuesBefore)
        XCTAssertFalse(nextWeek.continuesAfter)
    }

    func testOverlappingSpansUseDifferentLanesAndDisjointSpansReuseLowestLane() {
        let first = TestFixtures.event(day: 1, hour: 0, duration: 48)
        let overlapping = TestFixtures.event(day: 2, hour: 0, duration: 72)
        let last = TestFixtures.event(day: 3, hour: 0, duration: 48)
        let result = layout([last, overlapping, first], limits: Array(repeating: 2, count: 7))

        XCTAssertEqual(result.segments.map(\.id), [first.id, overlapping.id, last.id])
        XCTAssertEqual(result.segments.map(\.lane), [0, 1, 0])
        XCTAssertEqual(result.reservedLanes(at: 0), 0)
        XCTAssertEqual(result.reservedLanes(at: 1), 1)
        XCTAssertEqual(result.reservedLanes(at: 2), 2)
    }

    func testSingleUsesFirstLaneAboveContinuingSecondLaneSpan() {
        let first = TestFixtures.event(day: 1, hour: 0, duration: 48)
        let continuing = TestFixtures.event(day: 2, hour: 0, duration: 48)
        let single = TestFixtures.event(day: 3)
        let result = layout([first, continuing, single], limits: Array(repeating: 2, count: 7))

        XCTAssertEqual(result.reservedLanes(at: 3), 2)
        let preview = result.previewCounts(at: 3, items: [continuing, single], tentatives: 0, limit: 2)
        XCTAssertEqual(preview.events, 1)
        XCTAssertEqual(preview.hidden, 0)
    }

    func testOverflowIncludesHiddenSpansSinglesAndTentativesButNotRenderedBars() {
        let first = TestFixtures.event(day: 1, hour: 0, duration: 48)
        let hiddenSpan = TestFixtures.event(day: 2, hour: 0, duration: 48)
        let single = TestFixtures.event(day: 2)
        let result = layout([hiddenSpan, single, first])

        let full = result.previewCounts(at: 2, items: [first, hiddenSpan, single], tentatives: 1, limit: 1)
        XCTAssertEqual(full.events, 0)
        XCTAssertEqual(full.tentatives, 0)
        XCTAssertEqual(full.hidden, 3)

        let roomForSingle = result.previewCounts(at: 2, items: [first, hiddenSpan, single], tentatives: 1, limit: 2)
        XCTAssertEqual(roomForSingle.events, 1)
        XCTAssertEqual(roomForSingle.tentatives, 0)
        XCTAssertEqual(roomForSingle.hidden, 2)

        let roomForTentative = result.previewCounts(at: 2, items: [first, hiddenSpan], tentatives: 1, limit: 2)
        XCTAssertEqual(roomForTentative.events, 0)
        XCTAssertEqual(roomForTentative.tentatives, 1)
        XCTAssertEqual(roomForTentative.hidden, 1)
    }

    func testSpanIsHiddenAcrossEntireRowWhenAColumnHasNoRoom() {
        let event = TestFixtures.event(day: 2, hour: 0, duration: 48)
        let result = layout([event], limits: [1, 1, 0, 1, 1, 1, 1])

        XCTAssertTrue(result.segments.isEmpty)
        XCTAssertEqual(result.spanningIDs, [event.id])
        XCTAssertEqual(result.previewCounts(at: 2, items: [event], tentatives: 0, limit: 1).hidden, 1)
        XCTAssertEqual(result.previewCounts(at: 3, items: [event], tentatives: 0, limit: 0).hidden, 1)
    }

    func testEmptyLayoutAndSingleDayOrReversedIntervalsDoNotProduceSpans() {
        let empty = layout([])
        XCTAssertTrue(empty.segments.isEmpty)
        XCTAssertEqual(empty.previewCounts(at: 2, items: [], tentatives: 0, limit: 1).hidden, 0)

        let endsAtMidnight = TestFixtures.event(day: 2, hour: 23, duration: 1)
        let reversed = TestFixtures.event(day: 3, hour: 10, duration: -2)
        let outsideWeek = TestFixtures.event(day: 18, hour: 0, duration: 48)
        let result = layout([endsAtMidnight, reversed, outsideWeek])
        XCTAssertTrue(result.spanningIDs.isEmpty)
        XCTAssertTrue(result.segments.isEmpty)
    }

    private func layout(
        _ items: [CalendarItemSnapshot], weekStart: Int = 0, limits: [Int] = Array(repeating: 1, count: 7)
    ) -> MonthCalendarWeekSpanLayout {
        let days = (weekStart..<weekStart + 7).map { TestFixtures.date(day: $0, hour: 0) }
        return MonthCalendarWeekSpanLayout(days: days, items: items, laneLimits: limits, calendar: TestFixtures.calendar)
    }
}
