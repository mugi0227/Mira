import Foundation

/// What a tool hands back: a compact text for the model, plus what the
/// person sees in the chat.
struct MiraToolResult: Sendable {
    var summary: String
    var activity: ChatActivity
    var card: ChatCard?
}

@MainActor
extension MiraStore {
    // MARK: - Conversation

    func sendChat(_ rawText: String) async {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isChatResponding else { return }
        isChatResponding = true
        defer { isChatResponding = false }

        chatMessages.append(ChatMessage(role: .user, text: text, createdAt: now))
        let reply = ChatMessage(role: .assistant, text: "", isStreaming: true, createdAt: now)
        chatMessages.append(reply)
        let sink = ChatTurnSink(store: self, messageID: reply.id)

        await refreshDeviceCalendar(around: now)
        do {
            if let intent = selfTimeIntent(in: text) {
                respondToSelfTimeRequest(intent, sink: sink)
            } else {
                let interpreter = ProductionConversationInterpreter(base: RuleBasedConversationInterpreter())
                let interpretation = await interpreter.interpret(
                    text: text, now: now, pinnedContext: nil, searchCandidates: [], recentTurns: []
                )
                if interpretation.intent == .addEvent, interpretation.exactStartDate != nil {
                    try await RuleBasedChatAgent(interpreter: interpreter).respond(to: text, store: self, sink: sink)
                } else {
                    try await currentChatAgent().respond(to: text, store: self, sink: sink)
                }
            }
        } catch {
            sink.setText(ChatAnswer.failure)
            updateChatMessage(reply.id) {
                $0.cards = []
                $0.activities = []
                $0.failure = .aiUnavailable
            }
        }
        if sink.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sink.setText(sink.hasCards ? "この案はいかがですか？" : "うまく読み取れませんでした。日付や相手を入れてもう一度教えてね。")
        }
        updateChatMessage(reply.id) { $0.isStreaming = false }
        persistChat()
    }

    func resetChat() {
        chatMessages = []
        chatAgent = nil
        persistChat()
    }

    // MARK: - History

    /// Restores the last conversation once per launch so Mira can be picked up
    /// where it was left. Only finished turns are stored.
    func restoreChatIfNeeded() {
        guard !chatHistoryRestored else { return }
        chatHistoryRestored = true
        guard chatMessages.isEmpty, let url = Self.chatHistoryURL,
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) else { return }
        chatMessages = saved.filter { !$0.isStreaming }
    }

    func persistChat() {
        guard let url = Self.chatHistoryURL else { return }
        let finished = chatMessages.filter { !$0.isStreaming }.suffix(Self.chatHistoryLimit)
        if finished.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONEncoder().encode(Array(finished)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static let chatHistoryLimit = 100

    static var chatHistoryURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Mira", isDirectory: true)
            .appendingPathComponent("chat-history.json")
    }

    func currentChatAgent() -> any MiraChatAgent {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-chat-failure") {
            return UnavailableChatAgent()
        }
        if ProcessInfo.processInfo.arguments.contains("-ui-markdown-reply") {
            return MarkdownDemoChatAgent()
        }
        #endif
        if let chatAgent { return chatAgent }
        let agent = MiraChatAgentFactory.make()
        chatAgent = agent
        return agent
    }

    func updateChatMessage(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let index = chatMessages.firstIndex(where: { $0.id == id }) else { return }
        change(&chatMessages[index])
    }

    // MARK: - Cards

    @discardableResult
    func applyChatCard(messageID: UUID, cardID: UUID) -> Bool {
        guard let message = chatMessages.first(where: { $0.id == messageID }),
              let card = message.cards.first(where: { $0.id == cardID }) else { return false }
        switch card {
        case .selfTime(let proposal):
            return applySelfTimeCard(messageID: messageID, proposal: proposal)
        case .eventProposal(var proposal):
            guard proposal.state == .pending else { return false }
            // Re-check against the calendar as it is now, not as it was when proposed.
            let impact = previewImpact(for: proposal.event)
            let conflicts = chatConflicts(for: proposal.event)
            guard conflicts == proposal.conflicts, sameMargins(impact, proposal.impact) else {
                proposal.impact = impact
                proposal.conflicts = conflicts
                askAgain(messageID: messageID, card: .eventProposal(proposal))
                return false
            }
            let saved = commitAdvisedEvent(proposal.event, impact: impact, resolution: .exception)
            guard saved else { return false }
            undoEntry?.chatCardID = proposal.id
            proposal.state = .applied
            replaceChatCard(messageID: messageID, with: .eventProposal(proposal))
            persistChat()
            return true
        case .moveProposal(var proposal):
            guard proposal.state == .pending else { return false }
            do {
                guard let entity = try entity(id: proposal.preview.itemID),
                      entity.snapshot == proposal.preview.before else {
                    toast = "予定が変わったので、もう一度お願いしてね"
                    return false
                }
                var preview = proposal.preview
                preview.impact = previewImpact(for: preview.after, excludingItemID: preview.itemID)
                preview.conflicts = chatConflicts(for: preview.after, excludingItemID: preview.itemID)
                guard preview.conflicts == proposal.preview.conflicts,
                      sameMargins(preview.impact, proposal.preview.impact) else {
                    proposal.preview = preview
                    askAgain(messageID: messageID, card: .moveProposal(proposal))
                    return false
                }
                try commitChange(preview, to: entity, undoTitle: "予定の移動")
                undoEntry?.chatCardID = proposal.id
                proposal.state = .applied
                replaceChatCard(messageID: messageID, with: .moveProposal(proposal))
                persistChat()
                toast = "\(preview.title)を動かしました"
                return true
            } catch {
                context.rollback()
                toast = "移動できませんでした"
                return false
            }
        default:
            return false
        }
    }

    /// Every overlap, untruncated: approving a card may take these dates away
    /// from other plans, so none of them can hide behind "ほか1件".
    private func chatConflicts(for event: CalendarItemSnapshot, excludingItemID: UUID? = nil) -> [String] {
        var seen: Set<String> = []
        return eventEntryConflictDetails(for: event, excludingItemID: excludingItemID)
            .map(\.text).filter { seen.insert($0).inserted }
    }

    private func sameMargins(_ lhs: ScheduleImpact, _ rhs: ScheduleImpact) -> Bool {
        Set(lhs.overlappingMargins.map(\.id)) == Set(rhs.overlappingMargins.map(\.id))
    }

    private func askAgain(messageID: UUID, card: ChatCard) {
        replaceChatCard(messageID: messageID, with: card)
        persistChat()
        toast = "予定の状況が変わりました。カードの内容をもう一度確認してください"
    }

    func markChatCardUndone(_ cardID: UUID) {
        guard let message = chatMessages.first(where: { $0.cards.contains { $0.id == cardID } }),
              let card = message.cards.first(where: { $0.id == cardID }) else { return }
        switch card {
        case .eventProposal(var proposal):
            proposal.state = .undone
            replaceChatCard(messageID: message.id, with: .eventProposal(proposal))
        case .moveProposal(var proposal):
            proposal.state = .undone
            replaceChatCard(messageID: message.id, with: .moveProposal(proposal))
        default:
            return
        }
        persistChat()
    }

    func dismissChatCard(messageID: UUID, cardID: UUID) {
        guard let message = chatMessages.first(where: { $0.id == messageID }),
              let card = message.cards.first(where: { $0.id == cardID }) else { return }
        switch card {
        case .selfTime(let proposal):
            dismissSelfTimeCard(messageID: messageID, proposal: proposal)
            return
        case .eventProposal(var proposal):
            proposal.state = .dismissed
            replaceChatCard(messageID: messageID, with: .eventProposal(proposal))
        case .moveProposal(var proposal):
            proposal.state = .dismissed
            replaceChatCard(messageID: messageID, with: .moveProposal(proposal))
        default:
            break
        }
        persistChat()
    }

    private func replaceChatCard(messageID: UUID, with card: ChatCard) {
        updateChatMessage(messageID) { message in
            guard let index = message.cards.firstIndex(where: { $0.id == card.id }) else { return }
            message.cards[index] = card
        }
    }

    // MARK: - Tools (read or propose only; never mutate)

    func toolListSchedule(from start: Date, to end: Date) -> MiraToolResult {
        let range = DateInterval(start: start, end: max(end, start))
        let found = items
            .filter { $0.startDate < range.end && $0.endDate > range.start }
            .sorted { $0.startDate < $1.startDate }
        let label = rangeLabel(start, end)
        let lines = found.prefix(24).map { item in
            let kind = item.kind == .margin ? "余白" : (item.kind == .birthday ? "誕生日" : "予定")
            return "- \(ChatAnswer.date(item.startDate)) \(item.timeDescription) [\(kind)] \(item.title)"
        }
        let summary = found.isEmpty
            ? "\(label)：予定も余白もありません。"
            : "\(label)：\(found.count)件\n" + lines.joined(separator: "\n")
        return MiraToolResult(
            summary: summary,
            activity: ChatActivity(symbol: "calendar", text: "\(label)の予定を確認"),
            card: found.isEmpty ? nil : .schedule(ChatScheduleSummary(title: label, items: Array(found.prefix(12))))
        )
    }

    func toolFindOpenSlots(
        purpose: String,
        from start: Date,
        to end: Date,
        duration: DurationBucket,
        bands: [SchedulingTimeBand]
    ) -> MiraToolResult {
        let held = heldCandidates()
        let range = DateInterval(start: start, end: max(end, start.addingTimeInterval(3600)))
        let candidates = schedulingRecommendationEngine.recommendations(
            title: purpose,
            dateRange: range,
            duration: duration,
            timeBands: bands,
            items: items,
            heldCandidates: held,
            baseRules: fetchBaseRules(),
            notBefore: now
        )
        // Best five by score, then shown in date order so the list reads like a calendar.
        let clean = candidates
            .filter { $0.conflicts.isEmpty }
            .sorted { $0.score > $1.score }
            .prefix(5)
            .sorted { $0.day == $1.day ? $0.timeBand.rawValue < $1.timeBand.rawValue : $0.day < $1.day }
        let slots = clean.map { candidate in
            let interval = candidate.timeBand.representativeInterval(on: candidate.day, duration: candidate.durationBucket, calendar: .mira)
            return ChatOpenSlot(start: interval.start, end: interval.end, band: candidate.timeBand, note: candidate.reasons.first)
        }
        let label = rangeLabel(start, end)
        let summary = slots.isEmpty
            ? "\(label)に、余白や基本時間とぶつからない候補は見つかりませんでした。"
            : "\(label)の候補（余白・基本時間とぶつからない順）：\n" + slots.map {
                "- \(ChatAnswer.date($0.start)) \($0.band.title) \(timeText($0.start))–\(timeText($0.end))"
            }.joined(separator: "\n")
        return MiraToolResult(
            summary: summary,
            activity: ChatActivity(symbol: "sparkle.magnifyingglass", text: "\(label)の空きを探索"),
            card: slots.isEmpty ? nil : .openSlots(ChatOpenSlots(purpose: purpose, slots: Array(slots)))
        )
    }

    func toolProposeEvent(title: String, start: Date, end: Date, isAllDay: Bool) async -> MiraToolResult {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeEnd = end > start ? end : start.addingTimeInterval(2 * 3600)
        var event = await prepareEvent(title: cleanTitle.isEmpty ? "予定" : cleanTitle, startDate: start, endDate: safeEnd, isAllDay: isAllDay, isImportant: false)
        event.colorTag = suggestedColor(forTitle: event.title)
        let impact = previewImpact(for: event)
        let conflicts = chatConflicts(for: event)
        let proposal = ChatEventProposal(event: event, impact: impact, conflicts: conflicts)
        var notes = conflicts
        if !impact.overlappingMargins.isEmpty {
            notes.append("余白「\(impact.overlappingMargins.map(\.title).joined(separator: "、"))」と重なります")
        }
        let summary = "提案カードを作成：\(event.title) \(rangeLabel(event.startDate, event.endDate)) \(event.timeDescription)。負荷：\(event.loadClass.title)。"
            + (notes.isEmpty ? "問題なし。" : "注意：" + notes.joined(separator: "／"))
            + " まだ保存していません。本人がカードで決めます。"
        return MiraToolResult(
            summary: summary,
            activity: ChatActivity(symbol: "calendar.badge.plus", text: "「\(event.title)」の影響をチェック"),
            card: .eventProposal(proposal)
        )
    }

    func toolProposeMove(titleQuery: String, to newDay: Date) -> MiraToolResult {
        let query = titleQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = items
            .filter { $0.kind == .confirmed && $0.deviceEvent == nil && $0.endDate > now }
            .filter { query.isEmpty ? false : ($0.title.contains(query) || query.contains($0.title)) }
            .sorted { $0.startDate < $1.startDate }
        guard let item = matches.first else {
            return MiraToolResult(
                summary: "「\(query)」に当たる今後の予定が見つかりませんでした。",
                activity: ChatActivity(symbol: "magnifyingglass", text: "「\(query)」を検索"),
                card: nil
            )
        }
        let time = Calendar.mira.dateComponents([.hour, .minute], from: item.startDate)
        let newStart = newDay.setting(hour: time.hour ?? 9, minute: time.minute ?? 0)
        var after = item
        after.startDate = newStart
        after.endDate = newStart.addingTimeInterval(item.endDate.timeIntervalSince(item.startDate))
        let impact = previewImpact(for: after, excludingItemID: item.id)
        let conflicts = chatConflicts(for: after, excludingItemID: item.id)
        let preview = ChangePreview(caseID: item.conversationCaseID, itemID: item.id, title: item.title,
            before: item, after: after, conflicts: conflicts, impact: impact)
        let summary = "移動案：\(item.title) \(ChatAnswer.date(item.startDate)) → \(ChatAnswer.date(newStart))。"
            + (conflicts.isEmpty && impact.overlappingMargins.isEmpty ? "問題なし。" : "注意：" + (conflicts + impact.overlappingMargins.map { "余白「\($0.title)」と重なる" }).joined(separator: "／"))
            + " まだ動かしていません。"
        return MiraToolResult(
            summary: summary,
            activity: ChatActivity(symbol: "arrow.left.arrow.right", text: "「\(item.title)」の移動先をチェック"),
            card: .moveProposal(ChatMoveProposal(preview: preview))
        )
    }

    func toolMonthBalance(month: Date) -> MiraToolResult {
        let key = MonthKey(date: month)
        let monthGoals = goals.filter { $0.year == key.year && $0.month == key.month }
            .sorted { $0.priority > $1.priority }
        let lines = monthGoals.map { goal -> ChatBalanceLine in
            let value = progress(for: goal)
            return ChatBalanceLine(kind: goal.kind, current: value.current, target: value.target, customTitle: goal.customTitle)
        }
        let busy = items.filter { $0.countsAgainstWhitespace && key.interval.contains($0.startDate) }
        let heavy = busy.filter { $0.loadClass >= .heavy }.count
        let summary = "対象期間：\(rangeLabel(key.interval.start, key.interval.end))。\(month.japaneseMonthTitle)：予定\(busy.count)件（重め\(heavy)件）。"
            + lines.map { "\($0.title) \($0.current)/\($0.target)" }.joined(separator: "、")
        return MiraToolResult(
            summary: summary,
            activity: ChatActivity(symbol: "leaf", text: "\(month.japaneseMonthTitle)の余白バランスを確認"),
            card: lines.isEmpty ? nil : .balance(ChatBalanceSummary(month: month, lines: lines))
        )
    }

    func toolDraftMessage(purpose: String, text: String) -> MiraToolResult {
        MiraToolResult(
            summary: "メッセージ案をカードにしました（コピーして使えます）。",
            activity: ChatActivity(symbol: "text.bubble", text: "\(purpose)の文面を作成"),
            card: .message(ChatMessageDraft(purpose: purpose, text: text))
        )
    }

    func declineDraftText(title: String, person: String?, audience: DeclineAudience) async -> String {
        await declineGenerator.generate(title: title, person: person, previous: nil, softer: false,
            audience: audience, generationIndex: 0).text
    }

    // MARK: - Helpers

    func rangeLabel(_ start: Date, _ end: Date) -> String {
        let calendar = Calendar.mira
        let lastDay = end > start ? end.addingTimeInterval(-1) : start
        if calendar.isDate(start, inSameDayAs: lastDay) { return ChatAnswer.date(start) }
        return "\(ChatAnswer.date(start))〜\(ChatAnswer.date(lastDay))"
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle.mira.hour().minute())
    }
}

/// Streams one assistant turn into the chat as it is produced.
@MainActor
final class ChatTurnSink {
    private unowned let store: MiraStore
    let messageID: UUID
    private(set) var text = ""
    private(set) var hasCards = false

    init(store: MiraStore, messageID: UUID) {
        self.store = store
        self.messageID = messageID
    }

    func setText(_ value: String) {
        text = value
        store.updateChatMessage(messageID) { $0.text = value }
    }

    func record(_ result: MiraToolResult) {
        store.updateChatMessage(messageID) { message in
            message.activities.append(result.activity)
            if let card = result.card { message.cards.append(card) }
        }
        if result.card != nil { hasCards = true }
    }
}
