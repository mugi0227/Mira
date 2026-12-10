import SwiftData
import XCTest
@testable import Mira

@MainActor
final class PendingInvitationWorkflowTests: XCTestCase {
    func testInvitationWithoutCandidateMovesFromConsideringToAdjustment() throws {
        let store = try makeStore()

        store.createPendingInvitation(
            title: "飲み会の誘い",
            contact: "友達",
            candidateDate: nil,
            timeOfDay: .evening,
            deadline: nil
        )

        let invitation = try XCTUnwrap(store.pendingInvitations.first)
        XCTAssertEqual(invitation.status, .considering)
        XCTAssertTrue(invitation.candidates.isEmpty)

        store.convertPendingToAdjustment(invitation)

        XCTAssertEqual(invitation.status, .adjustment)
        XCTAssertEqual(store.adjustments.count, 1)
        XCTAssertTrue(store.adjustments[0].candidates.isEmpty)
    }

    func testPastedInvitationBecomesPendingInvitationWithInviterDates() async throws {
        let store = try makeStore(interpreter: ProductionConversationInterpreter())
        let text = "12/20(日) 19時から渋谷で忘年会やるよ。来れる？"
        store.quickInputText = text

        let saved = await store.handleConversationInput(text, forcing: .checkInvitation)

        XCTAssertTrue(saved)
        let invitation = try XCTUnwrap(store.pendingInvitations.first)
        XCTAssertEqual(store.pendingInvitations.count, 1)
        XCTAssertEqual(invitation.status, .considering)
        XCTAssertEqual(invitation.memo, text)
        XCTAssertFalse(invitation.title.isEmpty)
        XCTAssertEqual(invitation.title, "渋谷で忘年会")
        let candidate = try XCTUnwrap(invitation.candidates.first)
        let day = Calendar.mira.dateComponents([.month, .day], from: candidate.startDate)
        XCTAssertEqual(day.month, 12)
        XCTAssertEqual(day.day, 20)
        XCTAssertGreaterThan(candidate.endDate, candidate.startDate)
        XCTAssertEqual(store.capturedInvitationID, invitation.id)
        XCTAssertNil(store.activeSchedulingDraft)
        XCTAssertNil(store.activeClarification)
        let caseEntity = try XCTUnwrap(store.conversationCases.first { $0.id == invitation.conversationCaseID })
        XCTAssertEqual(caseEntity.kind, .invitation)
        XCTAssertEqual(caseEntity.state.relatedInvitationID, invitation.id)
    }

    func testPastedInvitationWithoutDateIsKeptAsConsideringMemo() async throws {
        let store = try makeStore(interpreter: ProductionConversationInterpreter())
        let text = "今度みんなで飲みに行かない？"
        store.quickInputText = text

        let saved = await store.handleConversationInput(text, forcing: .checkInvitation)

        XCTAssertTrue(saved)
        let invitation = try XCTUnwrap(store.pendingInvitations.first)
        XCTAssertEqual(invitation.status, .considering)
        XCTAssertTrue(invitation.candidates.isEmpty)
        XCTAssertEqual(invitation.memo, text)
        XCTAssertNil(store.activeClarification)
        XCTAssertNil(store.activeSchedulingDraft)
    }

    func testPastedInvitationKeepsTimeOnlyTextUndatedAndDeadlineOutOfCandidates() async throws {
        let store = try makeStore(interpreter: ProductionConversationInterpreter())
        let timeOnly = "19時から焼肉行かない？"
        store.quickInputText = timeOnly
        _ = await store.handleConversationInput(timeOnly, forcing: .checkInvitation)
        let undated = try XCTUnwrap(store.pendingInvitations.first { $0.memo == timeOnly })
        XCTAssertTrue(undated.candidates.isEmpty)

        let withDeadline = "9/20(日) 19時から忘年会やるよ。9/10までに返事ちょうだい！来れる？"
        store.quickInputText = withDeadline
        _ = await store.handleConversationInput(withDeadline, forcing: .checkInvitation)
        let dated = try XCTUnwrap(store.pendingInvitations.first { $0.memo == withDeadline })
        XCTAssertEqual(dated.candidates.count, 1)
        let day = Calendar.mira.dateComponents([.month, .day, .hour], from: try XCTUnwrap(dated.candidates.first).startDate)
        XCTAssertEqual(day.month, 9)
        XCTAssertEqual(day.day, 20)
        XCTAssertEqual(day.hour, 19)
        let deadline = Calendar.mira.dateComponents([.month, .day], from: try XCTUnwrap(dated.replyDeadline))
        XCTAssertEqual(deadline.month, 9)
        XCTAssertEqual(deadline.day, 10)
    }

    func testPastedInvitationDeadlineNeedsReplyContextAndNeverOutlivesTheEvent() async throws {
        let store = try makeStore(interpreter: ProductionConversationInterpreter())
        func capture(_ text: String) async throws -> PendingInvitationEntity {
            store.quickInputText = text
            _ = await store.handleConversationInput(text, forcing: .checkInvitation)
            return try XCTUnwrap(store.pendingInvitations.first { $0.memo == text })
        }
        func monthDay(_ date: Date?) throws -> [Int?] {
            let parts = Calendar.mira.dateComponents([.month, .day], from: try XCTUnwrap(date))
            return [parts.month, parts.day]
        }

        let trip = try await capture("9/20から9/22まで旅行しない？")
        XCTAssertNil(trip.replyDeadline)
        XCTAssertTrue(try trip.candidates.map { try monthDay($0.startDate) }.contains([9, 22]))

        let sameDay = try await capture("9/20 19時から忘年会。返事は9/20までに教えて！")
        XCTAssertEqual(try sameDay.candidates.map { try monthDay($0.startDate) }, [[9, 20]])
        XCTAssertEqual(try monthDay(sameDay.replyDeadline), [9, 20])

        let passed = try await capture("9/20 19時から忘年会。8/30までに返事ちょうだい")
        XCTAssertEqual(try passed.candidates.map { try monthDay($0.startDate) }, [[9, 20]])
        XCTAssertNil(passed.replyDeadline)

        let attendance = try await capture("9/20に忘年会。出欠は9/15までにお願いします")
        XCTAssertEqual(try attendance.candidates.map { try monthDay($0.startDate) }, [[9, 20]])
        XCTAssertEqual(try monthDay(attendance.replyDeadline), [9, 15])

        let undated = try await capture("新年会やるけど来れる？ 1/5までに返事ちょうだい")
        XCTAssertTrue(undated.candidates.isEmpty)
        let deadline = try XCTUnwrap(undated.replyDeadline)
        XCTAssertEqual(Calendar.mira.dateComponents([.month, .day], from: deadline).month, 1)
        XCTAssertGreaterThan(deadline, store.now)
    }

    private func makeStore(
        interpreter: any ConversationInterpreting = HybridConversationInterpreter()
    ) throws -> MiraStore {
        let schema = Schema([
            AppSettingsEntity.self,
            CalendarItemEntity.self,
            MarginGoalEntity.self,
            BaseRuleEntity.self,
            AdjustmentEntity.self,
            PendingInvitationEntity.self,
            LoadRuleEntity.self,
            ImportantPersonEntity.self,
            ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return MiraStore(container: container, conversationInterpreter: interpreter)
    }
}
