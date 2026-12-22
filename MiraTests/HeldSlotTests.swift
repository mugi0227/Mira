import SwiftData
import XCTest
@testable import Mira

@MainActor
final class HeldSlotTests: XCTestCase {
    func testContestsNeedTwoPlansAndRealOverlap() {
        let a = UUID(), b = UUID(), c = UUID()
        let contests = ContestedHoldEngine().contests(in: [
            slot(a, "カフェ", day: 10, from: 18, to: 20),
            slot(b, "美術館", day: 10, from: 19, to: 21),
            // Touching ends and another date of the same plan do not compete.
            slot(c, "映画", day: 10, from: 21, to: 23),
            slot(a, "カフェ", day: 11, from: 18, to: 20),
            slot(a, "カフェ", day: 11, from: 19, to: 21)
        ])
        XCTAssertEqual(contests.count, 1)
        XCTAssertEqual(contests.first?.owners.map(\.ownerTitle), ["カフェ", "美術館"])
    }

    func testUndecidedTimeCompetesWithinItsBandOnly() {
        var evening = candidate(day: 10, from: 19, to: 21)
        evening.exactTimeKnown = false
        evening.schedulingTimeBand = .evening
        XCTAssertTrue(evening.contends(with: candidate(day: 10, from: 17, to: 18, band: .evening)))
        XCTAssertFalse(evening.contends(with: candidate(day: 10, from: 9, to: 11, band: .morning)))
        // A short errand elsewhere in the evening is only a warning, not a takeover.
        XCTAssertFalse(evening.isTaken(by: TestFixtures.event(day: 10, hour: 17, duration: 1)))
        XCTAssertTrue(evening.isTaken(by: TestFixtures.event(day: 10, hour: 20, duration: 1)))
    }

    func testHeldDatesAreNeverSharedAsFreeAndHideTheirTitle() throws {
        let store = try makeStore()
        let day = store.now.addingDays(3)
        insert(PendingInvitationEntity(title: "秘密の食事", candidates: [store.candidate(on: day, timeOfDay: .evening)]), in: store)
        let night = FriendAvailability(date: day, items: store.itemsIncludingHolds).bands[2]
        XCTAssertTrue(night.isBusy)
        XCTAssertFalse(FriendAvailability(date: day, items: store.items).bands[2].isBusy)
        let titles = FriendDayContent(date: day, items: store.itemsIncludingHolds, level: .titles).lines.joined()
        XCTAssertFalse(titles.contains("秘密の食事"))
        XCTAssertTrue(titles.contains("調整中"))
    }

    func testInvitationsCountAsHeldButNeverAgainstThemselves() throws {
        let store = try makeStore()
        let invitation = PendingInvitationEntity(title: "夕ごはん", candidates: [candidate(day: 10, from: 18, to: 20)])
        insert(invitation, in: store)
        let event = TestFixtures.event(day: 10, hour: 18)
        XCTAssertTrue(store.eventEntryConflicts(for: event).contains { $0.contains("夕ごはん") })
        XCTAssertTrue(store.eventEntryConflicts(for: event, excludingAdjustmentID: invitation.id).isEmpty)
    }

    func testDecidingOnePlanReleasesTheOtherAndUndoRestoresBoth() async throws {
        let store = try makeStore()
        let cafe = adjustment("カフェ", days: [10, 12])
        let museum = adjustment("美術館", days: [10, 14])
        museum.status = .waiting
        insert(cafe, in: store)
        insert(museum, in: store)
        XCTAssertEqual(store.contestedHolds.count, 1)
        let originalMessage = museum.generatedMessage

        let picked = try XCTUnwrap(cafe.candidates.first)
        let prepared = await store.prepareCandidateConfirmation(sessionID: cafe.id, candidateID: picked.id)
        let review = try XCTUnwrap(prepared)
        XCTAssertTrue(review.conflicts.contains { $0.contains("美術館") })
        let saved = await store.confirmCandidate(sessionID: cafe.id, candidateID: picked.id, approval: review)
        XCTAssertTrue(saved)

        XCTAssertEqual(museum.status, .waiting)
        XCTAssertEqual(museum.candidates.map(\.status), [.released, .held])
        XCTAssertEqual(museum.displacedCandidates.map(\.displacedBy), ["カフェ"])
        XCTAssertEqual(museum.generatedMessage, originalMessage, "A text that was already sent is not rewritten behind the person's back")
        XCTAssertTrue(store.contestedHolds.isEmpty)
        XCTAssertTrue(store.toast?.contains("美術館") == true)

        await store.undoLastCalendarMutation()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(museum.candidates.map(\.status), [.held, .held])
        XCTAssertTrue(museum.displacedCandidates.isEmpty)
        XCTAssertEqual(store.contestedHolds.count, 1)
    }

    func testReplacementAvoidsOtherHoldsAndPreparesFollowUpText() async throws {
        let store = try makeStore()
        let base = Calendar.mira.startOfDay(for: store.now)
        let lost = store.candidate(on: base.addingDays(5), band: .evening, duration: .short)
        let kept = store.candidate(on: base.addingDays(7), band: .evening, duration: .short)
        let session = AdjustmentEntity(title: "美術館", status: .waiting, candidates: [lost, kept], generatedMessage: "送信済み")
        let other = AdjustmentEntity(title: "映画", status: .draft,
            candidates: [store.candidate(on: base.addingDays(6), band: .evening, duration: .short)], generatedMessage: "")
        insert(session, in: store)
        insert(other, in: store)

        var event = TestFixtures.event(title: "同僚との食事", day: 10)
        event.startDate = lost.startDate
        event.endDate = lost.endDate
        XCTAssertTrue(store.commitAdvisedEvent(event, impact: .none, resolution: .exception))

        let options = store.replacementOptions(for: session)
        XCTAssertFalse(options.isEmpty)
        let blocked = Set([5, 6, 7].map { base.addingDays($0) })
        XCTAssertTrue(options.allSatisfy { !blocked.contains(Calendar.mira.startOfDay(for: $0.day)) && $0.timeBand == .evening })

        let saved = await store.replaceDisplacedCandidates(in: session, with: Array(options.prefix(1)))
        XCTAssertTrue(saved)
        XCTAssertEqual(session.status, .draft, "The follow-up still has to be sent by the person")
        XCTAssertEqual(session.heldCandidates.count, 2)
        XCTAssertTrue(session.displacedCandidates.isEmpty)
        XCTAssertTrue(session.generatedMessage.contains("代わりに"))
        XCTAssertFalse(session.generatedMessage.contains("同僚との食事"), "Never tell a friend what took the date")
    }

    func testMemoDoesNotTakeAHeldDate() throws {
        let store = try makeStore()
        let session = adjustment("カフェ", days: [10])
        insert(session, in: store)
        let memo = TestFixtures.event(title: "メモ", day: 10, occupiesTime: false)
        XCTAssertTrue(store.commitAdvisedEvent(memo, impact: .none, resolution: .exception))
        XCTAssertEqual(session.candidates.map(\.status), [.held])
    }

    func testSuggestedDeadlineStaysBeforeTheFirstDate() {
        let now = TestFixtures.date(day: 1, hour: 10)
        let calendar = Calendar.mira
        let far = HoldDeadline.suggested(for: [candidate(day: 20, from: 18, to: 20)], now: now)
        XCTAssertEqual(far.map { calendar.component(.day, from: $0) }, 4)
        let near = HoldDeadline.suggested(for: [candidate(day: 3, from: 18, to: 20)], now: now)
        XCTAssertEqual(near.map { calendar.component(.day, from: $0) }, 2)
        XCTAssertNil(HoldDeadline.suggested(for: [candidate(day: 1, from: 18, to: 20)], now: now))
        XCTAssertNil(HoldDeadline.suggested(for: [], now: now))
    }

    private func candidate(day: Int, from: Int, to: Int, band: SchedulingTimeBand? = nil) -> CandidateSlotSnapshot {
        CandidateSlotSnapshot(startDate: TestFixtures.date(day: day, hour: from), endDate: TestFixtures.date(day: day, hour: to),
                              timeOfDay: .evening, schedulingTimeBand: band)
    }

    private func slot(_ owner: UUID, _ title: String, day: Int, from: Int, to: Int) -> HeldSlot {
        HeldSlot(ownerID: owner, ownerTitle: title, isInvitation: false, caseID: nil, candidate: candidate(day: day, from: from, to: to))
    }

    private func adjustment(_ title: String, days: [Int]) -> AdjustmentEntity {
        AdjustmentEntity(title: title, status: .draft,
                         candidates: days.map { candidate(day: $0, from: 18, to: 20) }, generatedMessage: "\(title)の候補")
    }

    private func insert(_ model: any PersistentModel, in store: MiraStore) {
        store.context.insert(model)
        try? store.context.save()
        try? store.refresh()
    }

    private func makeStore() throws -> MiraStore {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        return MiraStore(container: container, classifier: RuleBasedSemanticClassifier())
    }
}
