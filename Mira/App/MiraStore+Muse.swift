import Foundation

/// Keeps the Mira server's copy of the schedule fresh for an outside AI agent
/// (such as Meta's Muse), and brings the agent's proposals into the chat,
/// where the person sees the impact on their 余白 and decides.
@MainActor
extension MiraStore {
    /// True when the person turned the bridge on and the server allows it.
    var canSyncMuseBridge: Bool {
        MuseBridgeService.isEnabled && account?.premium == true
            && MiraAccountService.shared.isSignedIn && MiraAccountService.shared.serverURL != nil
            && !demoModeEnabled
    }

    /// Coalesces bursts of edits into one upload a few seconds later.
    func scheduleMuseBridgeSync() {
        guard canSyncMuseBridge else { return }
        museSyncTask?.cancel()
        museSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await self?.syncMuseBridge()
        }
    }

    func museBridgeSnapshot() -> MuseBridgeSnapshot {
        var progressByGoal: [UUID: (current: Int, target: Int)] = [:]
        for goal in goals where goal.isEnabled { progressByGoal[goal.id] = progress(for: goal) }
        return MuseBridgeSnapshot.make(
            items: items,
            goals: goals,
            progress: progressByGoal,
            baseRules: fetchBaseRules(),
            workDays: workDayResolver,
            now: now
        )
    }

    /// Uploads the schedule when it changed, then picks up any proposals.
    func syncMuseBridge(force: Bool = false) async {
        guard canSyncMuseBridge else { return }
        let snapshot = museBridgeSnapshot()
        let signature = snapshot.contentSignature
        do {
            if force || signature != lastMuseSnapshotSignature {
                try await MuseBridgeService().upload(snapshot)
                lastMuseSnapshotSignature = signature
            }
            lastMuseSyncAt = Date()
            await pullMuseProposals()
        } catch {
            if force { toast = error.localizedDescription }
        }
    }

    /// Each proposal becomes a chat card with Mira's usual impact check. Nothing
    /// is saved until the person applies the card.
    func pullMuseProposals() async {
        guard canSyncMuseBridge,
              let proposals = try? await MuseBridgeService().pendingProposals(),
              !proposals.isEmpty else { return }
        restoreChatIfNeeded()
        let formatter = MuseBridgeSnapshot.isoFormatter()
        var delivered: [String] = []
        for proposal in proposals {
            guard let start = formatter.date(from: proposal.start) else { continue }
            let end = formatter.date(from: proposal.end) ?? start.addingTimeInterval(2 * 3600)
            let result = await toolProposeEvent(title: proposal.title, start: start, end: end, isAllDay: proposal.allDay)
            let note = proposal.note.map { "\n「\($0)」" } ?? ""
            chatMessages.append(ChatMessage(
                role: .assistant,
                text: "Museから予定の提案が届きました。余白への影響を見て、入れるかどうか決めてください。\(note)",
                activities: [ChatActivity(symbol: "sparkles", text: "Museからの提案を確認")] + [result.activity],
                cards: result.card.map { [$0] } ?? [],
                createdAt: now,
                isProactive: true
            ))
            delivered.append(proposal.id)
        }
        guard !delivered.isEmpty else { return }
        persistChat()
        hasUnreadMiraSuggestion = true
        try? await MuseBridgeService().acknowledge(delivered)
    }
}
