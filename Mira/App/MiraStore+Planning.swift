import Foundation
import SwiftData

@MainActor
extension MiraStore {
    func finishOnboarding(targets: [MarginKind: Int]) {
        do {
            onboardingCompleted = true
            settingsEntity?.onboardingCompleted = true
            settingsEntity?.updatedAt = .now

            let canonicalTargets = Dictionary(
                targets.map { ($0.key.canonicalKind, $0.value) },
                uniquingKeysWith: { current, _ in current }
            )

            for offset in 0...2 {
                let month = selectedMonth.addingMonths(offset)
                try DemoSeeder.seedDefaultGoals(in: context, month: month, targets: canonicalTargets, calendar: .mira)
            }
            try context.save()
            try refresh()
            autoPlaceMargins(for: selectedMonth, offerUndo: false)
        } catch {
            context.rollback()
            onboardingCompleted = false
            toast = "初期設定を保存できませんでした"
        }
    }

    func ensurePlan(for month: Date, provisional showCopyToast: Bool = true) {
        let key = MonthKey(date: month)
        guard !goals.contains(where: { $0.year == key.year && $0.month == key.month }) else { return }
        let isFuture = key.firstDay > MonthKey(date: now).firstDay
        do {
            let previous = month.addingMonths(-1)
            let previousKey = MonthKey(date: previous)
            let previousGoals = goals.filter { $0.year == previousKey.year && $0.month == previousKey.month }
            if previousGoals.isEmpty {
                try DemoSeeder.seedDefaultGoals(in: context, month: month, targets: [:], calendar: .mira)
            } else {
                for goal in previousGoals {
                    context.insert(MarginGoalEntity(snapshot: MarginGoalSnapshot(
                        id: UUID(), year: key.year, month: key.month, kind: goal.kind,
                        targetCount: goal.targetCount, durationHours: goal.durationHours,
                        priority: goal.priority, isEnabled: goal.isEnabled,
                        customTitle: goal.customTitle, durationMinutes: goal.durationMinutes,
                        isTentative: isFuture
                    )))
                }
                try context.save()
            }
            try refresh()
            if showCopyToast && isFuture && !previousGoals.isEmpty {
                toast = "前の月と同じ余白を、いったん置いておきました"
            }
        } catch {
            context.rollback()
            toast = "未来月の設定を作れませんでした"
        }
    }

    var currentMonthHasTentativeGoals: Bool {
        let key = MonthKey(date: selectedMonth)
        return goals.contains { $0.year == key.year && $0.month == key.month && $0.isTentative }
    }

    func confirmMarginPlan(for month: Date) {
        let key = MonthKey(date: month)
        do {
            let tentative = try context.fetch(FetchDescriptor<MarginGoalEntity>())
                .filter { $0.year == key.year && $0.month == key.month && $0.isTentative == true }
            guard !tentative.isEmpty else { return }
            tentative.forEach { $0.isTentative = false }
            try context.save()
            try refresh()
        } catch {
            context.rollback()
            toast = "余白の目標を確定できませんでした"
        }
    }

    /// `offerUndo` is false for placement the person did not ask for directly
    /// (finishing onboarding), where an undo bar would only be noise.
    func autoPlaceMargins(for month: Date, offerUndo: Bool = true) {
        ensurePlan(for: month, provisional: false)
        let key = MonthKey(date: month)
        let monthGoals = goals.filter { $0.year == key.year && $0.month == key.month }
        let monthItems = items.filter { $0.startDate < key.interval.end && $0.endDate > key.interval.start }
        let existingMargins = monthItems.filter { $0.kind == .margin }
        let events = monthItems.filter { $0.kind != .margin }
        let baseRules = fetchBaseRules()
        let proposal = scheduler.propose(
            month: month,
            goals: monthGoals,
            events: events,
            existingMargins: existingMargins,
            baseRules: baseRules,
            notBefore: now
        )
        let undo = captureCalendarUndo(title: "余白の配置")
        do {
            proposal.slots.forEach { context.insert(CalendarItemEntity(snapshot: $0)) }
            try context.save()
            try refresh()
            if offerUndo { finishCalendarMutation(undo) }
            updateMarginRecommendation(for: month)
            recalculateBalance(for: month)
            toast = proposal.unmetGoals.isEmpty
                ? "余白をいい感じに置きました"
                : "置けなかった余白もあるので、あとで見直してください"
        } catch {
            context.rollback()
            toast = "余白を配置できませんでした"
        }
    }

    func prepareEvent(
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        isImportant: Bool,
        colorTag: EventColorTag? = nil
    ) async -> CalendarItemSnapshot {
        await refreshDeviceCalendar(around: startDate, through: endDate)
        let semantic = await classifier.classify(
            title: title,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay
        )
        let evaluation = loadEngine.evaluate(
            title: title,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            semantic: semantic,
            explicitRules: fetchLoadRules()
        )
        return CalendarItemSnapshot(
            id: UUID(),
            title: title,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            kind: .confirmed,
            marginKind: nil,
            loadClass: evaluation.loadClass,
            loadReason: evaluation.reason,
            bufferBeforeMinutes: evaluation.bufferBeforeMinutes,
            bufferAfterMinutes: evaluation.bufferAfterMinutes,
            isImportantTime: isImportant,
            sourceID: nil,
            colorTag: colorTag,
            occupiesTime: true
        )
    }

    func previewImpact(for event: CalendarItemSnapshot) -> ScheduleImpact {
        previewImpact(for: event, excludingItemID: event.id)
    }

    @discardableResult
    func commitEvent(
        _ event: CalendarItemSnapshot,
        impact: ScheduleImpact = .none,
        resolution: ImpactResolution = .exception,
        chosenRelocationDate: Date? = nil
    ) -> Bool {
        commitAdvisedEvent(event, impact: impact == .none ? previewImpact(for: event) : impact,
            resolution: resolution, chosenRelocationDate: chosenRelocationDate)
    }

    @discardableResult
    func addMargin(kind: MarginKind, on date: Date, goalID: UUID? = nil) -> Bool {
        let kind = kind.canonicalKind
        let key = MonthKey(date: date)
        let matching = goals.filter { $0.year == key.year && $0.month == key.month && $0.kind == kind && $0.isEnabled }
        let goal = matching.first { $0.id == goalID } ?? matching.first
        let duration = goal?.effectiveDurationMinutes ?? kind.defaultDurationHours * 60
        let startHour = kind == .rest ? 9 : 13
        let start = date.setting(hour: startHour)
        let end = start.addingTimeInterval(Double(duration) * 60)
        let snapshot = CalendarItemSnapshot(
            id: UUID(),
            title: goal?.title ?? kind.title,
            startDate: start,
            endDate: end,
            isAllDay: kind == .rest && duration >= 10 * 60,
            kind: .margin,
            marginKind: kind,
            loadClass: .light,
            loadReason: "自分のために確保した余白",
            bufferBeforeMinutes: 0,
            bufferAfterMinutes: 0,
            isImportantTime: false,
            sourceID: goal?.id
        )
        let undo = captureCalendarUndo(title: "余白の追加")
        do {
            context.insert(CalendarItemEntity(snapshot: snapshot))
            try context.save()
            try refresh()
            finishCalendarMutation(undo)
            recalculateBalance(for: date)
            return true
        } catch {
            context.rollback()
            persistenceIssue = "余白を保存できませんでした。入力を残しています。もう一度追加してください。"
            return false
        }
    }

    /// Moves a plan to another day, keeping its time of day.
    func moveItem(id: UUID, to date: Date) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard !Calendar.mira.isDate(item.startDate, inSameDayAs: date) else { return }
        let time = Calendar.mira.dateComponents([.hour, .minute], from: item.startDate)
        rescheduleItem(id: id, toStart: date.setting(hour: time.hour ?? 9, minute: time.minute ?? 0))
    }

    func previewLocalEventEdit(id: UUID, title: String, start: Date, end: Date, isAllDay: Bool) -> ChangePreview? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, start.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite,
              let before = items.first(where: { $0.id == id }),
              before.kind == .confirmed, before.deviceEvent == nil else { return nil }
        let start = isAllDay && (!before.isAllDay || start != before.startDate) ? start.setting(hour: 9) : start
        let end = isAllDay && (!before.isAllDay || end != before.endDate) ? end.setting(hour: 21) : end
        guard end > start else { return nil }

        var after = before
        after.title = title
        after.startDate = start
        after.endDate = end
        after.isAllDay = isAllDay
        if isAllDay != before.isAllDay, before.occupiesTime == nil {
            after.occupiesTime = before.countsAgainstWhitespace
        }
        let timingChanged = start != before.startDate || end != before.endDate || isAllDay != before.isAllDay
        if timingChanged {
            after.exactTimeKnown = true
            after.schedulingTimeBand = nil
            after.durationBucket = nil
        }
        return ChangePreview(caseID: before.conversationCaseID, itemID: id, title: title,
            before: before, after: after,
            conflicts: timingChanged ? eventEntryConflicts(for: after) : [],
            impact: timingChanged ? previewImpact(for: after) : .none)
    }

    func saveLocalEventEdit(_ preview: ChangePreview) -> Bool {
        do {
            let after = preview.after
            guard let entity = try entity(id: preview.itemID), entity.snapshot == preview.before,
                  let current = previewLocalEventEdit(id: preview.itemID, title: after.title,
                    start: after.startDate, end: after.endDate, isAllDay: after.isAllDay),
                  current.after == after, current.conflicts == preview.conflicts,
                  current.impact == preview.impact else { return false }
            guard preview.before != after else { return true }
            try commitChange(current, to: entity, undoTitle: "予定の変更")
            toast = "変更を保存しました"
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    /// Moves a plan to a new start, keeping its length. A move the person made
    /// themselves is already an explicit choice, so it saves at once with undo
    /// and only stops to ask when it would cost a margin or collide.
    func rescheduleItem(id: UUID, toStart newStart: Date, durationSeconds: TimeInterval? = nil) {
        do {
            guard let entity = try entity(id: id) else { return }
            guard entity.snapshot.deviceEvent == nil else {
                toast = "この予定の詳細から「編集」を選んでください"
                return
            }
            let duration = durationSeconds ?? entity.endDate.timeIntervalSince(entity.startDate)
            guard duration.isFinite, duration > 0 else { return }
            let newEnd = newStart.addingTimeInterval(duration)
            guard newStart != entity.startDate || newEnd != entity.endDate else { return }
            var after = entity.snapshot
            after.startDate = newStart
            after.endDate = newEnd
            if after.kind == .margin, after.marginKind == .rest {
                after.isAllDay = duration >= 10 * 3600
            }
            let impact = previewImpact(for: after, excludingItemID: id)
            let conflicts = eventEntryConflicts(for: after, excludingItemID: id)
            let preview = ChangePreview(caseID: after.conversationCaseID, itemID: id, title: after.title,
                before: entity.snapshot, after: after, conflicts: conflicts, impact: impact)
            if conflicts.isEmpty, impact.overlappingMargins.isEmpty, impact.protectionLevel == .flexible {
                let sameDay = Calendar.mira.isDate(entity.startDate, inSameDayAs: newStart)
                try commitChange(preview, to: entity, undoTitle: sameDay ? "時間の変更" : "予定の移動")
                toast = sameDay
                    ? "\(after.title)を\(newStart.formatted(Date.FormatStyle.mira.hour().minute()))からにしました"
                    : "\(after.title)を\(newStart.japaneseShortDate)へ移しました"
            } else {
                pendingChangePreview = preview
            }
        } catch {
            context.rollback()
            toast = "移動できませんでした"
        }
    }

    func deleteItem(id: UUID) {
        do {
            if let entity = try entity(id: id) {
                guard entity.snapshot.deviceEvent == nil else {
                    toast = "iPhoneの予定は、詳細の「編集」から削除できます"
                    return
                }
                let undo = captureCalendarUndo(title: "予定の削除")
                let affectedDate = entity.startDate
                context.delete(entity)
                try context.save()
                try refresh()
                finishCalendarMutation(undo)
                updateMarginRecommendation(for: affectedDate)
                recalculateBalance(for: affectedDate)
            }
        } catch {
            context.rollback()
            toast = "削除できませんでした"
        }
    }

    func deleteDuplicateCalendarItems() {
        let ids = CalendarDisplayOptions.duplicateIDs(in: items)
        guard !ids.isEmpty else {
            toast = "重複する予定はありません"
            return
        }
        do {
            let undo = captureCalendarUndo(title: "重複イベントの削除")
            let duplicates = try ids.compactMap { try entity(id: $0) }
            let months = Set(duplicates.map { MonthKey(date: $0.startDate).firstDay })
            for duplicate in duplicates { context.delete(duplicate) }
            try context.save()
            try refresh()
            finishCalendarMutation(undo)
            for month in months {
                updateMarginRecommendation(for: month)
                recalculateBalance(for: month)
            }
            toast = "重複する予定を\(duplicates.count)件削除しました"
        } catch {
            context.rollback()
            toast = "削除できませんでした"
        }
    }

    func correctLoad(itemID: UUID, to load: LoadClass, rememberKeyword: Bool) {
        do {
            guard let entity = try entity(id: itemID) else { return }
            let affectedDate = entity.startDate
            let undo = captureCalendarUndo(title: "負荷の変更")
            entity.loadRaw = load.rawValue
            entity.loadReason = "あなたが明示的に変更した負荷"
            let buffer = loadEngine.correctedBuffers(title: entity.title, load: load)
            entity.bufferBeforeMinutes = buffer.before
            entity.bufferAfterMinutes = buffer.after
            if rememberKeyword {
                context.insert(LoadRuleEntity(keyword: entity.title, loadClass: load))
            }
            try context.save()
            try refresh()
            finishCalendarMutation(undo)
            updateMarginRecommendation(for: affectedDate)
            recalculateBalance(for: affectedDate)
            toast = rememberKeyword ? "似た予定にも覚えておきます" : "この予定だけ直しました"
        } catch {
            context.rollback()
            toast = "負荷を変更できませんでした"
        }
    }

    func progress(for goal: MarginGoalSnapshot) -> (current: Int, target: Int) {
        let key = MonthKey(year: goal.year, month: goal.month)
        let current: Int
        if goal.kind == .importantPeople {
            current = items.filter { ($0.kind != .confirmed || $0.countsAgainstWhitespace) && $0.isImportantTime && key.interval.contains($0.startDate) }.count
        } else if goal.kind == .freeEvening {
            let engine = FreeEveningEngine()
            let days = daysInMonth(key.firstDay)
            current = Int(days.reduce(0.0) { total, date in
                total + engine.value(for: date, items: items.filter { Calendar.mira.isDate($0.startDate, inSameDayAs: date) })
            }.rounded(.down))
        } else {
            current = items.filter {
                goal.matches($0) && key.interval.contains($0.startDate)
            }.count
        }
        return (current, goal.targetCount)
    }

    func updateGoal(_ goal: MarginGoalSnapshot, target: Int, durationMinutes: Int? = nil, title: String? = nil) {
        do {
            let goalID = goal.id
            var descriptor = FetchDescriptor<MarginGoalEntity>(predicate: #Predicate { $0.id == goalID })
            descriptor.fetchLimit = 1
            if let entity = try context.fetch(descriptor).first {
                entity.targetCount = max(0, target)
                entity.isEnabled = target > 0
                if let durationMinutes { entity.durationMinutes = min(24 * 60, max(30, durationMinutes)) }
                if goal.kind == .custom, let title {
                    let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { entity.customTitle = cleaned }
                }
                try context.save()
                try refresh()
                recalculateBalance(for: MonthKey(year: goal.year, month: goal.month).firstDay)
            }
        } catch {
            context.rollback()
            toast = "目標を変更できませんでした"
        }
    }

    @discardableResult
    func addCustomGoal(title: String, target: Int, durationMinutes: Int, month: Date) -> Bool {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        let key = MonthKey(date: month)
        do {
            context.insert(MarginGoalEntity(snapshot: MarginGoalSnapshot(
                id: UUID(), year: key.year, month: key.month, kind: .custom,
                targetCount: max(0, target), durationHours: max(1, durationMinutes / 60),
                priority: MarginKind.custom.defaultPriority, isEnabled: target > 0,
                customTitle: cleaned, durationMinutes: min(24 * 60, max(30, durationMinutes))
            )))
            try context.save()
            try refresh()
            recalculateBalance(for: month)
            return true
        } catch {
            context.rollback()
            toast = "目標を保存できませんでした"
            return false
        }
    }
}
