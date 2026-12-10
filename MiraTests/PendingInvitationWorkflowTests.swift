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
