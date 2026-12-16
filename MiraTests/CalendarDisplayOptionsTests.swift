import XCTest
@testable import Mira

final class CalendarDisplayOptionsTests: XCTestCase {
    func testAgendaDefaultsToPinnedAndPreservesSavedModes() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defer { defaults.removeObject(forKey: CalendarDisplayOptions.storageKey) }
        var options = CalendarDisplayOptions.load(from: defaults)
        XCTAssertEqual(options.agendaPresentation, .pinned)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(options)) as? [String: Any])
        legacy["alwaysShowsAgenda"] = true
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: CalendarDisplayOptions.storageKey)
        options = CalendarDisplayOptions.load(from: defaults)
        XCTAssertEqual(options.agendaPresentation, .always)
        for mode in [CalendarDisplayOptions.AgendaPresentation.onTap, .pinned, .always] {
            options.agendaPresentation = mode
            options.save(to: defaults)
            XCTAssertEqual(CalendarDisplayOptions.load(from: defaults).agendaPresentation, mode)
        }
    }

    @MainActor
    func testMonthPreviewGivesRealEventsFirstClaimOnEverySlot() {
        let dense = MonthCalendarGrid.previewCounts(events: 2, tentatives: 1, limit: 2)
        XCTAssertEqual(dense.events, 2)
        XCTAssertEqual(dense.tentatives, 0)
        XCTAssertEqual(dense.hidden, 1)

        let hasRoom = MonthCalendarGrid.previewCounts(events: 1, tentatives: 2, limit: 2)
        XCTAssertEqual(hasRoom.events, 1)
        XCTAssertEqual(hasRoom.tentatives, 1)
        XCTAssertEqual(hasRoom.hidden, 1)
    }

    func testRokuyoUsesLunarMonthAndDayInTokyo() throws {
        let newYear = try date("2026-02-17")
        XCTAssertEqual(CalendarDisplayOptions.rokuyo(for: newYear), "先勝")
        XCTAssertEqual(CalendarDisplayOptions.rokuyo(for: newYear.addingDays(1)), "友引")
        XCTAssertEqual(CalendarDisplayOptions.rokuyo(for: newYear.addingDays(4)), "大安")
    }

    func testWeekNumberUsesSelectedWeekStartAtYearBoundary() throws {
        let day = try date("2021-01-03")
        XCTAssertEqual(CalendarDisplayOptions.weekNumber(for: day, startingOn: .monday), 53)
        XCTAssertEqual(CalendarDisplayOptions.weekNumber(for: day, startingOn: .sunday), 1)
        XCTAssertEqual(WeekStartDay.wednesday.weekdaySymbols, ["水", "木", "金", "土", "日", "月", "火"])
    }

    func testSettingsPersistAndApplyToNewDraftsAndTimeInput() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = CalendarDisplayOptions.load(from: defaults)
        options.showsStartTime = false
        options.showsRokuyo = true
        options.labelStyle = .color
        options.daysOff = [1, 7]
        options.defaultsToAllDay = true
        options.minuteInterval = 15
        options.newEventMinutes = 45
        options.save(to: defaults)
        XCTAssertEqual(CalendarDisplayOptions.load(from: defaults), options)
        let day = try date("2026-09-03")
        let draft = options.newEventDraft(on: day)
        XCTAssertTrue(draft.isAllDay)
        XCTAssertEqual(draft.endTime.timeIntervalSince(draft.startTime), 45 * 60)
        XCTAssertEqual(options.timeEntered("18:45", on: day), day.setting(hour: 18, minute: 45))
        XCTAssertNil(options.timeEntered("18:46", on: day))
        XCTAssertNil(options.timeEntered("24:00", on: day))
    }

    func testDuplicateDetectionOnlyRemovesMatchingLocalStandaloneEvents() throws {
        let day = try date("2026-09-03")
        func item(at hour: Int, occupiesTime: Bool? = nil, source: UUID? = nil) -> CalendarItemSnapshot {
            CalendarItemSnapshot(id: UUID(), title: "ランチ", startDate: day.setting(hour: hour),
                                        endDate: day.setting(hour: hour + 1), isAllDay: false, kind: .confirmed, marginKind: nil,
                                        loadClass: .normal, loadReason: "", bufferBeforeMinutes: 0,
                                        bufferAfterMinutes: 0, isImportantTime: false, sourceID: source, occupiesTime: occupiesTime)
        }
        let matching = [item(at: 12), item(at: 12)].sorted { $0.id.uuidString < $1.id.uuidString }
        let kept = matching[0]
        let copy = matching[1]
        let memo = item(at: 12, occupiesTime: false)
        let linked = item(at: 12, source: UUID())
        XCTAssertEqual(CalendarDisplayOptions.duplicateIDs(in: [copy, memo, kept, linked, item(at: 13)]), [copy.id])
    }

    func testMonthEventChipShowsOnlyKnownSingleDayStartTimesByDefault() {
        var options = CalendarDisplayOptions()
        var event = TestFixtures.event(day: 2, hour: 9)
        event.startDate = event.startDate.setting(hour: 9, minute: 5)
        XCTAssertEqual(options.startTime(for: event), "9:05")
        XCTAssertEqual(options.startTime(for: TestFixtures.event(day: 2, hour: 12)), "12:00")
        XCTAssertEqual(options.startTime(for: TestFixtures.event(day: 2, hour: 18, kind: .margin)), "18:00")

        var eveningEvent = TestFixtures.event(day: 2, hour: 22)
        XCTAssertEqual(options.startTime(for: eveningEvent), "22:00")
        options.uses24HourTime = false
        XCTAssertEqual(options.startTime(for: eveningEvent), "午後10:00")
        eveningEvent.endDate.addTimeInterval(60)
        XCTAssertNil(options.startTime(for: eveningEvent))

        var allDay = event
        allDay.isAllDay = true
        XCTAssertNil(options.startTime(for: allDay))
        var timeUnknown = event
        timeUnknown.exactTimeKnown = false
        XCTAssertNil(options.startTime(for: timeUnknown))

        options.showsStartTime = false
        XCTAssertNil(options.startTime(for: event))
    }

    func testKeyboardTimeRequiresCompleteMinutesAndAcceptsCompactInput() throws {
        let day = try date("2026-09-03")
        let options = CalendarDisplayOptions()
        XCTAssertNil(options.timeEntered("12:3", on: day))
        XCTAssertNil(options.timeEntered("1::23", on: day))
        XCTAssertNil(options.timeEntered("12x30", on: day))
        XCTAssertEqual(options.timeEntered("930", on: day), day.setting(hour: 9, minute: 30))
        XCTAssertEqual(options.timeEntered("1:23", on: day), day.setting(hour: 1, minute: 23))
        XCTAssertEqual(options.timeEntered("1230", on: day), day.setting(hour: 12, minute: 30))
    }

    func testAvailabilityPreviewUsesOnlyValidUncommittedKeyboardTimes() throws {
        let day = try date("2026-09-03")
        var options = CalendarDisplayOptions()
        options.showsTimeKeyboard = true
        let start = day.setting(hour: 18)
        let end = day.setting(hour: 10, minute: 15)
        XCTAssertEqual(options.previewDuration(start: start, end: end, startInput: "930", endInput: nil), 45)
        XCTAssertEqual(options.previewDuration(start: start, end: end, startInput: "930", endInput: "11:00"), 90)
        XCTAssertEqual(options.previewDuration(start: start, end: end, startInput: "9:3", endInput: "1260"), 975)
        options.showsTimeKeyboard = false
        XCTAssertEqual(options.previewDuration(start: start, end: end, startInput: "930", endInput: nil), 975)
    }

    func testShortConsecutiveEventsAtTimelineEndStayInSeparateLanes() throws {
        let day = try date("2026-09-03")
        func event(hour: Int = 16, at minute: Int) -> CalendarItemSnapshot {
            CalendarItemSnapshot(id: UUID(), title: "予定", startDate: day.setting(hour: hour, minute: minute),
                                 endDate: day.setting(hour: hour, minute: minute + 5), isAllDay: false,
                                 kind: .confirmed, marginKind: nil, loadClass: .normal, loadReason: "",
                                 bufferBeforeMinutes: 0, bufferAfterMinutes: 0, isImportantTime: false)
        }
        let earlier = event(hour: 15, at: 0)
        let first = event(at: 45)
        let second = event(at: 50)
        let interval = DateInterval(start: day.setting(hour: 9), end: day.setting(hour: 17))
        let placements = TimelinePlacement.layout([second, earlier, first], in: interval, hourHeight: 64, timelineHeight: 512)
        XCTAssertEqual(placements.map(\.id), [earlier.id, first.id, second.id])
        XCTAssertEqual(placements.map(\.lane), [0, 0, 1])
        XCTAssertEqual(placements.map(\.laneCount), [1, 2, 2])
        XCTAssertEqual(placements.suffix(2).map { $0.y + $0.height }, [512, 512])
    }

    func testDenseTimelineContentFitsEveryCardWithoutShrinkingTapTargets() throws {
        let day = try date("2026-09-03")
        let events = (45..<53).map { minute in
            CalendarItemSnapshot(id: UUID(), title: "予定", startDate: day.setting(hour: 16, minute: minute),
                                 endDate: day.setting(hour: 16, minute: minute + 1), isAllDay: false,
                                 kind: .confirmed, marginKind: nil, loadClass: .normal, loadReason: "",
                                 bufferBeforeMinutes: 0, bufferAfterMinutes: 0, isImportantTime: false)
        }
        let interval = DateInterval(start: day.setting(hour: 16), end: day.setting(hour: 17))
        let placements = TimelinePlacement.layout(events, in: interval, hourHeight: 64, timelineHeight: 64)
        let viewport: CGFloat = 300
        let contentWidth = TimelinePlacement.contentWidth(for: placements, viewportWidth: viewport)
        XCTAssertEqual(placements.map(\.lane), Array(0..<8))
        XCTAssertEqual(placements.map { $0.laneWidth(in: viewport) }, Array(repeating: 44, count: 8))
        XCTAssertGreaterThan(contentWidth, viewport)
        XCTAssertEqual(placements.map { $0.laneOffset(in: viewport) + $0.laneWidth(in: viewport) }.max(), contentWidth)
    }

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(DateFormatter.mira("yyyy-MM-dd").date(from: value))
    }
}
