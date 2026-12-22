import Foundation
import SwiftData

@MainActor
extension MiraStore {
    func searchContexts(
        query: String = "",
        kind: ConversationCaseKind? = nil,
        includePast: Bool = false,
        limit: Int = 30
    ) -> [ContextSearchResult] {
        caseSearchEngine.search(
            query: query,
            includePast: includePast,
            now: now,
            cases: conversationCases,
            items: items,
            adjustments: adjustments,
            invitations: pendingInvitations,
            kindFilter: kind,
            limit: limit
        )
    }

    func pinContext(_ result: ContextSearchResult?) {
        pinnedContext = result
        activeConversationCaseID = result?.relatedCaseID
    }

    func conversationTurns(caseID: UUID?) -> [ConversationTurnSnapshot] {
        conversationCase(id: caseID)?.turns ?? []
    }

    @discardableResult
    func handleConversationInput(_ rawText: String, forcing forcedIntent: ConversationIntent? = nil) async -> Bool {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let capturesInvitation = forcedIntent == .checkInvitation
        guard !text.isEmpty, !isInterpretingConversation else { return false }

        isInterpretingConversation = true
        defer { isInterpretingConversation = false }
        let inputAtStart = quickInputText
        let pinnedAtStart = pinnedContext?.id

        let automaticCandidates = caseSearchEngine.automaticCandidates(
            for: text,
            now: now,
            cases: conversationCases,
            items: items,
            adjustments: adjustments,
            invitations: pendingInvitations
        )
        let continuationContext = !capturesInvitation && shouldContinueActiveConversation(for: text)
            ? contextResult(forCaseID: activeConversationCaseID)
            : nil
        let effectivePinned = capturesInvitation ? nil : pinnedContext ?? continuationContext
        let recentTurns = conversationCase(id: effectivePinned?.relatedCaseID)?.turns ?? []

        var interpretation = await conversationInterpreter.interpret(
            text: text,
            now: now,
            pinnedContext: effectivePinned,
            searchCandidates: automaticCandidates,
            recentTurns: recentTurns
        )
        guard quickInputText == inputAtStart, pinnedContext?.id == pinnedAtStart else { return false }
        if let forcedIntent {
            interpretation.intent = forcedIntent
            interpretation.needsClarification = false
        }
        await refreshDeviceCalendar(around: interpretation.dateRangeStart ?? interpretation.candidateDates.first,
            through: interpretation.dateRangeEnd ?? interpretation.candidateDates.last)
        pendingInterpretation = interpretation

        let resolvedContext = capturesInvitation
            ? nil
            : effectivePinned ?? resolvedAutomaticContext(from: automaticCandidates)
        let caseEntity = ensureConversationCase(
            interpretation: interpretation,
            resolvedContext: resolvedContext
        )
        activeConversationCaseID = caseEntity.id
        caseEntity.appendTurn(role: .user, text: text, at: now)
        try? context.save()

        switch interpretation.intent {
        case .checkInvitation where capturesInvitation:
            capturePendingInvitation(from: interpretation, originalText: text, caseEntity: caseEntity)

        case .findDates, .checkInvitation:
            if interpretation.needsClarification || interpretation.durationBucket == nil || interpretation.timeBands.isEmpty {
                presentClarification(for: interpretation, originalText: text, caseEntity: caseEntity)
            } else {
                startSchedulingDraft(from: interpretation, originalText: text, caseEntity: caseEntity)
            }

        case .declineInvitation:
            let draft = await declineGenerator.generate(
                title: caseEntity.title,
                person: caseEntity.state.person,
                previous: nil,
                softer: false,
                audience: .friend,
                generationIndex: 0
            )
            var value = draft
            value.caseID = caseEntity.id
            activeDeclineDraft = value
            caseEntity.appendTurn(role: .assistant, text: value.text, at: now)
            try? context.save()
            try? refresh()

        case .updateExisting:
            if let preview = makeChangePreview(
                interpretation: interpretation,
                resolvedContext: resolvedContext,
                caseEntity: caseEntity
            ) {
                pendingChangePreview = preview
                caseEntity.appendTurn(role: .assistant, text: "変更前と変更後を確認してください", at: now)
            } else {
                activeClarification = ConversationClarification(
                    caseID: caseEntity.id,
                    question: "どの予定を変更する？",
                    options: automaticCandidates.prefix(3).map(\.title),
                    originalText: text
                )
                caseEntity.appendTurn(role: .assistant, text: "変更する予定を選んでください", at: now)
            }
            try? context.save()

        case .addEvent:
            if let preview = await makeEventCreationPreview(
                interpretation: interpretation,
                caseEntity: caseEntity
            ) {
                pendingEventCreationPreview = preview
                caseEntity.appendTurn(role: .assistant, text: "追加する予定を確認してください", at: now)
                try? context.save()
            } else if interpretation.durationBucket != nil, !interpretation.timeBands.isEmpty {
                startSchedulingDraft(from: interpretation, originalText: text, caseEntity: caseEntity)
            } else {
                presentClarification(for: interpretation, originalText: text, caseEntity: caseEntity)
            }

        case .askAboutExisting:
            let reply = summaryReply(for: resolvedContext, caseEntity: caseEntity)
            caseEntity.appendTurn(role: .assistant, text: reply, at: now)
            toast = reply
            try? context.save()
            try? refresh()

        case .unknown:
            presentClarification(for: interpretation, originalText: text, caseEntity: caseEntity)
        }
        do {
            try context.save()
            try refresh()
            return draftPersistenceIssue == nil
        } catch {
            context.rollback()
            persistenceIssue = "入力を保存できませんでした。内容はそのままにして、もう一度お試しください。"
            return false
        }
    }

    func answerClarification(_ option: String) async {
        guard let clarification = activeClarification else { return }
        activeClarification = nil
        let previousPinned = pinnedContext
        if let caseID = clarification.caseID {
            activeConversationCaseID = caseID
            if pinnedContext == nil {
                pinnedContext = contextResult(forCaseID: caseID)
            }
        }
        let saved = await handleConversationInput("\(clarification.originalText) \(option)")
        if saved { completeSavedDraft(id: clarification.id) }
        if previousPinned == nil {
            pinnedContext = nil
        }
    }

    func generateNextDeclineDraft(softer: Bool = false, audience: DeclineAudience? = nil) async {
        guard let current = activeDeclineDraft else { return }
        let resolvedAudience = audience ?? current.audience
        let next = await declineGenerator.generate(
            title: current.title,
            person: current.person,
            previous: current.text,
            softer: softer,
            audience: resolvedAudience,
            generationIndex: current.generationIndex + 1
        )
        var value = next
        value.caseID = current.caseID
        activeDeclineDraft = value
        if let entity = conversationCase(id: current.caseID) {
            entity.appendTurn(role: .assistant, text: value.text, at: now)
            try? context.save()
            try? refresh()
        }
    }

    func startManualScheduling() {
        let start = max(Calendar.mira.startOfDay(for: selectedMonth), Calendar.mira.startOfDay(for: now))
        let end = start.addingDays(28)
        let interpretation = ConversationInterpretation(
            intent: .findDates,
            title: "新しい日程調整",
            person: nil,
            candidateDates: [],
            dateRangeStart: start,
            dateRangeEnd: end,
            durationBucket: .short,
            timeBands: [.morning, .midday, .evening],
            exactStartDate: nil,
            exactEndDate: nil,
            inferredFields: [],
            explicitConstraints: [],
            needsClarification: false,
            clarificationQuestion: nil,
            clarificationOptions: [],
            matchedContextID: nil,
            confidence: 1,
            source: "手動入口"
        )
        let caseEntity = ConversationCaseEntity(
            title: interpretation.title,
            kind: .draft,
            state: ConversationCaseState(
                dateRangeStart: start,
                dateRangeEnd: end,
                durationBucket: .short,
                allowedTimeBands: interpretation.timeBands,
                lastIntent: .findDates
            )
        )
        context.insert(caseEntity)
        try? context.save()
        try? refresh()
        activeConversationCaseID = caseEntity.id
        startSchedulingDraft(from: interpretation, originalText: interpretation.title, caseEntity: caseEntity)
    }

    func startScheduling(for session: AdjustmentEntity) {
        let start = Calendar.mira.startOfDay(for: now)
        let end = start.addingDays(28)
        let caseEntity: ConversationCaseEntity

        if let existing = conversationCase(id: session.conversationCaseID) {
            caseEntity = existing
        } else {
            let created = ConversationCaseEntity(
                title: session.title,
                kind: .adjustment,
                status: .waiting,
                state: ConversationCaseState(
                    relatedAdjustmentID: session.id,
                    person: session.contactName,
                    dateRangeStart: start,
                    dateRangeEnd: end,
                    durationBucket: .short,
                    allowedTimeBands: [.morning, .midday, .evening],
                    lastIntent: .findDates
                )
            )
            context.insert(created)
            session.conversationCaseID = created.id
            try? context.save()
            try? refresh()
            caseEntity = conversationCase(id: created.id) ?? created
        }

        var state = caseEntity.state
        state.relatedAdjustmentID = session.id
        caseEntity.state = state
        activeConversationCaseID = caseEntity.id
        activeSchedulingIntent = .findDates

        let interpretation = ConversationInterpretation(
            intent: .findDates,
            title: session.title,
            person: session.contactName,
            candidateDates: [],
            dateRangeStart: start,
            dateRangeEnd: end,
            durationBucket: .short,
            timeBands: [.morning, .midday, .evening],
            exactStartDate: nil,
            exactEndDate: nil,
            inferredFields: [],
            explicitConstraints: [],
            needsClarification: false,
            clarificationQuestion: nil,
            clarificationOptions: [],
            matchedContextID: caseEntity.id,
            confidence: 1,
            source: "調整中から候補を追加"
        )
        startSchedulingDraft(from: interpretation, originalText: session.title, caseEntity: caseEntity)
    }

    func updateSchedulingDraft(
        duration: DurationBucket? = nil,
        timeBands: [SchedulingTimeBand]? = nil,
        month: Date? = nil
    ) {
        guard var draft = activeSchedulingDraft else { return }
        if let duration {
            draft.durationBucket = duration
            let allowed = duration.selectableBands
            let retained = draft.timeBands.filter(allowed.contains)
            draft.timeBands = retained.isEmpty ? allowed : retained
            draft.inferredFields.remove("duration")
        }
        if let timeBands {
            draft.timeBands = timeBands.isEmpty ? draft.durationBucket.selectableBands : timeBands
            draft.inferredFields.remove("timeBands")
        }
        if let month {
            let key = MonthKey(date: month)
            draft.month = key.firstDay
            draft.dateRangeStart = max(key.firstDay, Calendar.mira.startOfDay(for: now))
            draft.dateRangeEnd = key.interval.end.addingTimeInterval(-1)
            if draft.dateRangeStart > draft.dateRangeEnd {
                draft.dateRangeStart = key.firstDay
            }
        }
        activeSchedulingDraft = recommendations(for: draft, preserveManualSelection: false)
    }

    func toggleSchedulingCandidate(_ recommendationID: UUID, allowConflict: Bool = false) {
        guard var draft = activeSchedulingDraft,
              let candidate = draft.recommendations.first(where: { $0.id == recommendationID }) else { return }
        if !candidate.conflicts.isEmpty, !allowConflict,
           !draft.selectedRecommendationIDs.contains(recommendationID) {
            toast = candidate.conflicts.joined(separator: "。") + "。それでも選ぶならもう一度押してください"
            return
        }
        if draft.selectedRecommendationIDs.contains(recommendationID) {
            draft.selectedRecommendationIDs.remove(recommendationID)
        } else {
            draft.selectedRecommendationIDs.insert(recommendationID)
        }
        activeSchedulingDraft = draft
    }

    func clearRecommendedSchedulingCandidates() {
        guard var draft = activeSchedulingDraft else { return }
        let recommendationIDs = Set(draft.recommendations.filter(\.isRecommended).map(\.id))
        draft.selectedRecommendationIDs.subtract(recommendationIDs)
        activeSchedulingDraft = draft
    }

    func schedulingDraftConflicts() -> [String] {
        guard let draft = activeSchedulingDraft else { return [] }
        let ownAdjustment = conversationCase(id: draft.conversationCaseID)?.state.relatedAdjustmentID
        let held = heldCandidates(excluding: ownAdjustment, caseID: draft.conversationCaseID)
        return Array(Set(draft.selectedRecommendations.flatMap { recommendation in
            let candidate = candidateSnapshot(from: recommendation, draft: draft)
            return ConflictEngine(calendar: .mira, workDays: workDayResolver).conflicts(candidate: candidate,
                events: items, otherCandidates: held, baseRules: fetchBaseRules())
        })).sorted()
    }

    @discardableResult
    func commitSchedulingDraft(approvedContext: ScheduleReviewContext? = nil) -> Bool {
        guard let draft = activeSchedulingDraft else { return false }
        if !schedulingDraftConflicts().isEmpty, approvedContext != scheduleReviewContext() {
            toast = "現在の重なりを確認して、承認すると候補にできます"
            return false
        }
        let selected = draft.selectedRecommendations.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            return $0.timeBand.rawValue < $1.timeBand.rawValue
        }
        guard !selected.isEmpty else {
            toast = "候補を1つ以上選んでください"
            return false
        }

        let candidates = selected.map { recommendation -> CandidateSlotSnapshot in
            var candidate = candidateSnapshot(from: recommendation, draft: draft)
            candidate.overlapOverrideApproved = approvedContext != nil
            return candidate
        }
        let message = DemoSeeder.message(title: draft.title, candidates: candidates)
        let caseEntity = conversationCase(id: draft.conversationCaseID)

        if activeSchedulingIntent == .checkInvitation {
            let existing = pendingInvitations.first { $0.id == caseEntity?.state.relatedInvitationID && $0.status == .considering }
            let entity = existing ?? PendingInvitationEntity(
                title: draft.title,
                contactName: draft.person,
                status: .considering,
                candidates: candidates,
                conversationCaseID: caseEntity?.id
            )
            if existing == nil { context.insert(entity) }
            entity.title = draft.title
            entity.contactName = draft.person
            entity.candidates = candidates
            if let caseEntity {
                caseEntity.kind = .invitation
                caseEntity.status = .active
                var state = caseEntity.state
                state.relatedInvitationID = entity.id
                state.candidates = candidates
                state.durationBucket = draft.durationBucket
                state.allowedTimeBands = draft.timeBands
                caseEntity.state = state
                caseEntity.appendTurn(role: .assistant, text: "候補を整理しました。参加するか、別の日を探すか決められるよ。", at: now)
            }
        } else if let adjustmentID = caseEntity?.state.relatedAdjustmentID,
                  let existing = adjustments.first(where: { $0.id == adjustmentID }) {
            existing.title = draft.title
            existing.contactName = draft.person
            existing.rememberSentOffer()
            existing.status = .draft
            existing.candidates = candidates
            existing.refreshMessage(now: now)
            if existing.responseDeadline.map({ $0 <= now }) ?? true {
                existing.responseDeadline = HoldDeadline.suggested(for: candidates, now: now)
            }
            if let caseEntity {
                caseEntity.kind = .adjustment
                caseEntity.status = .active
                var state = caseEntity.state
                state.candidates = candidates
                state.durationBucket = draft.durationBucket
                state.allowedTimeBands = draft.timeBands
                caseEntity.state = state
                caseEntity.appendTurn(role: .assistant, text: "候補日を追加して仮押さえしました。", at: now)
            }
        } else {
            let entity = AdjustmentEntity(
                title: draft.title,
                contactName: draft.person,
                responseDeadline: HoldDeadline.suggested(for: candidates, now: now),
                status: .draft,
                candidates: candidates,
                generatedMessage: message,
                conversationCaseID: caseEntity?.id
            )
            context.insert(entity)
            if let caseEntity {
                caseEntity.kind = .adjustment
                caseEntity.status = .active
                var state = caseEntity.state
                state.relatedAdjustmentID = entity.id
                state.candidates = candidates
                state.durationBucket = draft.durationBucket
                state.allowedTimeBands = draft.timeBands
                caseEntity.state = state
                caseEntity.appendTurn(role: .assistant, text: "この候補を仮押さえしました。相手へ送る文も作ったよ。", at: now)
            }
        }

        do {
            try context.save()
            try refresh()
            completeSavedDraft(id: draft.id)
            activeSchedulingDraft = nil
            pinnedContext = nil
            Task { await reconcileReminders() }
            toast = activeSchedulingIntent == .checkInvitation
                ? "検討中の誘いに保存しました。返事は後で決められます"
                : "候補を保存しました。次は相手に送る番です"
            return true
        } catch {
            context.rollback()
            toast = "日程調整を保存できませんでした"
            return false
        }
    }

    @discardableResult
    func applyChangePreview() -> Bool {
        guard var preview = pendingChangePreview else { return false }
        do {
            guard let entity = try entity(id: preview.itemID) else { return false }
            guard entity.snapshot.deviceEvent == nil else {
                toast = "この予定の詳細から「編集」を選んでください"
                return false
            }
            guard entity.snapshot == preview.before else {
                toast = "元の予定が変わりました。詳細から変更内容を選び直してください"
                return false
            }
            guard preview.after.endDate > preview.after.startDate else { return false }
            let currentImpact = previewImpact(for: preview.after, excludingItemID: preview.itemID)
            let currentConflicts = eventEntryConflicts(for: preview.after, excludingItemID: preview.itemID)
            if currentImpact != preview.impact || currentConflicts != preview.conflicts {
                preview.impact = currentImpact
                preview.conflicts = currentConflicts
                pendingChangePreview = preview
                toast = "予定の状況が変わりました。更新した影響を確認してください"
                return false
            }
            try commitChange(preview, to: entity, undoTitle: "予定の変更")
            completeSavedDraft(id: preview.id)
            pendingChangePreview = nil
            toast = "変更を保存しました"
            return true
        } catch {
            context.rollback()
            toast = "変更を保存できませんでした"
            return false
        }
    }

    /// Writes a change. Margins the change overlaps are released.
    func commitChange(_ preview: ChangePreview, to entity: CalendarItemEntity, undoTitle: String) throws {
        let undo = captureCalendarUndo(title: undoTitle)
        let previousDate = preview.before.startDate
        if preview.after.countsAgainstWhitespace {
            for margin in preview.impact.overlappingMargins {
                if let overlapped = try self.entity(id: margin.id) { context.delete(overlapped) }
            }
        }
        entity.apply(preview.after)
        if let caseEntity = conversationCase(id: preview.caseID) {
            caseEntity.appendTurn(role: .assistant, text: "変更を保存しました", at: now)
            var state = caseEntity.state
            state.dateRangeStart = preview.after.startDate
            state.dateRangeEnd = preview.after.endDate
            state.durationBucket = preview.after.durationBucket
            state.allowedTimeBands = preview.after.schedulingTimeBand.map { [$0] } ?? []
            caseEntity.state = state
        }
        try context.save()
        try refresh()
        finishCalendarMutation(undo)
        updateMarginRecommendation(for: previousDate)
        updateMarginRecommendation(for: preview.after.startDate)
        recalculateBalance(for: previousDate)
        if !Calendar.mira.isDate(previousDate, equalTo: preview.after.startDate, toGranularity: .month) {
            recalculateBalance(for: preview.after.startDate)
        }
    }

    @discardableResult
    func applyEventCreationPreview(resolution: ImpactResolution, relocationDate: Date? = nil) -> Bool {
        guard var preview = pendingEventCreationPreview else { return false }
        guard !items.contains(where: { $0.id == preview.event.id }) else {
            completeSavedDraft(id: preview.id)
            pendingEventCreationPreview = nil
            return true
        }
        let currentImpact = previewImpact(for: preview.event)
        let currentConflicts = eventEntryConflicts(for: preview.event)
        if currentImpact != preview.impact || currentConflicts != preview.conflicts {
            preview.impact = currentImpact
            preview.conflicts = currentConflicts
            pendingEventCreationPreview = preview
            toast = "予定の状況が変わりました。更新した影響を確認してください"
            return false
        }
        let saved = commitAdvisedEvent(
            preview.event,
            impact: currentImpact,
            resolution: resolution,
            chosenRelocationDate: relocationDate
        ) {
          if let caseEntity = self.conversationCase(id: preview.caseID) {
            caseEntity.kind = .confirmedEvent
            caseEntity.status = .confirmed
            var state = caseEntity.state
            state.relatedItemID = preview.event.id
            state.dateRangeStart = preview.event.startDate
            state.dateRangeEnd = preview.event.endDate
            state.durationBucket = preview.event.durationBucket
            state.allowedTimeBands = preview.event.schedulingTimeBand.map { [$0] } ?? []
            caseEntity.state = state
            caseEntity.appendTurn(role: .assistant, text: "予定を追加しました", at: self.now)
          }
        }
        guard saved else { return false }
        completeSavedDraft(id: preview.id)
        pendingEventCreationPreview = nil
        return true
    }

    // MARK: - Private routing helpers

    private func resolvedAutomaticContext(from candidates: [ContextSearchResult]) -> ContextSearchResult? {
        guard let first = candidates.first else { return nil }
        let second = candidates.dropFirst().first?.score ?? 0
        return first.score >= 75 && first.score - second >= 18 ? first : nil
    }

    private func shouldContinueActiveConversation(for text: String) -> Bool {
        guard pinnedContext == nil,
              let active = conversationCase(id: activeConversationCaseID),
              now.timeIntervalSince(active.lastActivityAt) < 7 * 24 * 60 * 60,
              text.count <= 48 else { return false }
        let cues = [
            "夜は", "昼は", "朝は", "夜なし", "昼なし", "朝なし", "土曜", "日曜", "平日",
            "やっぱ", "じゃあ", "それで", "その件", "この件", "候補", "断る文", "柔らかく",
            "来週なら", "別の日", "時間は", "何時", "なしで", "外して"
        ]
        return cues.contains(where: text.contains)
    }

    private func contextResult(forCaseID caseID: UUID?) -> ContextSearchResult? {
        guard let entity = conversationCase(id: caseID) else { return nil }
        let state = entity.state
        return ContextSearchResult(
            id: entity.id,
            kind: entity.kind,
            title: entity.title,
            subtitle: entity.kind.title,
            startDate: state.dateRangeStart,
            endDate: state.dateRangeEnd,
            relatedCaseID: entity.id,
            relatedItemID: state.relatedItemID,
            relatedAdjustmentID: state.relatedAdjustmentID,
            relatedInvitationID: state.relatedInvitationID,
            score: 200,
            isPast: state.dateRangeEnd.map { $0 < now } ?? false
        )
    }

    private func ensureConversationCase(
        interpretation: ConversationInterpretation,
        resolvedContext: ContextSearchResult?
    ) -> ConversationCaseEntity {
        if let caseID = resolvedContext?.relatedCaseID,
           let existing = conversationCase(id: caseID) {
            return existing
        }
        if let active = conversationCase(id: activeConversationCaseID), pinnedContext != nil {
            return active
        }

        let kind: ConversationCaseKind
        switch interpretation.intent {
        case .findDates: kind = .adjustment
        case .checkInvitation, .declineInvitation: kind = .invitation
        case .updateExisting, .askAboutExisting: kind = resolvedContext?.kind ?? .confirmedEvent
        case .addEvent: kind = .draft
        case .unknown: kind = .draft
        }
        let state = ConversationCaseState(
            relatedItemID: resolvedContext?.relatedItemID,
            relatedAdjustmentID: resolvedContext?.relatedAdjustmentID,
            relatedInvitationID: resolvedContext?.relatedInvitationID,
            person: interpretation.person,
            dateRangeStart: interpretation.dateRangeStart,
            dateRangeEnd: interpretation.dateRangeEnd,
            durationBucket: interpretation.durationBucket,
            allowedTimeBands: interpretation.timeBands,
            explicitConstraints: interpretation.explicitConstraints,
            candidates: [],
            lastIntent: interpretation.intent
        )
        let entity = ConversationCaseEntity(
            title: resolvedContext?.title ?? interpretation.title,
            kind: kind,
            state: state
        )
        context.insert(entity)
        try? context.save()
        try? refresh()
        return conversationCase(id: entity.id) ?? entity
    }

    private func presentClarification(
        for interpretation: ConversationInterpretation,
        originalText: String,
        caseEntity: ConversationCaseEntity
    ) {
        let question = interpretation.clarificationQuestion ?? "どのくらいの予定になりそう？"
        let options = interpretation.clarificationOptions.isEmpty
            ? DurationBucket.allCases.map(\.title)
            : interpretation.clarificationOptions
        activeClarification = ConversationClarification(
            caseID: caseEntity.id,
            question: question,
            options: options,
            originalText: originalText
        )
        caseEntity.appendTurn(role: .assistant, text: question, at: now)
        try? context.save()
        try? refresh()
    }

    /// A pasted invitation is parked as a pending invitation right away, keeping
    /// the inviter's dates as candidates, so the detail sheet can check its impact
    /// and draft a reply before the person answers.
    private func capturePendingInvitation(
        from interpretation: ConversationInterpretation,
        originalText: String,
        caseEntity: ConversationCaseEntity
    ) {
        let deadlines = invitationDeadlineMonthDays(in: originalText)
        let candidates = invitationCandidates(from: interpretation, excluding: deadlines.excluded)
        let invitation = PendingInvitationEntity(
            title: invitationTitle(from: interpretation, originalText: originalText),
            contactName: interpretation.person,
            memo: originalText,
            replyDeadline: invitationReplyDeadline(from: deadlines.all, candidates: candidates),
            status: .considering,
            candidates: candidates,
            conversationCaseID: caseEntity.id
        )
        context.insert(invitation)

        caseEntity.title = invitation.title
        caseEntity.kind = .invitation
        caseEntity.status = .active
        var state = caseEntity.state
        state.relatedInvitationID = invitation.id
        state.candidates = candidates
        state.lastIntent = .checkInvitation
        caseEntity.state = state
        caseEntity.appendTurn(
            role: .assistant,
            text: candidates.isEmpty
                ? "検討中に置きました。日付が決まったら候補を探せます。"
                : "検討中に置きました。参加した場合の余白を確認できます。",
            at: now
        )
        capturedInvitationID = invitation.id
        Task { await refreshInvitationReminder(invitation) }
    }

    private static let invitationDatePattern =
        "(?<!\\d)(\\d{1,2})(?:[/／]|月)(\\d{1,2})日?(?:\\([^)]*\\)|（[^）]*）)?"

    /// Month/day pairs written as a reply deadline ("12/15までに返事", "締切は12/15").
    /// `excluded` drops a date the text also mentions elsewhere, so it stays an event candidate.
    private func invitationDeadlineMonthDays(in text: String) -> (all: [DateComponents], excluded: [DateComponents]) {
        let date = Self.invitationDatePattern
        let deadlinePatterns = [
            date + "(?:中|の)?まで(?:に)?[^。\\n！!？?]{0,10}?(?:返事|返信|回答|連絡|教えて|知らせ)",
            "(?:締切|締め切り|〆切|返事の期限|回答期限)[はがを:：\\s]*" + date,
            "(?:出欠|返事|返信|回答|連絡|参加可否)[^。\\n！!？?\\d]{0,8}?" + date + "(?:中|の)?まで"
        ]
        func monthDays(_ pattern: String) -> [(location: Int, date: DateComponents)] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            let nsText = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).compactMap { match in
                guard let month = Int(nsText.substring(with: match.range(at: 1))),
                      let day = Int(nsText.substring(with: match.range(at: 2))) else { return nil }
                return (match.range(at: 1).location, DateComponents(month: month, day: day))
            }
        }
        // Keyed by position so a date matched by two deadline patterns counts once.
        let deadlines = Dictionary(deadlinePatterns.flatMap(monthDays), uniquingKeysWith: { first, _ in first }).map(\.value)
        let mentions = monthDays(date).map(\.date)
        let unique = Array(Set(deadlines))
        let excluded = unique.filter { deadline in
            mentions.filter { $0 == deadline }.count <= deadlines.filter { $0 == deadline }.count
        }
        return (unique, excluded)
    }

    /// The reply deadline falls before the event: it rolls into next year only
    /// when the event does too (or has no date yet); otherwise a passed deadline is not kept.
    private func invitationReplyDeadline(
        from monthDays: [DateComponents],
        candidates: [CandidateSlotSnapshot]
    ) -> Date? {
        let calendar = Calendar.mira
        let today = calendar.startOfDay(for: now)
        let year = calendar.component(.year, from: now)
        let latestEvent = candidates.map(\.startDate).max()
        let dates = monthDays.compactMap { components -> Date? in
            guard let month = components.month, let day = components.day,
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
            if date >= today { return date }
            guard let next = calendar.date(from: DateComponents(year: year + 1, month: month, day: day)),
                  latestEvent.map({ next <= $0 }) ?? true else { return nil }
            return next
        }
        return dates.min()?.setting(hour: 23, minute: 59)
    }

    private func invitationCandidates(
        from interpretation: ConversationInterpretation,
        excluding deadlines: [DateComponents]
    ) -> [CandidateSlotSnapshot] {
        let duration = interpretation.durationBucket ?? .short
        // An exact clock time without any date falls back to today in the
        // interpreter; an invitation without a date stays undated instead.
        let uniqueDays = Array(Set(interpretation.candidateDates.map { Calendar.mira.startOfDay(for: $0) }))
            .filter { !deadlines.contains(Calendar.mira.dateComponents([.month, .day], from: $0)) }
            .sorted()
            .prefix(5)

        if let exactStart = interpretation.exactStartDate {
            let time = Calendar.mira.dateComponents([.hour, .minute], from: exactStart)
            let length = interpretation.exactEndDate.map { max(30 * 60, $0.timeIntervalSince(exactStart)) }
                ?? TimeInterval(duration.representativeMinutes * 60)
            return uniqueDays.map { day in
                let start = day.setting(hour: time.hour ?? 19, minute: time.minute ?? 0)
                let band = schedulingBand(for: start)
                return CandidateSlotSnapshot(
                    startDate: start,
                    endDate: start.addingTimeInterval(length),
                    timeOfDay: band.legacyTimeOfDay,
                    schedulingTimeBand: band,
                    durationBucket: duration,
                    exactTimeKnown: true
                )
            }
        }
        let band = interpretation.timeBands.first ?? duration.selectableBands.first ?? .midday
        return uniqueDays.map { candidate(on: $0, band: band, duration: duration) }
    }

    private func invitationTitle(from interpretation: ConversationInterpretation, originalText: String) -> String {
        let title = interpretation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = title.isEmpty || title == originalText ? originalText : title
        let patterns = [
            "\\d{1,2}[/-]\\d{1,2}",
            "(?:\\d{1,2}月)?\\d{1,2}日",
            "[（(][月火水木金土日][）)]",
            "[月火水木金土日]曜日?",
            "(?:今日|明日|明後日|今週|来週|再来週|今月|来月|今度)(?:の)?",
            "\\d{1,2}(?::\\d{2}|時(?:半|\\d{1,2}分)?)(?:から|〜|~|-)?",
            "(?:やるよ|するよ|しよう|やろう|あるよ|あるけど|です|だよ)$"
        ]
        let sentence = source
            .components(separatedBy: CharacterSet(charactersIn: "\n。！？!?"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? source
        var stripped = sentence
        for pattern in patterns {
            stripped = stripped.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let cleaned = stripped.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let fallback = sentence.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let result = cleaned.count >= 2 ? cleaned : fallback
        guard !result.isEmpty else { return "届いた誘い" }
        return result.count > 20 ? String(result.prefix(20)) + "…" : result
    }

    private func startSchedulingDraft(
        from interpretation: ConversationInterpretation,
        originalText: String,
        caseEntity: ConversationCaseEntity
    ) {
        guard let duration = interpretation.durationBucket else { return }
        var bands = interpretation.timeBands.isEmpty ? duration.selectableBands : interpretation.timeBands
        if interpretation.explicitConstraints.contains(where: { $0.contains("夜を除外") }) {
            bands.removeAll { $0 == .evening }
        }
        if bands.isEmpty {
            activeClarification = ConversationClarification(
                caseID: caseEntity.id,
                question: "朝・昼・夜のどこなら行けそう？",
                options: duration.selectableBands.map(\.title),
                originalText: interpretation.title
            )
            return
        }

        let defaultRange = RuleBasedConversationInterpreter().defaultSearchRange(text: originalText, now: now)
        let shouldUseFullPeriod = shouldExpandSchedulingPeriod(for: originalText)
        let start = shouldUseFullPeriod
            ? defaultRange.start
            : interpretation.dateRangeStart ?? interpretation.candidateDates.min() ?? defaultRange.start
        let end = shouldUseFullPeriod
            ? defaultRange.end
            : interpretation.dateRangeEnd ?? interpretation.candidateDates.max() ?? defaultRange.end
        var draft = SchedulingDraft(
            conversationCaseID: caseEntity.id,
            title: caseEntity.title,
            person: interpretation.person ?? caseEntity.state.person,
            month: MonthKey(date: start).firstDay,
            dateRangeStart: start,
            dateRangeEnd: max(start, end),
            durationBucket: duration,
            timeBands: bands,
            inferredFields: interpretation.inferredFields
        )
        draft = recommendations(for: draft, preserveManualSelection: false)

        if !interpretation.candidateDates.isEmpty {
            let preferredDays = Set(interpretation.candidateDates.map { Calendar.mira.startOfDay(for: $0) })
            let preferred = draft.recommendations
                .filter { preferredDays.contains(Calendar.mira.startOfDay(for: $0.day)) }
                .sorted { $0.score > $1.score }
            let source = preferred.isEmpty
                ? draft.recommendations.sorted { $0.score > $1.score }
                : preferred
            let recommended = source.prefix(min(5, max(1, source.count)))
            let recommendedIDs = Set(recommended.map(\.id))
            draft.recommendations = draft.recommendations.map { candidate in
                var copy = candidate
                copy.isRecommended = recommendedIDs.contains(candidate.id)
                return copy
            }
            draft.selectedRecommendationIDs = recommendedIDs
        }

        activeSchedulingIntent = interpretation.intent
        activeSchedulingDraft = draft
        selectedMonth = draft.month
        selectedDate = draft.dateRangeStart

        var state = caseEntity.state
        state.dateRangeStart = draft.dateRangeStart
        state.dateRangeEnd = draft.dateRangeEnd
        state.durationBucket = duration
        state.allowedTimeBands = bands
        state.lastIntent = interpretation.intent
        caseEntity.state = state
        caseEntity.appendTurn(role: .assistant, text: "良さそうな候補を先に選びました。違うところだけ直してね。", at: now)
        try? context.save()
        try? refresh()
    }

    /// Broad requests such as "来週どこかで" describe a search period, not a
    /// whitelist. Model-suggested dates inside that period remain highlighted,
    /// while every day stays available for the user to choose.
    private func shouldExpandSchedulingPeriod(for text: String) -> Bool {
        let broadTokens = ["どこか", "いつか", "今週", "来週", "再来週", "今月", "来月"]
        guard broadTokens.contains(where: text.contains) else { return false }

        let relativeSpecificDates = ["今日", "明日", "明後日"]
        guard !relativeSpecificDates.contains(where: text.contains) else { return false }

        let explicitDayPattern = #"(?:月|火|水|木|金|土|日)(?:曜|曜日)|\d{1,2}\s*(?:月|/|\.|-)\s*\d{1,2}"#
        return text.range(of: explicitDayPattern, options: .regularExpression) == nil
    }

    func refreshSchedulingRecommendations() {
        if let draft = activeSchedulingDraft {
            activeSchedulingDraft = recommendations(for: draft, preserveManualSelection: true)
        }
    }

    private func recommendations(
        for draft: SchedulingDraft,
        preserveManualSelection: Bool
    ) -> SchedulingDraft {
        var value = draft
        let held = heldCandidates(caseID: draft.conversationCaseID)
        let range = DateInterval(start: draft.dateRangeStart, end: draft.dateRangeEnd)
        let candidates = schedulingRecommendationEngine.recommendations(
            title: draft.title,
            dateRange: range,
            duration: draft.durationBucket,
            timeBands: draft.timeBands,
            items: items,
            heldCandidates: held,
            baseRules: fetchBaseRules(),
            notBefore: now
        )
        let recommendedIDs = Set(candidates.filter(\.isRecommended).map(\.id))
        if preserveManualSelection {
            let oldSelectedKeys = Set(draft.selectedRecommendations.map { selectionKey(day: $0.day, band: $0.timeBand) })
            let retained = candidates.filter { oldSelectedKeys.contains(selectionKey(day: $0.day, band: $0.timeBand)) }.map(\.id)
            value.selectedRecommendationIDs = Set(retained)
        } else {
            value.selectedRecommendationIDs = recommendedIDs
        }
        value.recommendations = candidates
        return value
    }

    private func selectionKey(day: Date, band: SchedulingTimeBand) -> String {
        "\(Int(Calendar.mira.startOfDay(for: day).timeIntervalSince1970))-\(band.rawValue)"
    }

    private func candidateSnapshot(
        from recommendation: CandidateRecommendation,
        draft: SchedulingDraft
    ) -> CandidateSlotSnapshot {
        var candidate = recommendation.candidateSnapshot
        guard draft.detailedTimeEnabled,
              let hour = draft.detailedStartHour else { return candidate }
        let minute = draft.detailedStartMinute ?? 0
        let start = recommendation.day.setting(hour: hour, minute: minute)
        candidate.startDate = start
        candidate.endDate = start.addingTimeInterval(TimeInterval(draft.durationBucket.representativeMinutes * 60))
        candidate.exactTimeKnown = true
        candidate.schedulingTimeBand = schedulingBand(for: start)
        return candidate
    }

    private func makeChangePreview(
        interpretation: ConversationInterpretation,
        resolvedContext: ContextSearchResult?,
        caseEntity: ConversationCaseEntity
    ) -> ChangePreview? {
        let itemID = resolvedContext?.relatedItemID ?? caseEntity.state.relatedItemID
        guard let itemID, let before = items.first(where: { $0.id == itemID }) else { return nil }
        var after = before

        if let parsedStart = interpretation.exactStartDate {
            let oldDuration = max(30 * 60, before.endDate.timeIntervalSince(before.startDate))
            let exactStart: Date
            if interpretation.candidateDates.isEmpty {
                let components = Calendar.mira.dateComponents([.hour, .minute], from: parsedStart)
                exactStart = before.startDate.setting(
                    hour: components.hour ?? Calendar.mira.component(.hour, from: before.startDate),
                    minute: components.minute ?? 0
                )
            } else {
                exactStart = parsedStart
            }
            after.startDate = exactStart
            after.endDate = interpretation.exactEndDate.map { parsedEnd in
                if interpretation.candidateDates.isEmpty {
                    let components = Calendar.mira.dateComponents([.hour, .minute], from: parsedEnd)
                    return before.startDate.setting(hour: components.hour ?? 21, minute: components.minute ?? 0)
                }
                return parsedEnd
            } ?? exactStart.addingTimeInterval(oldDuration)
            after.exactTimeKnown = true
            after.schedulingTimeBand = schedulingBand(for: exactStart)
        } else if let date = interpretation.candidateDates.first {
            let band = interpretation.timeBands.first ?? before.schedulingTimeBand ?? schedulingBand(for: before.startDate)
            let duration = interpretation.durationBucket ?? before.durationBucket ?? .short
            let interval = band.representativeInterval(on: date, duration: duration)
            after.startDate = interval.start
            after.endDate = interval.end
            after.schedulingTimeBand = band
            after.durationBucket = duration
            after.exactTimeKnown = false
        }

        let conflicts = eventEntryConflicts(for: after, excludingItemID: before.id)
        return ChangePreview(
            caseID: caseEntity.id,
            itemID: itemID,
            title: before.title,
            before: before,
            after: after,
            conflicts: conflicts,
            impact: previewImpact(for: after)
        )
    }

    private func makeEventCreationPreview(
        interpretation: ConversationInterpretation,
        caseEntity: ConversationCaseEntity
    ) async -> EventCreationPreview? {
        let start: Date
        let end: Date
        let exactKnown: Bool
        let band: SchedulingTimeBand?
        let duration = interpretation.durationBucket ?? .short

        if let exactStart = interpretation.exactStartDate {
            start = exactStart
            end = interpretation.exactEndDate ?? exactStart.addingTimeInterval(TimeInterval(duration.representativeMinutes * 60))
            exactKnown = true
            band = schedulingBand(for: exactStart)
        } else if let date = interpretation.candidateDates.first {
            let selectedBand = interpretation.timeBands.first ?? duration.selectableBands.first ?? .midday
            let interval = selectedBand.representativeInterval(on: date, duration: duration)
            start = interval.start
            end = interval.end
            exactKnown = false
            band = selectedBand
        } else {
            return nil
        }

        var event = await prepareEvent(
            title: caseEntity.title,
            startDate: start,
            endDate: end,
            isAllDay: duration == .fullDay,
            isImportant: false
        )
        event.schedulingTimeBand = band
        event.durationBucket = duration
        event.exactTimeKnown = exactKnown
        event.conversationCaseID = caseEntity.id
        return EventCreationPreview(
            caseID: caseEntity.id,
            event: event,
            conflicts: eventEntryConflicts(for: event),
            impact: previewImpact(for: event)
        )
    }

    private func schedulingBand(for date: Date) -> SchedulingTimeBand {
        let hour = Calendar.mira.component(.hour, from: date)
        switch hour {
        case ..<12: return .morning
        case 12..<17: return .midday
        default: return .evening
        }
    }

    private func summaryReply(
        for context: ContextSearchResult?,
        caseEntity: ConversationCaseEntity
    ) -> String {
        guard let context else { return "どの予定か、左のボタンから選べます" }
        if let itemID = context.relatedItemID,
           let item = items.first(where: { $0.id == itemID }) {
            return "\(item.title)は\(item.startDate.japaneseShortDate)の\(item.timeDescription)。負荷は\(item.loadClass.title)です。"
        }
        if let adjustmentID = context.relatedAdjustmentID,
           let adjustment = adjustments.first(where: { $0.id == adjustmentID }) {
            return "\(adjustment.title)は候補\(adjustment.candidates.count)件で返事待ちです。"
        }
        if let invitationID = context.relatedInvitationID,
           let invitation = pendingInvitations.first(where: { $0.id == invitationID }) {
            return "\(invitation.title)はまだ検討中です。参加した場合の余白も確認できます。"
        }
        return "\(caseEntity.title)について続けられます"
    }
}
