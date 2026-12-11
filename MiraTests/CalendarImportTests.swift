import Foundation
import SwiftData
import XCTest
@testable import Mira

final class CalendarImportParsingTests: XCTestCase {
    func testGeminiResponseBecomesDatedCandidates() throws {
        let inner = """
        {"events":[
          {"title":"testで追加しています","date":"2026-10-10","startTime":"01:00","endTime":"02:00","allDay":false,"confidence":0.95},
          {"title":"鳥羽旅行","date":"2026-09-12","endDate":"2026-09-13","allDay":true},
          {"title":"有馬記念","date":"2026-12-27","startTime":"15:40","allDay":false,"confidence":0.4},
          {"title":"","date":"2026-10-11","allDay":true}
        ]}
        """
        let envelope: [String: Any] = ["candidates": [["content": ["parts": [["text": inner]]]]]]
        let data = try JSONSerialization.data(withJSONObject: envelope)

        let page = try GeminiCalendarExtractor.page(fromResponse: data)
        let candidates = ImportCandidateBuilder.candidates(from: page, sourceIndex: 0)
        XCTAssertEqual(candidates.count, 3, "blank titles are dropped")

        let timed = candidates[0]
        XCTAssertEqual(Calendar.mira.component(.hour, from: timed.start), 1)
        XCTAssertEqual(timed.end.timeIntervalSince(timed.start), 3600)
        XCTAssertFalse(timed.isAllDay)
        XCTAssertNil(timed.colorTag, "the review screen colors plans with the person's profile")

        let trip = candidates[1]
        XCTAssertTrue(trip.isAllDay)
        XCTAssertEqual(trip.end.timeIntervalSince(trip.start), 2 * 86_400, "both days are covered")

        let race = candidates[2]
        XCTAssertTrue(race.needsReview, "low confidence asks for a look")
        XCTAssertEqual(race.end.timeIntervalSince(race.start), 3600)
    }

    func testTimeParsingAcceptsJapaneseForms() {
        XCTAssertEqual(ImportCandidateBuilder.minutes(from: "9:05"), 545)
        XCTAssertEqual(ImportCandidateBuilder.minutes(from: "19時"), 1140)
        XCTAssertEqual(ImportCandidateBuilder.minutes(from: "19時30分"), 1170)
        XCTAssertNil(ImportCandidateBuilder.minutes(from: ""))
        XCTAssertNil(ImportCandidateBuilder.minutes(from: "25:00"))
    }

    func testTimedImportsPreserveLocalHoursAcrossDaylightSaving() throws {
        let calendar = Calendar.mira(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let page = ExtractedCalendarPage(events: [
            .init(title: "Morning", date: "2026-03-08", startTime: "10:00", endTime: "11:30", allDay: false),
            .init(title: "Overnight", date: "2026-03-07", startTime: "23:00", endTime: "04:00", allDay: false),
            .init(title: "Midnight", date: "2026-03-08", startTime: "23:00", endTime: "24:00", allDay: false)
        ])
        let candidates = ImportCandidateBuilder.candidates(from: page, sourceIndex: 0, calendar: calendar)
        let label = DateFormatter.mira("yyyy-MM-dd HH:mm", calendar: calendar)
        XCTAssertEqual(candidates.map { label.string(from: $0.start) }, [
            "2026-03-08 10:00", "2026-03-07 23:00", "2026-03-08 23:00"
        ])
        XCTAssertEqual(candidates.map { label.string(from: $0.end) }, [
            "2026-03-08 11:30", "2026-03-08 04:00", "2026-03-09 00:00"
        ])
    }

    func testNonexistentSpringForwardStartDoesNotRollEndOvernight() throws {
        let calendar = Calendar.mira(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let page = ExtractedCalendarPage(events: [
            .init(title: "Spring forward", date: "2026-03-08", startTime: "02:30", endTime: "03:00", allDay: false)
        ])
        let candidate = try XCTUnwrap(ImportCandidateBuilder.candidates(from: page, sourceIndex: 0, calendar: calendar).first)
        let label = DateFormatter.mira("yyyy-MM-dd HH:mm", calendar: calendar)
        XCTAssertEqual(label.string(from: candidate.start), "2026-03-08 03:30")
        XCTAssertEqual(label.string(from: candidate.end), "2026-03-08 03:00")
        XCTAssertTrue(candidate.needsReview)
    }

    func testDuplicatesAgainstCalendarAndAcrossScreenshotsStartUnselected() {
        let existing = TestFixtures.event(title: "歯医者", day: 10, hour: 18)
        let make = { (title: String, day: Int) in
            ImportCandidate(title: title, start: TestFixtures.date(day: day, hour: 18),
                end: TestFixtures.date(day: day, hour: 19), isAllDay: false, colorTag: nil,
                confidence: 0.9, sourceIndex: 0)
        }
        let marked = ImportCandidateBuilder.markDuplicates(
            [make("歯医者", 10), make("カフェ", 11), make("カフェ", 11), make("カフェ", 12)],
            existing: [existing]
        )
        XCTAssertEqual(marked.map(\.isSelected), [false, true, false, true])
        XCTAssertEqual(marked[0].duplicateOf, "歯医者")
    }

    func testRequestAsksForSchemaShapedJSON() {
        let body = GeminiCalendarExtractor.body(image: Data([0xFF, 0xD8]), today: TestFixtures.date(day: 1))
        let config = body["generationConfig"] as? [String: Any]
        XCTAssertEqual(config?["responseMimeType"] as? String, "application/json")
        let schema = config?["responseSchema"] as? [String: Any]
        let properties = schema?["properties"] as? [String: Any]
        let events = properties?["events"] as? [String: Any]
        let items = events?["items"] as? [String: Any]
        let itemProps = items?["properties"] as? [String: Any]
        let kindProp = itemProps?["kind"] as? [String: Any]
        let marginKindProp = itemProps?["marginKind"] as? [String: Any]
        XCTAssertEqual(kindProp?["enum"] as? [String], ["event", "memo", "margin", "birthday"])
        XCTAssertEqual(
            marginKindProp?["enum"] as? [String],
            ["rest", "reading", "personalProject", "importantPeople", "custom"]
        )
        XCTAssertNotNil(itemProps?["isImportantTime"])
    }

    func testGeminiClassificationParsesEventMemoMarginAndBirthday() throws {
        let inner = """
        {"events":[
          {"title":"恋人とディナー","date":"2026-10-10","startTime":"19:00","endTime":"21:00","allDay":false,"kind":"event","isImportantTime":true,"confidence":0.95},
          {"title":"チケット発売日","date":"2026-10-11","startTime":"10:00","allDay":false,"kind":"memo","isImportantTime":true,"confidence":0.92},
          {"title":"読書タイム","date":"2026-10-12","startTime":"14:00","endTime":"16:00","allDay":false,"kind":"margin","marginKind":"reading","confidence":0.9},
          {"title":"リフレッシュ","date":"2026-10-13","allDay":true,"kind":"margin","confidence":0.85},
          {"title":"母の誕生日","date":"2026-10-14","startTime":"09:00","allDay":false,"kind":"birthday","confidence":0.98},
          {"title":"ゴミ出し","date":"2026-10-15","allDay":true,"occupiesTime":false,"confidence":0.88}
        ]}
        """
        let envelope: [String: Any] = ["candidates": [["content": ["parts": [["text": inner]]]]]]
        let data = try JSONSerialization.data(withJSONObject: envelope)

        let page = try GeminiCalendarExtractor.page(fromResponse: data)
        let candidates = ImportCandidateBuilder.candidates(from: page, sourceIndex: 0)
        XCTAssertEqual(candidates.count, 6)

        XCTAssertEqual(candidates[0].kind, .event)
        XCTAssertTrue(candidates[0].isImportantTime)

        XCTAssertEqual(candidates[1].kind, .memo)
        XCTAssertFalse(candidates[1].isImportantTime, "memos are never marked as important time")
        XCTAssertFalse(candidates[1].isAllDay, "timed memos keep their display time")

        XCTAssertEqual(candidates[2].kind, .margin(.reading))
        XCTAssertFalse(candidates[2].isAllDay)

        XCTAssertEqual(candidates[3].kind, .margin(.custom), "missing marginKind falls back to custom")
        XCTAssertTrue(candidates[3].isAllDay)

        XCTAssertEqual(candidates[4].kind, .birthday)
        XCTAssertTrue(candidates[4].isAllDay, "birthdays are always normalized to all-day")

        XCTAssertEqual(candidates[5].kind, .memo, "occupiesTime=false without kind falls back to memo")
    }
    func testDefaultModelIsGemini4NeonAndMigratesLegacyDefault() throws {
        let suiteName = "jp.mugi.mira.test.gemini.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiSettingsStore(defaults: defaults)
        XCTAssertEqual(GeminiSettingsStore.defaultModel, "gemini-4-neon")
        XCTAssertEqual(store.model, "gemini-4-neon")

        store.setModel("gemini-3.8-flash")
        XCTAssertEqual(store.model, "gemini-4-neon", "legacy default upgrades automatically")

        store.setModel("gemini-4-pro")
        XCTAssertEqual(store.model, "gemini-4-pro", "explicit custom model is preserved")
    }
}

@MainActor
final class CalendarImportCommitTests: XCTestCase {
    func testAllDayImportExplicitlyOccupiesTime() throws {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())
        let candidate = ImportCandidate(title: "旅行", start: TestFixtures.date(day: 6, hour: 9),
            end: TestFixtures.date(day: 6, hour: 21), isAllDay: true, colorTag: nil, confidence: 0.9, sourceIndex: 0)
        XCTAssertEqual(store.importCandidates([candidate]), 1)
        let saved = try XCTUnwrap(store.items.first)
        XCTAssertEqual(saved.occupiesTime, true)
        XCTAssertTrue(saved.countsAgainstWhitespace)
    }

    func testImportCommitsMemoMarginAndBirthdayWithMiraStructure() throws {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())

        let goal = MarginGoalSnapshot(
            id: UUID(), year: 2026, month: 9, kind: .rest,
            targetCount: 2, durationHours: 12, priority: 100, isEnabled: true
        )
        container.mainContext.insert(MarginGoalEntity(snapshot: goal))
        try container.mainContext.save()
        try store.refresh()

        let candidates = [
            ImportCandidate(
                title: "恋人と夕食",
                start: TestFixtures.date(day: 10, hour: 19),
                end: TestFixtures.date(day: 10, hour: 21),
                isAllDay: false,
                kind: .event,
                isImportantTime: true,
                colorTag: .sky,
                confidence: 0.95,
                sourceIndex: 0
            ),
            ImportCandidate(
                title: "新刊発売日",
                start: TestFixtures.date(day: 11, hour: 0),
                end: TestFixtures.date(day: 12, hour: 0),
                isAllDay: true,
                kind: .memo,
                colorTag: .pink,
                confidence: 0.9,
                sourceIndex: 0
            ),
            ImportCandidate(
                title: "何もしない日",
                start: TestFixtures.date(day: 12, hour: 0),
                end: TestFixtures.date(day: 13, hour: 0),
                isAllDay: true,
                kind: .margin(.rest),
                colorTag: .yellowLight,
                confidence: 0.9,
                sourceIndex: 0
            ),
            ImportCandidate(
                title: "母の誕生日",
                start: TestFixtures.date(day: 13, hour: 9),
                end: TestFixtures.date(day: 13, hour: 10),
                isAllDay: false,
                kind: .birthday,
                colorTag: .white,
                confidence: 0.95,
                sourceIndex: 0
            )
        ]

        XCTAssertEqual(store.importCandidates(candidates), 4)
        let byTitle = Dictionary(uniqueKeysWithValues: store.items.map { ($0.title, $0) })

        let dinner = try XCTUnwrap(byTitle["恋人と夕食"])
        XCTAssertEqual(dinner.kind, .confirmed)
        XCTAssertEqual(dinner.occupiesTime, true)
        XCTAssertTrue(dinner.countsAgainstWhitespace)
        XCTAssertTrue(dinner.isImportantTime)
        XCTAssertEqual(dinner.colorTag, .sky)

        let release = try XCTUnwrap(byTitle["新刊発売日"])
        XCTAssertEqual(release.kind, .confirmed)
        XCTAssertEqual(release.occupiesTime, false)
        XCTAssertFalse(release.countsAgainstWhitespace)
        XCTAssertEqual(release.loadClass, .light)
        XCTAssertEqual(release.bufferBeforeMinutes, 0)
        XCTAssertEqual(release.bufferAfterMinutes, 0)
        XCTAssertEqual(release.colorTag, .pink)

        let rest = try XCTUnwrap(byTitle["何もしない日"])
        XCTAssertEqual(rest.kind, .margin)
        XCTAssertEqual(rest.marginKind, .rest)
        XCTAssertFalse(rest.countsAgainstWhitespace)
        XCTAssertNil(rest.colorTag, "margin items use marginKind appearance instead of colorTag")
        XCTAssertEqual(rest.sourceID, goal.id, "links to matching enabled monthly goal")

        let birthday = try XCTUnwrap(byTitle["母の誕生日"])
        XCTAssertEqual(birthday.kind, .birthday)
        XCTAssertTrue(birthday.isAllDay)
        XCTAssertEqual(birthday.occupiesTime, false)
        XCTAssertFalse(birthday.countsAgainstWhitespace)
        XCTAssertEqual(birthday.colorTag, .white)

        let scheduler = SchedulerEngine()
        let relocation = scheduler.relocationCandidates(
            for: rest,
            month: TestFixtures.date(day: 1, hour: 0),
            events: [birthday],
            otherMargins: [rest],
            baseRules: [],
            limit: 31
        )
        XCTAssertTrue(
            relocation.contains(where: { Calendar.mira.isDate($0, inSameDayAs: birthday.startDate) }),
            "imported birthday must not block margin relocation candidates"
        )
    }

    func testImportCustomMarginMatchesGoalByTitleAndDoesNotMisattribute() throws {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())

        let saunaGoal = MarginGoalSnapshot(
            id: UUID(), year: 2026, month: 9, kind: .custom,
            targetCount: 2, durationHours: 2, priority: 50, isEnabled: true, customTitle: "サウナ"
        )
        let cafeGoal = MarginGoalSnapshot(
            id: UUID(), year: 2026, month: 9, kind: .custom,
            targetCount: 2, durationHours: 2, priority: 50, isEnabled: true, customTitle: "カフェ"
        )
        let morningCafeGoal = MarginGoalSnapshot(
            id: UUID(), year: 2026, month: 9, kind: .custom,
            targetCount: 2, durationHours: 2, priority: 50, isEnabled: true, customTitle: "朝カフェ"
        )
        container.mainContext.insert(MarginGoalEntity(snapshot: saunaGoal))
        container.mainContext.insert(MarginGoalEntity(snapshot: cafeGoal))
        container.mainContext.insert(MarginGoalEntity(snapshot: morningCafeGoal))
        let importantGoal = MarginGoalSnapshot(
            id: UUID(), year: 2026, month: 9, kind: .importantPeople,
            targetCount: 3, durationHours: 2, priority: 55, isEnabled: true
        )
        container.mainContext.insert(MarginGoalEntity(snapshot: importantGoal))
        try container.mainContext.save()
        try store.refresh()

        let candidates = [
            ImportCandidate(
                title: "カフェでゆっくり", start: TestFixtures.date(day: 12, hour: 15),
                end: TestFixtures.date(day: 12, hour: 17), isAllDay: false,
                kind: .margin(.custom), colorTag: nil, confidence: 0.9, sourceIndex: 0
            ),
            ImportCandidate(
                title: "朝カフェ", start: TestFixtures.date(day: 12, hour: 9),
                end: TestFixtures.date(day: 12, hour: 10), isAllDay: false,
                kind: .margin(.custom), colorTag: nil, confidence: 0.9, sourceIndex: 0
            ),
            ImportCandidate(
                title: "散歩", start: TestFixtures.date(day: 13, hour: 15),
                end: TestFixtures.date(day: 13, hour: 16), isAllDay: false,
                kind: .margin(.custom), colorTag: nil, confidence: 0.9, sourceIndex: 0
            ),
            ImportCandidate(
                title: "家族と過ごす時間", start: TestFixtures.date(day: 14, hour: 18),
                end: TestFixtures.date(day: 14, hour: 20), isAllDay: false,
                kind: .margin(.importantPeople), colorTag: nil, confidence: 0.9, sourceIndex: 0
            ),
        ]

        XCTAssertEqual(store.importCandidates(candidates), 4)
        let byTitle = Dictionary(uniqueKeysWithValues: store.items.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["カフェでゆっくり"]?.sourceID, cafeGoal.id)
        XCTAssertEqual(byTitle["朝カフェ"]?.sourceID, morningCafeGoal.id, "exact custom goal title match takes precedence over substring match")
        XCTAssertNil(byTitle["散歩"]?.sourceID, "unmatched custom margin must not link to an unrelated custom goal")
        let family = try XCTUnwrap(byTitle["家族と過ごす時間"])
        XCTAssertEqual(family.kind, .margin)
        XCTAssertEqual(family.marginKind, .importantPeople)
        XCTAssertTrue(family.isImportantTime)
        let monthInterval = MonthKey(year: 2026, month: 9).interval
        XCTAssertEqual(importantGoal.achievedCount(in: monthInterval, items: store.items, calendar: .mira), 1)
    }

    func testImportAddsOnlySelectedPlansAndUndoesAsOne() async throws {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())
        var skipped = ImportCandidate(title: "スキップ", start: TestFixtures.date(day: 5, hour: 10),
            end: TestFixtures.date(day: 5, hour: 11), isAllDay: false, colorTag: nil, confidence: 0.9, sourceIndex: 0)
        skipped.isSelected = false
        let kept = ImportCandidate(title: "推しのライブ", start: TestFixtures.date(day: 6, hour: 18),
            end: TestFixtures.date(day: 6, hour: 21), isAllDay: false, colorTag: .skyLight, confidence: 0.9, sourceIndex: 0)

        XCTAssertEqual(store.importCandidates([skipped, kept]), 1)
        XCTAssertEqual(store.items.map(\.title), ["推しのライブ"])
        XCTAssertEqual(store.items.first?.colorTag, .skyLight)
        XCTAssertEqual(store.undoEntry?.title, "カレンダーの引っ越し")

        await store.undoLastCalendarMutation()
        XCTAssertTrue(store.items.isEmpty)
    }
}

@MainActor
final class AccountProfileTests: XCTestCase {
    func testAccountWithItsOwnColorCodeSwitchesTheProfile() throws {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())
        store.resetColorPreferences()
        defer { store.resetColorPreferences() }

        store.applyAccount(MiraAccount(userId: "a", premium: false, profile: "standard"))
        XCTAssertEqual(store.colorProfile, .standard)

        store.applyAccount(MiraAccount(userId: "mira", premium: true, profile: "mira"))
        XCTAssertEqual(store.colorProfile, .mira)
        XCTAssertEqual(store.label(for: .black), "宝くじ")
        XCTAssertTrue(store.canReadCalendarImages)
    }

    func testAccountDecodesTheServerShape() throws {
        let json = #"{"userId":"001.abc","premium":true,"profile":"mira"}"#
        let account = try JSONDecoder().decode(MiraAccount.self, from: Data(json.utf8))
        XCTAssertEqual(account.colorProfile, .mira)
    }
}
