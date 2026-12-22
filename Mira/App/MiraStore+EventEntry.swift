import Foundation

@MainActor
extension MiraStore {
    /// Returns advisory conflicts for a proposed confirmed event.
    /// These are intentionally warnings, not hard blockers: the user may still
    /// explicitly choose to add the event after reviewing the impact.
    func eventEntryConflicts(
        for event: CalendarItemSnapshot,
        excludingItemID: UUID? = nil,
        excludingAdjustmentID: UUID? = nil
    ) -> [String] {
        let details = eventEntryConflictDetails(for: event, excludingItemID: excludingItemID,
            excludingAdjustmentID: excludingAdjustmentID)
        var lines = details.prefix(2).map(\.text)
        if details.count > 2 { lines.append("ほか\(details.count - 2)件") }
        return lines
    }

    func eventEntryConflictDetails(
        for event: CalendarItemSnapshot,
        excludingItemID: UUID? = nil,
        excludingAdjustmentID: UUID? = nil
    ) -> [ConflictEngine.Detail] {
        guard event.kind != .confirmed || event.countsAgainstWhitespace else { return [] }
        let occupied = event.occupiedInterval
        let candidate = CandidateSlotSnapshot(
            startDate: occupied.start,
            endDate: occupied.end,
            timeOfDay: event.isAllDay ? .allDay : timeOfDay(for: event.startDate)
        )
        let held = heldSlots(excludingOwner: excludingAdjustmentID, caseID: event.conversationCaseID)
        let excludedID = excludingItemID ?? event.id

        let candidateTitles = Dictionary(held.map { ($0.id, $0.ownerTitle) }, uniquingKeysWith: { first, _ in first })
        return ConflictEngine(calendar: .mira, workDays: workDayResolver).conflictDetailEntries(
            candidate: candidate,
            events: items.filter { $0.id != excludedID },
            otherCandidates: held.map(\.candidate),
            candidateTitles: candidateTitles,
            baseRules: fetchBaseRules()
        )
    }

    func currentGoalDeficits(in month: Date) -> [MarginKind: Int] {
        goalDeficits(in: month, using: items)
    }

    /// Projects the monthly goals if the user chooses to add the event as-is.
    /// Any protected margin that the event occupies is treated as consumed.
    func projectedGoalDeficits(afterAdding event: CalendarItemSnapshot) -> [MarginKind: Int] {
        let occupiedMarginIDs = Set(
            items.filter {
                (event.kind != .confirmed || event.countsAgainstWhitespace) && $0.kind == .margin && $0.occupiedInterval.intersects(event.occupiedInterval)
            }.map(\.id)
        )
        var hypothetical = items.filter { !occupiedMarginIDs.contains($0.id) && $0.id != event.id }
        hypothetical.append(event)
        return goalDeficits(in: event.startDate, using: hypothetical)
    }

    func worsenedGoalDeficits(afterAdding event: CalendarItemSnapshot) -> [MarginKind: Int] {
        let current = currentGoalDeficits(in: event.startDate)
        let projected = projectedGoalDeficits(afterAdding: event)
        var result: [MarginKind: Int] = [:]
        for (kind, projectedDeficit) in projected {
            if projectedDeficit > (current[kind] ?? 0) {
                result[kind] = projectedDeficit
            }
        }
        return result
    }

    /// Finds nearby slots at the same clock time that avoid confirmed events,
    /// protected margins, base unavailable hours, other held adjustments, and
    /// do not worsen the user's monthly goal deficits.
    func alternativeEventStartDates(
        for event: CalendarItemSnapshot,
        limit: Int = 3,
        searchDays: Int = 28
    ) -> [Date] {
        guard limit > 0, searchDays > 0 else { return [] }

        let calendar = Calendar.mira
        let duration = max(30 * 60, event.endDate.timeIntervalSince(event.startDate))
        let startComponents = calendar.dateComponents([.hour, .minute], from: event.startDate)
        let startHour = startComponents.hour ?? 18
        let startMinute = startComponents.minute ?? 0
        let originalDay = event.startDate.startOfDay(calendar: calendar)
        let baselineDeficits = currentGoalDeficits(in: event.startDate)
        var results: [Date] = []

        for offset in 1...searchDays {
            let day = originalDay.addingDays(offset, calendar: calendar)
            let start = event.isAllDay
                ? day.setting(hour: 9, calendar: calendar)
                : day.setting(hour: startHour, minute: startMinute, calendar: calendar)
            let end = event.isAllDay
                ? day.setting(hour: 21, calendar: calendar)
                : start.addingTimeInterval(duration)

            var moved = event
            moved.startDate = start
            moved.endDate = end

            let hasConflict = !eventEntryConflicts(for: moved, excludingItemID: event.id).isEmpty
            let projected = projectedGoalDeficits(afterAdding: moved)
            let worsensGoals = projected.contains { kind, deficit in
                deficit > (baselineDeficits[kind] ?? 0)
            }

            if !hasConflict && !worsensGoals {
                results.append(start)
            }
            if results.count >= limit { break }
        }
        return results
    }

    /// Commits a user-reviewed event. Choosing an exception consumes any
    /// protected margin under the event so goal progress reflects reality.
    @discardableResult
    func commitAdvisedEvent(
        _ event: CalendarItemSnapshot,
        impact: ScheduleImpact,
        resolution: ImpactResolution,
        chosenRelocationDate: Date? = nil,
        beforeSave: (() -> Void)? = nil
    ) -> Bool {
        guard !event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              event.startDate.timeIntervalSinceReferenceDate.isFinite,
              event.endDate.timeIntervalSinceReferenceDate.isFinite,
              event.endDate > event.startDate,
              event.bufferBeforeMinutes >= 0,
              event.bufferAfterMinutes >= 0 else {
            toast = "予定名と開始・終了日時を確認してください"
            return false
        }
        do {
            guard try entity(id: event.id) == nil else {
                toast = "この予定はすでに登録されています"
                return false
            }
        } catch {
            toast = "保存済みの予定を確認できませんでした"
            return false
        }
        let currentImpact = previewImpact(for: event)
        guard Set(impact.overlappingMargins) == Set(currentImpact.overlappingMargins) else {
            toast = "余白への影響が変わりました。最新の影響を確認してください"
            return false
        }
        let relocationDate = chosenRelocationDate ?? currentImpact.relocationCandidates.first
        if resolution == .relocate {
            guard currentImpact.overlappingMargins.count == 1,
                  let date = relocationDate, date >= now,
                  currentImpact.relocationCandidates.contains(date) else {
                toast = "移動先を見直すか、影響を承認してそのまま追加してください"
                return false
            }
        }
        let undo = captureCalendarUndo(title: "予定の追加")
        do {
            switch resolution {
            case .relocate:
                if let date = relocationDate {
                    for margin in currentImpact.overlappingMargins {
                        try moveMargin(margin, to: date)
                    }
                }
            case .exception:
                for margin in currentImpact.overlappingMargins {
                    if let entity = try entity(id: margin.id) {
                        context.delete(entity)
                    }
                }
            }

            context.insert(CalendarItemEntity(snapshot: event))
            beforeSave?()
            let displacedTitles = releaseHolds(takenBy: event)
            try context.save()
            try refresh()
            finishCalendarMutation(undo)
            updateMarginRecommendation(for: event.startDate)
            recalculateBalance(for: event.startDate)
            recentlyDisplacedTitles = displacedTitles
            let added = resolution == .exception && !impact.overlappingMargins.isEmpty
                ? "例外として予定を追加しました"
                : "予定を追加しました"
            toast = displacedTitles.isEmpty ? added : "\(added)。\(displacedTitlesDescription)の重なる候補を外しました"
            return true
        } catch {
            context.rollback()
            try? refresh()
            toast = "予定を保存できませんでした"
            return false
        }
    }

    var displacedTitlesDescription: String {
        guard let first = recentlyDisplacedTitles.first else { return "" }
        let others = recentlyDisplacedTitles.count - 1
        return others > 0 ? "「\(first)」ほか\(others)件" : "「\(first)」"
    }

    private func goalDeficits(in month: Date, using sourceItems: [CalendarItemSnapshot]) -> [MarginKind: Int] {
        let key = MonthKey(date: month)
        let monthGoals = goals.filter { $0.year == key.year && $0.month == key.month && $0.isEnabled }
        var deficits: [MarginKind: Int] = [:]

        for goal in monthGoals {
            let current: Int
            switch goal.kind {
            case .importantPeople:
                current = sourceItems.filter {
                    ($0.kind != .confirmed || $0.countsAgainstWhitespace) && $0.isImportantTime && key.interval.contains($0.startDate)
                }.count
            case .freeEvening:
                let engine = FreeEveningEngine()
                current = Int(daysInMonth(key.firstDay).reduce(0.0) { total, date in
                    let dayItems = sourceItems.filter {
                        Calendar.mira.isDate($0.startDate, inSameDayAs: date)
                    }
                    return total + engine.value(for: date, items: dayItems)
                }.rounded(.down))
            default:
                current = sourceItems.filter {
                    goal.matches($0) && key.interval.contains($0.startDate)
                }.count
            }

            let deficit = max(0, goal.targetCount - current)
            if deficit > 0 {
                deficits[goal.kind, default: 0] += deficit
            }
        }
        return deficits
    }

    private func timeOfDay(for date: Date) -> TimeOfDayKind {
        let hour = Calendar.mira.component(.hour, from: date)
        switch hour {
        case ..<12: return .morning
        case 12..<17: return .afternoon
        default: return .evening
        }
    }
}
