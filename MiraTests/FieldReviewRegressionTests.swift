import Foundation
import SwiftData
import XCTest
@testable import Mira

@MainActor
final class FieldReviewRegressionTests: XCTestCase {
    func testDemoBusyAllDayEventsExplicitlyOccupyTime() throws {
        let store = try makeStore()
        try DemoSeeder.seedBaseline(in: store.context, clock: DemoClock.standard)
        try store.refresh()
        let allDayEvents = store.items.filter { $0.kind == .confirmed && $0.isAllDay }
        XCTAssertFalse(allDayEvents.isEmpty)
        XCTAssertTrue(allDayEvents.allSatisfy { $0.occupiesTime == true && $0.countsAgainstWhitespace })
        XCTAssertTrue(store.items.filter { $0.kind == .birthday }.allSatisfy { !$0.countsAgainstWhitespace })
    }

    func testComfortLevelsHaveDistinctCountsEvenForABusyMonth() {
        let engine = MarginRecommendationEngine()
        for items in [[], (1...20).map { TestFixtures.event(day: $0, load: .heavy) }] {
            let low = engine.recommend(month: TestFixtures.september, items: items, comfort: .low)
            let standard = engine.recommend(month: TestFixtures.september, items: items, comfort: .standard)
            let high = engine.recommend(month: TestFixtures.september, items: items, comfort: .high)
            for kind in [MarginKind.rest, .reading, .personalProject, .importantPeople] {
                XCTAssertEqual(low.targets[kind], 1)
                XCTAssertGreaterThan(standard.targets[kind, default: 0], 1)
                XCTAssertGreaterThan(high.targets[kind, default: 0], standard.targets[kind, default: 0])
            }
        }
    }

    func testShortDurationAndIndependentCustomGoalsSurvivePlacementAndRebalance() throws {
        let store = try makeStore()
        XCTAssertTrue(store.addCustomGoal(title: "ギター", target: 1, durationMinutes: 30, month: TestFixtures.september))
        XCTAssertTrue(store.addCustomGoal(title: "ジョギング", target: 1, durationMinutes: 90, month: TestFixtures.september))
        let proposal = try XCTUnwrap(store.activeRebalanceProposal)
        XCTAssertEqual(Set(proposal.moves.map(\.title)), ["ギター", "ジョギング"])
        XCTAssertTrue(store.applyRebalanceProposal(proposal))
        XCTAssertEqual(store.items.count, 2)
        for goal in store.currentMonthGoals {
            let item = try XCTUnwrap(store.items.first { goal.matches($0) })
            XCTAssertEqual(item.endDate.timeIntervalSince(item.startDate), Double(goal.effectiveDurationMinutes * 60))
            XCTAssertEqual(store.progress(for: goal).current, 1)
        }
        store.autoPlaceMargins(for: TestFixtures.september)
        XCTAssertEqual(store.items.count, 2, "Already met custom goals must not be placed again")
        store.ensurePlan(for: TestFixtures.september.addingMonths(1), provisional: false)
        let october = store.goals.filter { $0.month == 10 }
        XCTAssertEqual(Set(october.map(\.title)), ["ギター", "ジョギング"])
        XCTAssertEqual(Set(october.map(\.effectiveDurationMinutes)), [30, 90])
    }

    func testOnlyCopiedFutureGoalsAreTentativeUntilExplicitlyConfirmed() throws {
        let store = try makeStore()
        let september = TestFixtures.september
        let october = september.addingMonths(1)
        let november = september.addingMonths(2)
        store.ensurePlan(for: september)
        XCTAssertFalse(store.goals.contains(where: \.isTentative))

        store.selectedMonth = october
        store.ensurePlan(for: october, provisional: false)
        let copied = try XCTUnwrap(store.currentMonthGoals.first)
        XCTAssertTrue(store.currentMonthHasTentativeGoals)
        store.updateGoal(copied, target: 9)
        XCTAssertTrue(store.currentMonthHasTentativeGoals)
        store.ensurePlan(for: november)
        store.confirmMarginPlan(for: october)

        let reopened = MiraStore(container: store.container, classifier: RuleBasedSemanticClassifier(),
                                 conversationInterpreter: RuleBasedConversationInterpreter())
        try reopened.refresh()
        reopened.selectedMonth = october
        reopened.ensurePlan(for: october)
        XCTAssertFalse(reopened.currentMonthHasTentativeGoals)
        XCTAssertEqual(reopened.currentMonthGoals.first { $0.id == copied.id }?.targetCount, 9)
        reopened.selectedMonth = november
        XCTAssertTrue(reopened.currentMonthHasTentativeGoals)

        let noPreviousGoals = september.addingMonths(5)
        reopened.selectedMonth = noPreviousGoals
        reopened.ensurePlan(for: noPreviousGoals)
        XCTAssertFalse(reopened.currentMonthHasTentativeGoals)
    }

    func testEditedDurationIsPreservedByRecommendationsAndAutomaticPlacement() throws {
        let store = try makeStore()
        let goal = TestFixtures.goal(.rest, count: 1)
        store.context.insert(MarginGoalEntity(snapshot: goal))
        try store.context.save()
        try store.refresh()
        store.updateGoal(goal, target: 1, durationMinutes: 90)
        store.updateMarginRecommendation(for: TestFixtures.september)
        store.applyCurrentMarginRecommendation()
        let saved = try XCTUnwrap(store.goals.first { $0.id == goal.id })
        XCTAssertEqual(saved.effectiveDurationMinutes, 90)
        let rest = store.items.filter { saved.matches($0) }
        XCTAssertFalse(rest.isEmpty)
        XCTAssertTrue(rest.allSatisfy { $0.endDate.timeIntervalSince($0.startDate) == 5400 && !$0.isAllDay })
    }

    func testMultipleCustomGoalDeficitsAreSummedAndAConsumedGoalIsReported() throws {
        let store = try makeStore()
        XCTAssertTrue(store.addCustomGoal(title: "ギター", target: 1, durationMinutes: 30, month: TestFixtures.september))
        XCTAssertTrue(store.addCustomGoal(title: "運動", target: 1, durationMinutes: 90, month: TestFixtures.september))
        let guitar = try XCTUnwrap(store.goals.first { $0.title == "ギター" })
        XCTAssertTrue(store.addMargin(kind: .custom, on: TestFixtures.date(day: 15), goalID: guitar.id))
        let event = TestFixtures.event(day: 15, hour: 13)
        XCTAssertEqual(store.currentGoalDeficits(in: TestFixtures.september)[.custom], 1)
        XCTAssertEqual(store.projectedGoalDeficits(afterAdding: event)[.custom], 2)
        XCTAssertEqual(store.worsenedGoalDeficits(afterAdding: event)[.custom], 2)
    }

    func testManuallyChosenCustomGoalKeepsItsOwnTitleDurationAndProtection() throws {
        let store = try makeStore()
        XCTAssertTrue(store.addCustomGoal(title: "ギター", target: 1, durationMinutes: 30, month: TestFixtures.september))
        XCTAssertTrue(store.addCustomGoal(title: "運動", target: 1, durationMinutes: 90, month: TestFixtures.september))
        let guitar = try XCTUnwrap(store.goals.first { $0.title == "ギター" })
        let sport = try XCTUnwrap(store.goals.first { $0.title == "運動" })
        XCTAssertTrue(store.addMargin(kind: .custom, on: TestFixtures.date(day: 15), goalID: guitar.id))
        XCTAssertTrue(store.addMargin(kind: .custom, on: TestFixtures.date(day: 16), goalID: sport.id))
        let item = try XCTUnwrap(store.items.first { sport.matches($0) })
        XCTAssertEqual(item.title, "運動")
        XCTAssertEqual(item.endDate.timeIntervalSince(item.startDate), 5400)
        let proposed = TestFixtures.event(day: 16, hour: 13)
        let impact = store.protectionEngine.analyze(proposedEvent: proposed, month: TestFixtures.september,
                                                   items: store.items, goals: store.goals, relocationCandidates: [])
        XCTAssertEqual(impact.protectionLevel, .finalDefense)
    }

    func testDismissedRebalanceStaysDismissedWhenNothingChanged() throws {
        let store = try makeStore()
        XCTAssertTrue(store.addCustomGoal(title: "ギター", target: 1, durationMinutes: 30, month: TestFixtures.september))
        let proposal = try XCTUnwrap(store.activeRebalanceProposal)
        store.dismissRebalanceProposal(proposal)
        store.recalculateBalance(for: TestFixtures.september)
        XCTAssertNil(store.activeRebalanceProposal)
    }

    func testSelectedMonthCannotPickUpTheLatestProposalFromAnotherMonth() throws {
        let store = try makeStore()
        let october = TestFixtures.september.addingMonths(1)
        let november = october.addingMonths(1)
        let first = RebalanceProposal(month: october, moves: [], summary: "10月の案", stateHash: "october", createdAt: TestFixtures.date(day: 1))
        let second = RebalanceProposal(month: november, moves: [], summary: "11月の案", stateHash: "november", createdAt: TestFixtures.date(day: 2))
        store.context.insert(RebalanceProposalEntity(proposal: first))
        store.context.insert(RebalanceProposalEntity(proposal: second))
        try store.context.save()
        store.selectedMonth = october
        try store.refresh()
        XCTAssertEqual(store.activeRebalanceProposal?.id, first.id)
        store.selectedMonth = november
        XCTAssertEqual(store.activeRebalanceProposal?.id, second.id)
        store.selectedMonth = october
        store.recalculateBalance(for: november)
        XCTAssertEqual(store.activeRebalanceProposal?.id, first.id)
        try store.refresh()
        XCTAssertEqual(store.activeRebalanceProposal?.month, october)
    }

    func testOnePlacedMarginCanChangeDurationAndUndoWithoutChangingItsGoal() async throws {
        let store = try makeStore()
        let goal = TestFixtures.goal(.rest, count: 1)
        store.context.insert(MarginGoalEntity(snapshot: goal))
        try store.context.save()
        try store.refresh()
        XCTAssertTrue(store.addMargin(kind: .rest, on: TestFixtures.date(day: 15)))
        let original = try XCTUnwrap(store.items.first)
        store.rescheduleItem(id: original.id, toStart: original.startDate, durationSeconds: 1800)
        XCTAssertNil(store.pendingChangePreview)
        let shortened = try XCTUnwrap(store.items.first)
        XCTAssertEqual(shortened.id, original.id)
        XCTAssertEqual(shortened.endDate.timeIntervalSince(shortened.startDate), 1800)
        XCTAssertFalse(shortened.isAllDay)
        XCTAssertEqual(store.goals.first?.effectiveDurationMinutes, 720)
        await store.undoLastCalendarMutation()
        XCTAssertEqual(store.items, [original])
    }

    func testExtendingAMarginIntoAnEventNeedsAReviewAndDoesNotSilentlySave() throws {
        let store = try makeStore()
        var margin = TestFixtures.event(day: 15, hour: 13, duration: 1, kind: .margin, marginKind: .reading)
        margin.endDate = margin.startDate.addingTimeInterval(1800)
        let event = TestFixtures.event(day: 15, hour: 14)
        store.context.insert(CalendarItemEntity(snapshot: margin))
        store.context.insert(CalendarItemEntity(snapshot: event))
        try store.context.save()
        try store.refresh()
        store.rescheduleItem(id: margin.id, toStart: margin.startDate, durationSeconds: 7200)
        XCTAssertNotNil(store.pendingChangePreview)
        XCTAssertEqual(store.items.first { $0.id == margin.id }, margin)
    }

    func testImportedCalendarAppearsInThisWeeksChatDayAndWidgetWithoutNextWeeksEvents() async throws {
        let store = try makeStore()
        store.chatAgent = RuleBasedChatAgent()
        store.clock = DemoClock(now: TestFixtures.date(day: 16, hour: 10))
        let thisWeek = deviceEvent("iPhoneの面談", start: TestFixtures.date(day: 17, hour: 13))
        let nextWeek = deviceEvent("来週の面談", start: TestFixtures.date(day: 21, hour: 13))
        try store.mergeDeviceCalendarEvents([thisWeek, nextWeek], in: MonthKey(date: TestFixtures.september).interval, selectedIDs: ["phone"])
        store.selectedMonth = TestFixtures.september.addingMonths(4)
        store.selectedDate = thisWeek.start
        XCTAssertTrue(store.selectedDayItems.contains { $0.title == thisWeek.title })
        XCTAssertTrue(MiraStore.widgetSnapshot(items: store.items, now: store.now).entries.contains { $0.title == thisWeek.title })
        await store.sendChat("今週の予定は？")
        let cards = try XCTUnwrap(store.chatMessages.last).cards
        let schedules = cards.compactMap { card -> ChatScheduleSummary? in
            if case .schedule(let schedule) = card { return schedule }
            return nil
        }
        let schedule = try XCTUnwrap(schedules.first)
        XCTAssertTrue(schedule.items.contains { $0.title == thisWeek.title })
        XCTAssertFalse(schedule.items.contains { $0.title == nextWeek.title })
    }

    func testCalendarSyncUpdatesInPlaceRemovesDeletedEventsAndKeepsMiraEvents() throws {
        let store = try makeStore()
        let local = TestFixtures.event(title: "Miraの予定", day: 15)
        store.context.insert(CalendarItemEntity(snapshot: local))
        try store.context.save()
        let imported = deviceEvent("iPhoneの予定", start: TestFixtures.date(day: 16))
        let interval = MonthKey(date: TestFixtures.september).interval
        try store.mergeDeviceCalendarEvents([imported], in: interval, selectedIDs: ["phone"])
        let id = try XCTUnwrap(store.items.first { $0.title == imported.title }).id
        var changed = imported
        changed.title = "変更された予定"
        changed.start = imported.start.addingTimeInterval(3600)
        changed.end = imported.end.addingTimeInterval(3600)
        try store.mergeDeviceCalendarEvents([changed], in: interval, selectedIDs: ["phone"])
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first { $0.id == id }?.title, changed.title)
        try store.mergeDeviceCalendarEvents([], in: interval, selectedIDs: ["phone"])
        XCTAssertEqual(store.items, [local])
    }

    func testFriendViewShowsDaytimeBusyAndEveningFreeWithoutNames() {
        let event = TestFixtures.event(title: "秘密の予定", day: 15, hour: 13)
        let availability = FriendAvailability(date: event.startDate, items: [event])
        XCTAssertEqual(availability.bands.map(\.isBusy), [false, true, false])
        XCTAssertFalse(availability.summary.contains(event.title))
        let work = BaseAvailabilityRule(weekday: Calendar.mira.component(.weekday, from: event.startDate), startMinute: 540, endMinute: 1080)
        let workingDay = FriendAvailability(date: event.startDate, items: [], baseRules: [work])
        XCTAssertEqual(workingDay.bands.map(\.isBusy), [true, true, false])
    }

    func testMultidayAndAllDayEventsAlsoCoverFollowingDaysButNotTheirEndDay() {
        var event = TestFixtures.event(day: 14)
        event.startDate = TestFixtures.date(day: 14, hour: 0)
        event.endDate = TestFixtures.date(day: 16, hour: 0)
        event.isAllDay = true
        event.occupiesTime = true
        XCTAssertTrue(event.overlapsDay(TestFixtures.date(day: 15)))
        XCTAssertFalse(event.overlapsDay(TestFixtures.date(day: 16)))
        XCTAssertEqual(FriendAvailability(date: TestFixtures.date(day: 15), items: [event]).summary, "終日予定")
        XCTAssertEqual(FriendAvailability(date: TestFixtures.date(day: 16), items: [event]).summary, "終日空き")
    }

    func testSchedulingAndDemoClockUseTheDeviceTimeZone() {
        let local = TimeZone.current
        XCTAssertEqual(Calendar.mira.timeZone.identifier, local.identifier)
        XCTAssertEqual(MiraWidgetCalendar.calendar.timeZone.identifier, local.identifier)
        XCTAssertEqual(DateFormatter.mira("yyyy-MM-dd HH:mm").string(from: DemoClock.standard.now), "2026-09-01 10:00")
    }

    func testImportedAllDayEventKeepsItsLocalDayAcrossDaylightSaving() throws {
        let calendar = Calendar.mira(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let iso = ISO8601DateFormatter()
        // EventKit returns floating all-day bounds in the device time zone.
        let start = try XCTUnwrap(iso.date(from: "2026-11-01T07:00:00Z"))
        let end = try XCTUnwrap(iso.date(from: "2026-11-02T08:00:00Z"))
        let store = try makeStore()
        var event = deviceEvent("All-day", start: start)
        event.end = end
        event.allDay = true
        try store.mergeDeviceCalendarEvents([event], in: DateInterval(start: start, end: end), selectedIDs: ["phone"])

        let item = try XCTUnwrap(store.items.first)
        let label = DateFormatter.mira("yyyy-MM-dd HH:mm", calendar: calendar)
        XCTAssertTrue(item.isAllDay)
        XCTAssertEqual(label.string(from: item.startDate), "2026-11-01 00:00")
        XCTAssertEqual(label.string(from: item.endDate), "2026-11-02 00:00")
        XCTAssertFalse(item.overlapsDay(start.addingTimeInterval(-1), calendar: calendar))
        XCTAssertTrue(item.overlapsDay(end.addingTimeInterval(-1), calendar: calendar))
        XCTAssertFalse(item.overlapsDay(end, calendar: calendar))
    }

    func testImportedTimedEventCrossesMidnightInKiritimatiButNotLosAngeles() throws {
        let east = Calendar.mira(timeZone: try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati")))
        let west = Calendar.mira(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let iso = ISO8601DateFormatter()
        let start = try XCTUnwrap(iso.date(from: "2026-09-30T09:30:00Z"))
        let event = deviceEvent("Timed", start: start)
        let store = try makeStore()
        try store.mergeDeviceCalendarEvents([event], in: DateInterval(start: start, end: event.end), selectedIDs: ["phone"])

        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.startDate, event.start)
        XCTAssertEqual(item.endDate, event.end)
        let eastLabel = DateFormatter.mira("yyyy-MM-dd HH:mm", calendar: east)
        XCTAssertEqual(eastLabel.string(from: item.startDate), "2026-09-30 23:30")
        XCTAssertEqual(eastLabel.string(from: item.endDate), "2026-10-01 00:30")
        XCTAssertTrue(item.overlapsDay(start, calendar: east))
        XCTAssertTrue(item.overlapsDay(event.end, calendar: east))
        let westLabel = DateFormatter.mira("yyyy-MM-dd HH:mm", calendar: west)
        XCTAssertEqual(westLabel.string(from: item.startDate), "2026-09-30 02:30")
        XCTAssertEqual(westLabel.string(from: item.endDate), "2026-09-30 03:30")
        XCTAssertTrue(item.overlapsDay(start, calendar: west))
        XCTAssertFalse(item.overlapsDay(start.addingDays(1, calendar: west), calendar: west))
    }

    func testImportedAllDayPlansOccupyTimeButHolidaysStayMemos() throws {
        let start = TestFixtures.date(day: 10, hour: 0)
        let interval = DateInterval(start: start.addingDays(-1), end: start.addingDays(5))
        var trip = deviceEvent("徳島", start: start)
        trip.end = start.addingDays(2)
        trip.allDay = true
        trip.reference.isInformational = false
        var holiday = deviceEvent("元日", start: start)
        holiday.end = start.addingDays(1)
        holiday.allDay = true
        holiday.reference.isInformational = true
        let store = try makeStore()
        try store.mergeDeviceCalendarEvents([trip, holiday], in: interval, selectedIDs: ["phone"])

        let savedTrip = try XCTUnwrap(store.items.first { $0.title == "徳島" })
        let savedHoliday = try XCTUnwrap(store.items.first { $0.title == "元日" })
        XCTAssertTrue(savedTrip.countsAgainstWhitespace)
        XCTAssertFalse(savedHoliday.countsAgainstWhitespace)
        XCTAssertEqual(savedHoliday.bufferBeforeMinutes, 0)

        XCTAssertTrue(store.setOccupiesTime(itemID: savedTrip.id, to: false))
        XCTAssertTrue(store.setOccupiesTime(itemID: savedHoliday.id, to: true))
        try store.mergeDeviceCalendarEvents([trip, holiday], in: interval, selectedIDs: ["phone"])
        XCTAssertEqual(store.items.first { $0.id == savedTrip.id }?.countsAgainstWhitespace, false, "a refresh keeps the choice")
        XCTAssertEqual(store.items.first { $0.id == savedHoliday.id }?.countsAgainstWhitespace, true, "a refresh keeps the choice")
    }

    func testInformationalEntryOccupiesTimeOnceItGetsAStartTime() throws {
        let start = TestFixtures.date(day: 10, hour: 0)
        let interval = DateInterval(start: start, end: start.addingDays(2))
        var briefing = deviceEvent("説明会", start: start)
        briefing.end = start.addingDays(1)
        briefing.allDay = true
        briefing.reference.isInformational = true
        let store = try makeStore()
        try store.mergeDeviceCalendarEvents([briefing], in: interval, selectedIDs: ["phone"])
        XCTAssertEqual(store.items.first?.countsAgainstWhitespace, false)

        briefing.allDay = false
        briefing.start = start.setting(hour: 14)
        briefing.end = start.setting(hour: 16)
        try store.mergeDeviceCalendarEvents([briefing], in: interval, selectedIDs: ["phone"])
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.countsAgainstWhitespace, true)
    }

    func testEventsFromEarlierVersionsStayMemosUntilTheirCalendarIsKnown() throws {
        let start = TestFixtures.date(day: 10, hour: 0)
        let store = try makeStore()
        for (title, calendarID) in [("徳島", "own"), ("元日", "holidays"), ("消えた暦", "gone")] {
            var item = TestFixtures.event(title: title, day: 10, hour: 0, duration: 24)
            item.isAllDay = true
            item.deviceEvent = DeviceEventReference(eventID: title, calendarID: calendarID, occurrenceStart: start, isRecurring: false)
            store.context.insert(CalendarItemEntity(snapshot: item))
        }
        try store.context.save()
        try store.refresh()
        XCTAssertFalse(store.items.contains { $0.countsAgainstWhitespace })

        store.classifyStoredDeviceEvents { ["own": false, "holidays": true][$0] }
        XCTAssertEqual(store.items.filter(\.countsAgainstWhitespace).map(\.title), ["徳島"])
    }

    func testInformationalCalendarsAreRecognizedWithoutCatchingOwnOnes() {
        XCTAssertTrue(DeviceCalendarService.isInformational(isFeed: true, canWrite: false, title: "Feed"))
        XCTAssertTrue(DeviceCalendarService.isInformational(isFeed: false, canWrite: false, title: "日本の祝日"))
        XCTAssertFalse(DeviceCalendarService.isInformational(isFeed: false, canWrite: true, title: "祝日の予定"))
        XCTAssertFalse(DeviceCalendarService.isInformational(isFeed: false, canWrite: false, title: "職場"))
    }

    func testBulkWeekdayEditPreservesWeekendAndPersistsTheFiveDays() throws {
        let store = try makeStore()
        var rules = AvailabilityRuleDraft.standardWeekdays
        rules[5] = AvailabilityRuleDraft(weekday: 7, isEnabled: true, startMinute: 600, endMinute: 720)
        let template = AvailabilityRuleDraft(weekday: 2, isEnabled: true, startMinute: 480, endMinute: 1020)
        let edited = AvailabilityRuleDraft.applyingWeekdays(template, to: rules)
        XCTAssertEqual(edited[5], rules[5])
        XCTAssertEqual(edited[6], rules[6])
        store.updateBaseRules(edited.compactMap(\.domainRule))
        let saved = store.fetchBaseRules().filter { (2...6).contains($0.weekday) }
        XCTAssertEqual(saved.count, 5)
        XCTAssertTrue(saved.allSatisfy { $0.startMinute == 480 && $0.endMinute == 1020 })
    }

    private func deviceEvent(_ title: String, start: Date) -> DeviceCalendarEvent {
        DeviceCalendarEvent(reference: DeviceEventReference(eventID: title, calendarID: "phone", occurrenceStart: start, isRecurring: false),
                            title: title, start: start, end: start.addingTimeInterval(3600), allDay: false)
    }

    private func makeStore() throws -> MiraStore {
        let schema = Schema([AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
                             BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
                             LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self, RebalanceProposalEntity.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        return MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
                         conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())
    }
}
