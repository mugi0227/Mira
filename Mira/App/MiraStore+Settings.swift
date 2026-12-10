import Foundation
import SwiftData

@MainActor
extension MiraStore {
    func setColorStyle(_ style: AppColorStyle) {
        colorStyle = style
        settingsEntity?.colorStyleRaw = style.rawValue
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setTheme(_ newTheme: AppThemeKind) {
        theme = newTheme
        settingsEntity?.themeRaw = newTheme.rawValue
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setAssistantEnabled(_ enabled: Bool) {
        assistantEnabled = enabled
        settingsEntity?.assistantEnabled = enabled
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setCharacterNotificationsEnabled(_ enabled: Bool) {
        characterNotificationsEnabled = enabled
        settingsEntity?.characterNotificationsEnabled = enabled
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setMarginComfortLevel(_ level: MarginComfortLevel, applyRecommendation: Bool = true) {
        marginComfortLevel = level
        settingsEntity?.marginComfortRaw = level.rawValue
        settingsEntity?.updatedAt = .now
        try? context.save()
        updateMarginRecommendation(for: selectedMonth)
        if applyRecommendation {
            applyCurrentMarginRecommendation()
        }
    }

    func loadMarginNudgeThreshold() {
        marginNudgeThreshold = MarginNudgeThreshold(rawValue: settingsEntity?.marginNudgeThresholdRaw ?? "") ?? .standard
    }

    func setMarginNudgeThreshold(_ threshold: MarginNudgeThreshold) {
        settingsEntity?.marginNudgeThresholdRaw = threshold.rawValue
        settingsEntity?.updatedAt = .now
        do {
            try context.save()
            marginNudgeThreshold = threshold
        } catch {
            context.rollback()
            toast = "ホームのひとこと目安を保存できませんでした"
        }
    }

    func setWeekStartDay(_ value: WeekStartDay) {
        weekStartDay = value
        settingsEntity?.weekStartRaw = value.rawValue
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setWhitespaceMeterDirection(_ direction: WhitespaceMeterDirection) {
        whitespaceMeterDirection = direction
        settingsEntity?.whitespaceMeterDirectionRaw = direction.rawValue
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func setShowsPublicHolidays(_ enabled: Bool) {
        showsPublicHolidays = enabled
        settingsEntity?.deviceHolidaysEnabled = enabled
        settingsEntity?.updatedAt = .now
        try? context.save()
    }

    func visibleHolidayTitle(on date: Date) -> String? {
        showsPublicHolidays ? JapanesePublicHolidays.title(on: date) : nil
    }

    func addImportantPerson(name: String, monthlyTarget: Int?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        context.insert(ImportantPersonEntity(
            name: trimmed,
            monthlyTarget: monthlyTarget,
            targetEnabled: monthlyTarget != nil
        ))
        try? context.save()
        try? refresh()
        toast = "大切な人を追加しました"
    }

    func removeImportantPerson(id: UUID) {
        guard let person = importantPeople.first(where: { $0.id == id }) else { return }
        context.delete(person)
        try? context.save()
        try? refresh()
    }

    func friendShareLevel(for person: ImportantPersonEntity) -> FriendShareLevel {
        person.friendShareLevelRaw.flatMap(FriendShareLevel.init(rawValue:)) ?? .freeOnly
    }

    func setFriendShareLevel(_ level: FriendShareLevel, for person: ImportantPersonEntity) {
        person.friendShareLevelRaw = level.rawValue
        try? context.save()
    }

    func setNotificationsEnabled(_ enabled: Bool) async {
        if enabled {
            let granted = await NotificationService.shared.requestAuthorization()
            notificationsEnabled = granted
            settingsEntity?.notificationsEnabled = granted
        } else {
            notificationsEnabled = false
            settingsEntity?.notificationsEnabled = false
        }
        try? context.save()
        await reconcileReminders()
    }

    func setDemoModeEnabled(_ enabled: Bool) async {
        demoModeEnabled = enabled
        settingsEntity?.demoModeEnabled = enabled
        clock = enabled ? DemoClock.standard : SystemClock()
        selectedMonth = now
        selectedDate = now
        do {
            try context.save()
            if !enabled { ensurePlan(for: now) }
            await refreshDeviceCalendar()
            await reconcileReminders()
        } catch {
            context.rollback()
            demoModeEnabled = settingsEntity?.demoModeEnabled ?? false
            clock = demoModeEnabled ? DemoClock.standard : SystemClock()
            selectedMonth = now
            selectedDate = now
            persistenceIssue = "日時の設定を保存できませんでした。もう一度お試しください。"
        }
    }

    func startEverydayCalendar() async {
        await resetLocalCalendar(demo: false)
    }

    func resetDemo() async {
        resetChat()
        await resetLocalCalendar(demo: true)
    }

    private func resetLocalCalendar(demo: Bool) async {
        do {
            try context.delete(model: CalendarItemEntity.self)
            try context.delete(model: MarginGoalEntity.self)
            try context.delete(model: AdjustmentEntity.self)
            try context.delete(model: PendingInvitationEntity.self)
            try context.delete(model: LoadRuleEntity.self)
            try context.delete(model: BaseRuleEntity.self)
            settingsEntity?.sleepWakeMinute = nil
            settingsEntity?.sleepBedtimeMinute = nil
            try clearWorkDayOverrides()
            settingsEntity?.excludeHolidaysFromWorkDays = true
            excludeHolidaysFromWorkDays = true
            try context.delete(model: ImportantPersonEntity.self)
            try context.delete(model: ConversationCaseEntity.self)
            try context.delete(model: RebalanceProposalEntity.self)
            resetSelfTimeLog()
            settingsEntity?.trendSuggestionsEnabled = nil
            trendSuggestionsEnabled = true
            settingsEntity?.onboardingCompleted = false
            settingsEntity?.themeRaw = AppThemeKind.softMinimal.rawValue
            settingsEntity?.colorStyleRaw = nil
            settingsEntity?.marginComfortRaw = MarginComfortLevel.standard.rawValue
            settingsEntity?.marginNudgeThresholdRaw = MarginNudgeThreshold.standard.rawValue
            settingsEntity?.weekStartRaw = WeekStartDay.monday.rawValue
            settingsEntity?.whitespaceMeterDirectionRaw = nil
            settingsEntity?.deviceHolidaysEnabled = false
            settingsEntity?.demoModeEnabled = demo
            settingsEntity?.notificationsEnabled = false
            try context.save()
            demoModeEnabled = demo
            notificationsEnabled = false
            deviceCalendarService.enabled = false
            clock = demo ? DemoClock.standard : SystemClock()
            selectedMonth = now
            selectedDate = now
            undoEntry = nil
            clearAllDrafts()
            onboardingCompleted = false
            theme = .softMinimal
            colorStyle = .blue
            marginComfortLevel = .standard
            marginNudgeThreshold = .standard
            weekStartDay = .monday
            whitespaceMeterDirection = .remaining
            sleepSchedule = .standard
            showsPublicHolidays = false
            calendarDisplayOptions = CalendarDisplayOptions()
            activeSchedulingDraft = nil
            pinnedContext = nil
            pendingInterpretation = nil
            pendingChangePreview = nil
            pendingEventCreationPreview = nil
            activeDeclineDraft = nil
            activeConversationCaseID = nil
            activeClarification = nil
            activeRebalanceProposal = nil
            isRebalanceProposalPresented = false
            if demo { try DemoSeeder.seedBaseline(in: context, clock: DemoClock.standard) }
            try refresh()
            await reconcileReminders()
            toast = demo ? "サンプル状態に戻しました" : "あなたのカレンダーを始めましょう"
        } catch {
            context.rollback()
            try? refresh()
            persistenceIssue = "リセットを完了できませんでした。保存状態を確認して、もう一度お試しください。"
        }
    }
}
