import Foundation

@MainActor
extension MiraStore {
    /// Every date currently offered or being considered, from both open
    /// adjustments and unanswered invitations.
    var heldSlots: [HeldSlot] {
        let sessions = adjustments
            .filter { $0.status == .draft || $0.status == .waiting }
            .flatMap { session in
                session.candidates.filter { $0.status == .held }.map {
                    HeldSlot(ownerID: session.id, ownerTitle: session.title, isInvitation: false,
                             caseID: session.conversationCaseID, candidate: $0)
                }
            }
        let invitations = pendingInvitations
            .filter { $0.status == .considering }
            .flatMap { invitation in
                invitation.candidates.filter { $0.status == .held }.map {
                    HeldSlot(ownerID: invitation.id, ownerTitle: invitation.title, isInvitation: true,
                             caseID: invitation.conversationCaseID, candidate: $0)
                }
            }
        return sessions + invitations
    }

    func heldSlots(excludingOwner ownerID: UUID?, caseID: UUID? = nil) -> [HeldSlot] {
        heldSlots.filter { $0.ownerID != ownerID && (caseID == nil || $0.caseID != caseID) }
    }

    func heldCandidates(excluding ownerID: UUID? = nil, caseID: UUID? = nil) -> [CandidateSlotSnapshot] {
        heldSlots(excludingOwner: ownerID, caseID: caseID).map(\.candidate)
    }

    /// Calendar items plus held dates, for anything that answers "am I free?".
    var itemsIncludingHolds: [CalendarItemSnapshot] {
        items + heldSlots.map(\.blockingItem)
    }

    var contestedHolds: [ContestedHold] {
        ContestedHoldEngine().contests(in: heldSlots)
    }

    // MARK: - Tidying up after a date is decided

    /// Drops dates that a newly decided event uses from every other open plan.
    /// Runs inside the same save and undo as the event itself. Returns the plans touched.
    func releaseHolds(takenBy event: CalendarItemSnapshot) -> [String] {
        guard event.countsAgainstWhitespace else { return [] }
        var titles: [String] = []

        func released(_ candidates: [CandidateSlotSnapshot], caseID: UUID?) -> [CandidateSlotSnapshot]? {
            if let caseID, caseID == event.conversationCaseID { return nil }
            var changed = false
            let result = candidates.map { slot -> CandidateSlotSnapshot in
                guard slot.status == .held, slot.isTaken(by: event) else { return slot }
                changed = true
                var copy = slot
                copy.status = .released
                copy.displacedBy = event.title
                return copy
            }
            return changed ? result : nil
        }

        for session in adjustments where session.status == .draft || session.status == .waiting {
            guard let updated = released(session.candidates, caseID: session.conversationCaseID) else { continue }
            session.rememberSentOffer()
            session.candidates = updated
            // The text has not been sent yet, so it can be rewritten.
            if session.status == .draft { session.refreshMessage(now: now) }
            syncCase(session.conversationCaseID, candidates: updated, note: "「\(event.title)」が入ったので、重なる候補を外しました")
            titles.append(session.title)
        }
        for invitation in pendingInvitations where invitation.status == .considering {
            guard let updated = released(invitation.candidates, caseID: invitation.conversationCaseID) else { continue }
            invitation.candidates = updated
            syncCase(invitation.conversationCaseID, candidates: updated, note: "「\(event.title)」が入ったので、重なる候補を外しました")
            titles.append(invitation.title)
        }
        return titles
    }

    // MARK: - Replacement dates

    /// Open dates in the same part of the day, one per date that was taken.
    func replacementOptions(for session: AdjustmentEntity) -> [CandidateRecommendation] {
        let displaced = session.displacedCandidates
        guard let last = displaced.map(\.startDate).max() else { return [] }
        let start = Calendar.mira.startOfDay(for: now)
        let end = max(start.addingDays(28), last.addingDays(14))
        let keptDays = Set(session.heldCandidates.map { Calendar.mira.startOfDay(for: $0.startDate) })
        var bands: [SchedulingTimeBand] = []
        for band in displaced.map(\.displayTimeBand) where !bands.contains(band) { bands.append(band) }
        let ranked = schedulingRecommendationEngine.recommendations(
            title: session.title,
            dateRange: DateInterval(start: start, end: end),
            duration: displaced[0].displayDuration,
            timeBands: bands,
            items: items,
            heldCandidates: heldCandidates(excluding: session.id),
            baseRules: fetchBaseRules(),
            notBefore: now
        )
        .filter { $0.conflicts.isEmpty && !keptDays.contains(Calendar.mira.startOfDay(for: $0.day)) }
        .sorted { $0.score == $1.score ? $0.day < $1.day : $0.score > $1.score }

        var usedDays: Set<Date> = []
        return Array(ranked
            .filter { usedDays.insert(Calendar.mira.startOfDay(for: $0.day)).inserted }
            .prefix(max(2, min(3, displaced.count))))
            .sorted { $0.day < $1.day }
    }

    /// Holds the chosen dates and writes the text to send. Sending stays with the person.
    @discardableResult
    func replaceDisplacedCandidates(in session: AdjustmentEntity, with picks: [CandidateRecommendation]) async -> Bool {
        guard session.status == .draft || session.status == .waiting else { return false }
        guard !session.displacedCandidates.isEmpty else { return false }
        let added = picks.map { candidate(on: $0.day, band: $0.timeBand, duration: $0.durationBucket) }
        // The options may have been on screen while another plan took the date.
        let others = heldCandidates(excluding: session.id)
        guard added.allSatisfy({
            ConflictEngine().conflicts(candidate: $0, events: items, otherCandidates: others).isEmpty
        }) else {
            toast = "選んだ日に別の予定が入りました。もう一度選んでください"
            return false
        }
        session.rememberSentOffer()
        let updated = session.candidates.map { slot -> CandidateSlotSnapshot in
            var copy = slot
            copy.displacedBy = nil
            return copy
        } + added
        session.candidates = updated
        session.status = .draft
        session.refreshMessage(now: now)
        if session.responseDeadline.map({ $0 <= now }) ?? true {
            session.responseDeadline = HoldDeadline.suggested(for: updated, now: now)
        }
        syncCase(session.conversationCaseID, candidates: updated, note: "外れた日の代わりと、送る文章を用意しました")
        conversationCase(id: session.conversationCaseID)?.status = .active
        do {
            try context.save()
            try refresh()
        } catch {
            context.rollback()
            try? refresh()
            toast = "候補の差し替えを保存できませんでした"
            return false
        }
        await refreshAdjustmentReminder(session)
        toast = "文章を用意しました。送るのはあなたのタイミングで"
        return true
    }

    private func syncCase(_ id: UUID?, candidates: [CandidateSlotSnapshot], note: String) {
        guard let caseEntity = conversationCase(id: id) else { return }
        var state = caseEntity.state
        state.candidates = candidates
        caseEntity.state = state
        caseEntity.appendTurn(role: .assistant, text: note, at: now)
    }
}

extension AdjustmentEntity {
    var heldCandidates: [CandidateSlotSnapshot] { candidates.filter { $0.status == .held } }

    /// Dates another plan took that have not been followed up yet.
    var displacedCandidates: [CandidateSlotSnapshot] {
        candidates.filter { $0.status == .released && $0.displacedBy != nil }
    }

    /// Plans marked as sent before offers were recorded have no baseline yet.
    /// Call before changing the dates of a plan that may already be sent.
    func rememberSentOffer() {
        guard status == .waiting, sentOffers.isEmpty else { return }
        sentOffers = [heldCandidates + displacedCandidates]
    }

    @MainActor
    func refreshMessage(now: Date) {
        generatedMessage = HoldMessage.next(
            title: title, candidates: candidates, sent: sentOffers.last ?? [], now: now)
    }
}
