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
        XCTAssertNotNil(config?["responseSchema"])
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
