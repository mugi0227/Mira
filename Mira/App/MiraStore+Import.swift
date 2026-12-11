import Foundation

@MainActor
extension MiraStore {
    /// Adds the plans the person kept from a screenshot import in one step,
    /// so a single undo takes the whole import back.
    @discardableResult
    func importCandidates(_ candidates: [ImportCandidate]) -> Int {
        let chosen = candidates.filter { $0.isSelected && $0.end > $0.start }
        guard !chosen.isEmpty else { return 0 }
        let undo = captureCalendarUndo(title: "カレンダーの引っ越し")
        do {
            let rules = fetchLoadRules()
            for candidate in chosen {
                let snapshot: CalendarItemSnapshot
                switch candidate.kind {
                case .event:
                    let evaluation = loadEngine.evaluate(
                        title: candidate.title,
                        startDate: candidate.start,
                        endDate: candidate.end,
                        isAllDay: candidate.isAllDay,
                        explicitRules: rules
                    )
                    snapshot = CalendarItemSnapshot(
                        id: UUID(),
                        title: candidate.title,
                        startDate: candidate.start,
                        endDate: candidate.end,
                        isAllDay: candidate.isAllDay,
                        kind: .confirmed,
                        marginKind: nil,
                        loadClass: evaluation.loadClass,
                        loadReason: evaluation.reason,
                        bufferBeforeMinutes: evaluation.bufferBeforeMinutes,
                        bufferAfterMinutes: evaluation.bufferAfterMinutes,
                        isImportantTime: candidate.isImportantTime,
                        sourceID: nil,
                        colorTag: candidate.colorTag,
                        occupiesTime: true
                    )
                case .memo:
                    snapshot = CalendarItemSnapshot(
                        id: UUID(),
                        title: candidate.title,
                        startDate: candidate.start,
                        endDate: candidate.end,
                        isAllDay: candidate.isAllDay,
                        kind: .confirmed,
                        marginKind: nil,
                        loadClass: .light,
                        loadReason: "",
                        bufferBeforeMinutes: 0,
                        bufferAfterMinutes: 0,
                        isImportantTime: false,
                        sourceID: nil,
                        colorTag: candidate.colorTag,
                        occupiesTime: false
                    )
                case .margin(let marginKind):
                    let canonical = marginKind.canonicalKind
                    let key = MonthKey(date: candidate.start)
                    let monthGoals = goals.filter {
                        $0.year == key.year && $0.month == key.month && $0.kind == canonical && $0.isEnabled
                    }
                    let goalID: UUID?
                    if canonical == .custom {
                        let candidateTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let titledGoals = monthGoals.compactMap { goal -> (UUID, String)? in
                            guard let customTitle = goal.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !customTitle.isEmpty else { return nil }
                            return (goal.id, customTitle)
                        }
                        let exact = titledGoals.filter {
                            candidateTitle.localizedCaseInsensitiveCompare($0.1) == .orderedSame
                        }
                        if exact.count == 1 {
                            goalID = exact[0].0
                        } else {
                            let partial = titledGoals.filter {
                                candidateTitle.localizedCaseInsensitiveContains($0.1)
                            }
                            goalID = partial.count == 1 ? partial[0].0 : nil
                        }
                    } else {
                        goalID = monthGoals.first?.id
                    }
                    snapshot = CalendarItemSnapshot(
                        id: UUID(),
                        title: candidate.title,
                        startDate: candidate.start,
                        endDate: candidate.end,
                        isAllDay: candidate.isAllDay,
                        kind: .margin,
                        marginKind: canonical,
                        loadClass: .light,
                        loadReason: "自分のために確保した余白",
                        bufferBeforeMinutes: 0,
                        bufferAfterMinutes: 0,
                        isImportantTime: canonical == .importantPeople,
                        sourceID: goalID,
                        colorTag: nil,
                        occupiesTime: nil
                    )
                case .birthday:
                    let start = Calendar.mira.startOfDay(for: candidate.start)
                    let end = Calendar.mira.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
                    snapshot = CalendarItemSnapshot(
                        id: UUID(),
                        title: candidate.title,
                        startDate: start,
                        endDate: end,
                        isAllDay: true,
                        kind: .birthday,
                        marginKind: nil,
                        loadClass: .light,
                        loadReason: "",
                        bufferBeforeMinutes: 0,
                        bufferAfterMinutes: 0,
                        isImportantTime: false,
                        sourceID: nil,
                        colorTag: candidate.colorTag,
                        occupiesTime: false
                    )
                }
                context.insert(CalendarItemEntity(snapshot: snapshot))
            }
            try context.save()
            try refresh()
            finishCalendarMutation(undo)
            let months = Set(chosen.map { MonthKey(date: $0.start) })
            for month in months {
                updateMarginRecommendation(for: month.firstDay)
                recalculateBalance(for: month.firstDay)
            }
            toast = "\(chosen.count)件の予定を引っ越しました"
            return chosen.count
        } catch {
            context.rollback()
            toast = "取り込めませんでした"
            return 0
        }
    }
}
