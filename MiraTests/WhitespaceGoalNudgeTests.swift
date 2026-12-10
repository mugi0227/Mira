import XCTest
@testable import Mira

final class WhitespaceGoalNudgeTests: XCTestCase {
    func testDefaultThresholdNudgesAtTwoChancesButNotThree() {
        XCTAssertNil(evaluate(hour: 20, goals: [goal()]))
        let nudge = evaluate(hour: 21, goals: [goal()])
        XCTAssertEqual(nudge?.remainingNeeded, 1)
        XCTAssertEqual(nudge?.availableChances, 2)
        XCTAssertEqual(nudge?.isCombinedTightness, false)
    }

    func testGoalsCompeteForTheSameSlotsEvenWhenIndividuallyComfortable() {
        let goals = [goal(.rest), goal(.reading)]
        XCTAssertNil(evaluate(hour: 19, goals: [goals[0]]))
        XCTAssertNil(evaluate(hour: 19, goals: [goals[1]]))
        XCTAssertEqual(evaluate(hour: 19, goals: goals)?.isCombinedTightness, true)
        XCTAssertNil(evaluate(hour: 17, goals: goals))
    }

    func testMixedDurationsRequireTheirOwnContiguousBlocks() {
        let long = goal(.rest, duration: 120)
        let short = goal(.reading, duration: 60)
        XCTAssertNil(evaluate(hour: 17, goals: [long]))
        XCTAssertNil(evaluate(hour: 17, goals: [short]))
        XCTAssertEqual(evaluate(hour: 17, goals: [long, short])?.isCombinedTightness, true)

        let split = TestFixtures.event(day: 30, hour: 21, duration: 1)
        XCTAssertEqual(evaluate(hour: 20, items: [split], goals: [long])?.availableChances, 0)
    }

    func testCombinedCapacityRequiresOneExtraSlotAtTightThreshold() {
        let goals = [goal(.rest), goal(.reading)]
        XCTAssertNil(evaluate(hour: 20, goals: goals, threshold: .tight))
        XCTAssertEqual(evaluate(hour: 21, goals: goals, threshold: .tight)?.isCombinedTightness, true)
    }

    func testCombinedCapacityScalesTotalBeforeRounding() {
        let goals = [goal(.rest), goal(.reading)]
        XCTAssertNil(evaluate(hour: 19, goals: goals, threshold: .early))
        XCTAssertEqual(evaluate(hour: 20, goals: goals, threshold: .early)?.isCombinedTightness, true)
    }

    func testPastMonthAndNoRemainingGoalsAreQuiet() {
        XCTAssertNil(evaluate(hour: 22, month: TestFixtures.date(2026, 8, 1), goals: [goal()]))
        XCTAssertNil(evaluate(hour: 22, goals: []))
        var disabled = goal(.reading)
        disabled.isEnabled = false
        let placed = TestFixtures.event(day: 30, hour: 20, duration: 1, kind: .margin, marginKind: .rest)
        XCTAssertNil(evaluate(hour: 22, items: [placed], goals: [disabled, goal()]))
    }

    func testThresholdCanBeDisabledOrChanged() {
        XCTAssertNil(evaluate(hour: 22, goals: [goal()], threshold: .off))
        XCTAssertNil(evaluate(hour: 21, goals: [goal()], threshold: .tight))
        XCTAssertNotNil(evaluate(hour: 22, goals: [goal()], threshold: .tight))
        XCTAssertNotNil(evaluate(hour: 20, goals: [goal()], threshold: .relaxed))
    }

    func testRemainingWorkHoursBuffersAndPlacedMarginsBlockChances() {
        let work = BaseAvailabilityRule(weekday: 4, startMinute: 19 * 60, endMinute: 20 * 60)
        let placed = TestFixtures.event(day: 30, hour: 20, duration: 1, kind: .margin, marginKind: .rest)
        var appointment = TestFixtures.event(day: 30, hour: 22, duration: 1)
        appointment.bufferBeforeMinutes = 20
        let nudge = evaluate(hour: 19, items: [placed, appointment], goals: [goal(.rest, target: 2)], rules: [work])
        XCTAssertEqual(nudge?.remainingNeeded, 1)
        XCTAssertEqual(nudge?.availableChances, 0)
    }

    func testImportantPeopleMentionOnlyTargetsWithoutEnoughNamedPlans() {
        var appointment = TestFixtures.event(day: 29, hour: 12, duration: 1)
        appointment.title = "はるとランチ"
        appointment.isImportantTime = true
        let nudge = evaluate(hour: 22, items: [appointment], goals: [goal(.importantPeople, target: 2)],
                             importantPeople: [("はる", 1), ("ゆき", 1)])
        XCTAssertEqual(nudge?.highlightedGoalKind, .importantPeople)
        XCTAssertEqual(nudge?.message, "「ゆき」さんとの予定、そろそろ入れておきますか？")
        XCTAssertEqual(nudge?.remainingNeeded, 1)
    }

    func testGoalDetailsFindContiguousFutureSlotsWithoutUsingPlacedMargins() throws {
        let placed = TestFixtures.event(day: 30, hour: 19, duration: 1, kind: .margin, marginKind: .rest)
        let blocked = TestFixtures.event(day: 30, hour: 21, duration: 1)
        let now = TestFixtures.date(day: 30, hour: 18)
        let long = goal(.reading, duration: 120)
        let short = goal(.rest, target: 2)
        let rows = WhitespaceGoalNudgeEvaluator().goalStatuses(
            month: now, now: now, items: [placed, blocked], goals: [long, short], baseRules: []
        )
        XCTAssertEqual(rows.map(\.chances), [0, 3])
        XCTAssertEqual(rows.map(\.remaining), [1, 1])
        XCTAssertTrue(rows[0].suggestions.isEmpty)
        let suggestion = try XCTUnwrap(rows[1].suggestions.first)
        XCTAssertEqual(rows[1].suggestions.count, 1)
        XCTAssertEqual(suggestion.start, now)
        XCTAssertEqual(suggestion.end, placed.startDate)
    }

    func testGoalDetailsKeepPastProgressButOfferNoPastSuggestions() throws {
        let month = TestFixtures.date(day: 1)
        let now = TestFixtures.date(2026, 10, 1)
        let evaluator = WhitespaceGoalNudgeEvaluator()
        let placed = TestFixtures.event(day: 30, hour: 19, duration: 1, kind: .margin, marginKind: .rest)
        XCTAssertTrue(evaluator.goalStatuses(month: month, now: now, items: [], goals: [], baseRules: []).isEmpty)
        let row = try XCTUnwrap(evaluator.goalStatuses(
            month: month, now: now, items: [placed], goals: [goal(.rest, target: 2)], baseRules: []
        ).first)
        XCTAssertEqual(row.achieved, 1)
        XCTAssertEqual(row.chances, 0)
        XCTAssertTrue(row.suggestions.isEmpty)
    }

    func testGoalSuggestionsUseOvernightWakingHoursWithinTheMonth() throws {
        let now = TestFixtures.date(day: 30, hour: 0)
        let schedule = SleepSchedule(wakeMinute: 23 * 60, bedtimeMinute: 2 * 60)
        let evaluator = WhitespaceGoalNudgeEvaluator(sleepSchedule: schedule)
        let row = try XCTUnwrap(evaluator.goalStatuses(
            month: now, now: now, items: [], goals: [goal()], baseRules: []
        ).first)
        XCTAssertEqual(row.chances, 3)
        XCTAssertEqual(row.suggestions.first?.start, now)
    }

    private func evaluate(
        hour: Int,
        month: Date = TestFixtures.date(day: 1),
        items: [CalendarItemSnapshot] = [],
        goals: [MarginGoalSnapshot],
        importantPeople: [(name: String, monthlyTarget: Int)] = [],
        rules: [BaseAvailabilityRule] = [],
        threshold: MarginNudgeThreshold = .standard
    ) -> WhitespaceGoalNudge? {
        WhitespaceGoalNudgeEvaluator(workDays: WorkDayResolver(excludeHolidays: false)).evaluate(
            month: month, now: TestFixtures.date(day: 30, hour: hour), items: items, goals: goals,
            importantPeople: importantPeople, baseRules: rules, threshold: threshold
        )
    }

    private func goal(_ kind: MarginKind = .rest, target: Int = 1, duration: Int = 60) -> MarginGoalSnapshot {
        MarginGoalSnapshot(id: UUID(), year: 2026, month: 9, kind: kind, targetCount: target,
                           durationHours: 1, priority: kind.defaultPriority, isEnabled: true, durationMinutes: duration)
    }
}
