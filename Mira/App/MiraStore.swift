import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class MiraStore {
    enum ImpactResolution {
        case relocate
        case exception
    }

    let container: ModelContainer
    let context: ModelContext
    var scheduler: SchedulerEngine { SchedulerEngine(workDays: workDayResolver) }
    let loadEngine = LoadEngine()
    let protectionEngine = ProtectionEngine()
    let assistantEngine = AssistantEngine()
    let classifier: any EventSemanticClassifying
    let conversationInterpreter: any ConversationInterpreting
    let declineGenerator: any DeclineDraftGenerating
    let caseSearchEngine = CaseSearchEngine()
    var schedulingRecommendationEngine: SchedulingRecommendationEngine { SchedulingRecommendationEngine(workDays: workDayResolver) }
    let marginRecommendationEngine = MarginRecommendationEngine()
    let rebalanceEngine = RebalanceEngine()
    let deviceCalendarService = DeviceCalendarService()
    let draftStorage: DraftStorage

    private(set) var isReady = false
    private(set) var items: [CalendarItemSnapshot] = []
    private(set) var goals: [MarginGoalSnapshot] = []
    private(set) var adjustments: [AdjustmentEntity] = []
    private(set) var pendingInvitations: [PendingInvitationEntity] = []
    private(set) var importantPeople: [ImportantPersonEntity] = []
    private(set) var conversationCases: [ConversationCaseEntity] = []
    private(set) var rebalanceProposalEntities: [RebalanceProposalEntity] = []
    private(set) var aiStatus = "確認中"
    var isInterpretingConversation = false
    var chatMessages: [ChatMessage] = []
    var colorLabels: [EventColorTag: String] = [:]
    var colorProfile: ColorProfile = .standard
    var account: MiraAccount?
    var isChatResponding = false
    @ObservationIgnored var chatAgent: (any MiraChatAgent)?
    @ObservationIgnored var chatHistoryRestored = false
    var selfTimeLog = SelfTimeLog()
    var hasUnreadMiraSuggestion = false
    /// Chat cards carry their own undo, so floating banners stay out of the way there.
    var isChatVisible = false
    var trendSuggestionsEnabled = true
    @ObservationIgnored var selfTimeLogLoaded = false
    @ObservationIgnored var lastWidgetSignature: Int?

    var selectedMonth: Date {
        didSet {
            selectRebalanceProposalForDisplayedMonth()
            if isReady { updateMarginRecommendation(for: selectedMonth) }
        }
    }
    var selectedDate: Date
    var theme: AppThemeKind = .softMinimal
    var colorStyle: AppColorStyle = .blue
    var onboardingCompleted = false
    var assistantEnabled = true
    var characterNotificationsEnabled = true
    var notificationsEnabled = false
    var demoModeEnabled = true
    var marginComfortLevel: MarginComfortLevel = .standard
    var marginNudgeThreshold: MarginNudgeThreshold = .standard
    var weekStartDay: WeekStartDay = .monday
    var whitespaceMeterDirection: WhitespaceMeterDirection = .remaining
    var calendarDisplayOptions = CalendarDisplayOptions.load(from: .standard) {
        didSet { calendarDisplayOptions.save(to: .standard) }
    }
    var showsPublicHolidays = false
    var excludeHolidaysFromWorkDays = true
    var workDayOverrides: [Date: Bool] = [:]
    var presentedAddSheet = false
    var toast: String?
    var calendarSyncStatus: String?
    var isSyncingCalendar = false
    var persistenceIssue: String?
    var undoEntry: CalendarUndoEntry?
    /// Plans that lost a held date to the most recently added event.
    var recentlyDisplacedTitles: [String] = []
    var isEmergencyStorage = false
    var savedDrafts: [SavedMiraDraft] = []
    var presentedEventForm: ManualEventDraft?
    var isRestoringDrafts = false
    var draftPersistenceIssue: String?
    var quickInputText = "" {
        didSet { if quickInputText != oldValue { persistDraftArchive() } }
    }
    var onboardingDraft: OnboardingDraft? {
        didSet { persistDraftArchive() }
    }

    var activeSchedulingDraft: SchedulingDraft? {
        didSet { if let activeSchedulingDraft { saveDraft(.scheduling(activeSchedulingDraft, activeSchedulingIntent)) } }
    }
    var activeSchedulingIntent: ConversationIntent = .findDates {
        didSet { if let activeSchedulingDraft { saveDraft(.scheduling(activeSchedulingDraft, activeSchedulingIntent)) } }
    }
    var pinnedContext: ContextSearchResult? {
        didSet { persistDraftArchive() }
    }
    var pendingInterpretation: ConversationInterpretation? {
        didSet { if let activeClarification { saveDraft(.clarification(activeClarification, pendingInterpretation)) } }
    }
    var pendingChangePreview: ChangePreview? {
        didSet { if let pendingChangePreview { saveDraft(.change(pendingChangePreview)) } }
    }
    var pendingEventCreationPreview: EventCreationPreview? {
        didSet { if let pendingEventCreationPreview { saveDraft(.eventPreview(pendingEventCreationPreview)) } }
    }
    var activeDeclineDraft: DeclineDraft? {
        didSet { if let activeDeclineDraft { saveDraft(.decline(activeDeclineDraft)) } }
    }
    var activeConversationCaseID: UUID?
    var capturedInvitationID: UUID?
    /// Set while a presented sheet shows the decline draft itself, so the root
    /// coordinator does not present a second copy and tear down that sheet.
    var hostsDeclineDraftLocally = false
    var activeClarification: ConversationClarification? {
        didSet { if let activeClarification { saveDraft(.clarification(activeClarification, pendingInterpretation)) } }
    }
    var currentMarginRecommendation: MarginRecommendation?
    var activeRebalanceProposal: RebalanceProposal?
    var isRebalanceProposalPresented = false

    var settingsEntity: AppSettingsEntity?
    var clock: any MiraClock

    init(
        container: ModelContainer,
        classifier: any EventSemanticClassifying = HybridSemanticClassifier(),
        conversationInterpreter: any ConversationInterpreting = HybridConversationInterpreter(),
        declineGenerator: any DeclineDraftGenerating = HybridDeclineDraftGenerator(),
        draftStorage: DraftStorage? = nil,
        isEmergencyStorage: Bool = false
    ) {
        self.container = container
        self.context = ModelContext(container)
        self.classifier = classifier
        self.conversationInterpreter = conversationInterpreter
        self.declineGenerator = declineGenerator
        self.draftStorage = draftStorage ?? (container.configurations.allSatisfy { $0.isStoredInMemoryOnly } ? DraftStorage() : DraftStorage.standard())
        self.isEmergencyStorage = isEmergencyStorage
        self.clock = DemoClock.standard
        self.selectedMonth = DemoClock.standard.now
        self.selectedDate = DemoClock.standard.now
    }

    var now: Date { clock.now }

    var sleepSchedule = SleepSchedule.standard

    var currentMonthGoals: [MarginGoalSnapshot] {
        let key = MonthKey(date: selectedMonth)
        return goals.filter { $0.year == key.year && $0.month == key.month }
            .sorted { $0.priority > $1.priority }
    }

    var currentMonthNudge: WhitespaceGoalNudge? {
        guard marginNudgeThreshold != .off else { return nil }
        return WhitespaceGoalNudgeEvaluator(workDays: workDayResolver, sleepSchedule: sleepSchedule).evaluate(
            month: selectedMonth,
            now: now,
            items: items,
            goals: currentMonthGoals,
            importantPeople: importantPeople.compactMap { person in
                guard !person.isArchived, person.targetEnabled, let target = person.monthlyTarget else { return nil }
                return (name: person.name, monthlyTarget: target)
            },
            baseRules: fetchBaseRules(),
            threshold: marginNudgeThreshold
        )
    }

    var selectedDayItems: [CalendarItemSnapshot] {
        items.filter { $0.overlapsDay(selectedDate) }
            .sorted { $0.startDate < $1.startDate }
    }

    var currentAssistantMessage: AssistantMessage {
        if hasUnreadMiraSuggestion {
            return AssistantMessage(
                title: theme.isCat ? "来週の自分の時間、提案があります" : "来週の自分の時間の提案があります",
                body: "トークで確認して、置くかどうか決めてね。",
                mood: .thinking,
                severity: 2,
                actionTitle: "提案を見る"
            )
        }
        if let proposal = activeRebalanceProposal,
           Calendar.mira.isDate(proposal.month, equalTo: selectedMonth, toGranularity: .month) {
            return AssistantMessage(
                title: "今月の余白を組み直せます",
                body: proposal.summary,
                mood: .thinking,
                severity: 2,
                actionTitle: "完成案を見る"
            )
        }
        return assistantEngine.message(
            theme: theme,
            month: selectedMonth,
            goals: currentMonthGoals,
            items: items
        )
    }

    func bootstrap() async {
        do {
            var descriptor = FetchDescriptor<AppSettingsEntity>()
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                settingsEntity = existing
            } else {
                let settings = AppSettingsEntity()
                context.insert(settings)
                settingsEntity = settings
                try context.save()
            }

            if ProcessInfo.processInfo.arguments.contains("-reset-demo") {
                try resetPersistentTestState()
                settingsEntity?.demoModeEnabled = true
                if ProcessInfo.processInfo.arguments.contains("-seed-home-nudge") {
                    try DemoSeeder.seedDefaultGoals(in: context, month: DemoClock.standard.now, targets: [.rest: 6], calendar: .mira)
                    settingsEntity?.onboardingCompleted = true
                }
                try context.save()
            }

            applySettings()
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-ui-theme"),
               arguments.indices.contains(index + 1),
               let forcedTheme = AppThemeKind(rawValue: arguments[index + 1]) {
                theme = forcedTheme
            }
            loadColorPreferences()
            Task { await refreshMiraAccount() }
            clock = demoModeEnabled ? DemoClock.standard : SystemClock()
            selectedMonth = clock.now
            selectedDate = clock.now
            if demoModeEnabled { try DemoSeeder.seedBaseline(in: context, clock: clock) }
            try normalizeLegacyMarginKinds()
            try refresh()
            if ProcessInfo.processInfo.arguments.contains("-friend-share-test"), importantPeople.isEmpty {
                addImportantPerson(name: "はる", monthlyTarget: nil)
            }
            // Previous versions allowed a connected calendar to remain on the demo clock.
            if deviceCalendarService.enabled && deviceCalendarService.hasAccess,
               !UserDefaults.standard.bool(forKey: "mira.calendar.everydayClockMigrated") {
                if demoModeEnabled { await setDemoModeEnabled(false) }
                UserDefaults.standard.set(true, forKey: "mira.calendar.everydayClockMigrated")
            }
            aiStatus = await classifier.availabilityDescription
            updateMarginRecommendation(for: selectedMonth)
            recalculateBalance(for: selectedMonth)
            loadDrafts()
            await refreshDeviceCalendar()
            await reconcileReminders()
            await refreshProactiveSelfTimeSuggestion()
            isReady = true
        } catch {
            context.rollback()
            isEmergencyStorage = true
            isReady = true
        }
    }

    func refresh() throws {
        loadMarginNudgeThreshold()
        items = try context.fetch(FetchDescriptor<CalendarItemEntity>()).map(\.snapshot)
            .sorted { $0.startDate < $1.startDate }
        goals = try context.fetch(FetchDescriptor<MarginGoalEntity>()).map(\.snapshot)
        adjustments = try context.fetch(FetchDescriptor<AdjustmentEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        pendingInvitations = try context.fetch(FetchDescriptor<PendingInvitationEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        importantPeople = try context.fetch(FetchDescriptor<ImportantPersonEntity>())
        conversationCases = try context.fetch(FetchDescriptor<ConversationCaseEntity>(sortBy: [SortDescriptor(\.lastActivityAt, order: .reverse)]))
        rebalanceProposalEntities = try context.fetch(FetchDescriptor<RebalanceProposalEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        selectRebalanceProposalForDisplayedMonth()
        publishWidgetSnapshot()
    }

    func selectRebalanceProposalForDisplayedMonth() {
        activeRebalanceProposal = rebalanceProposalEntities.first {
            !$0.isDismissed && Calendar.mira.isDate($0.month, equalTo: selectedMonth, toGranularity: .month)
        }?.proposal
    }

    /// Collapses the two historical aliases into the single rest category.
    /// Existing rest goals win, so old overlapping targets are not added
    /// together and do not unexpectedly fill the calendar.
    private func normalizeLegacyMarginKinds() throws {
        let itemEntities = try context.fetch(FetchDescriptor<CalendarItemEntity>())
        for item in itemEntities {
            guard let kind = item.marginKindRaw.flatMap(MarginKind.init(rawValue:)),
                  kind.isLegacyRestAlias else { continue }
            item.marginKindRaw = MarginKind.rest.rawValue
            item.title = MarginKind.rest.title
            item.updatedAt = .now
        }

        let goalEntities = try context.fetch(FetchDescriptor<MarginGoalEntity>())
        let affected = goalEntities.filter {
            guard let kind = MarginKind(rawValue: $0.kindRaw) else { return false }
            return kind == .rest || kind.isLegacyRestAlias
        }
        let grouped = Dictionary(grouping: affected) {
            MonthKey(year: $0.year, month: $0.month)
        }

        for goalsInMonth in grouped.values {
            let legacy = goalsInMonth.filter {
                MarginKind(rawValue: $0.kindRaw)?.isLegacyRestAlias == true
            }
            guard !legacy.isEmpty else { continue }

            if let restGoal = goalsInMonth.first(where: { $0.kindRaw == MarginKind.rest.rawValue }) {
                restGoal.durationHours = MarginKind.rest.defaultDurationHours
                restGoal.priority = MarginKind.rest.defaultPriority
                legacy.forEach { context.delete($0) }
            } else if let keeper = legacy.max(by: { $0.targetCount < $1.targetCount }) {
                keeper.kindRaw = MarginKind.rest.rawValue
                keeper.durationHours = MarginKind.rest.defaultDurationHours
                keeper.priority = MarginKind.rest.defaultPriority
                legacy.filter { $0.id != keeper.id }.forEach { context.delete($0) }
            }
        }

        if context.hasChanges {
            try context.save()
        }
    }

    private func resetPersistentTestState() throws {
        clearAllDrafts()
        resetChat()
        resetColorPreferences()
        try context.delete(model: CalendarItemEntity.self)
        try context.delete(model: MarginGoalEntity.self)
        try context.delete(model: BaseRuleEntity.self)
        settingsEntity?.sleepWakeMinute = nil
        settingsEntity?.sleepBedtimeMinute = nil
        try clearWorkDayOverrides()
        settingsEntity?.excludeHolidaysFromWorkDays = true
        excludeHolidaysFromWorkDays = true
        try context.delete(model: AdjustmentEntity.self)
        try context.delete(model: PendingInvitationEntity.self)
        try context.delete(model: LoadRuleEntity.self)
        try context.delete(model: ImportantPersonEntity.self)
        try context.delete(model: ConversationCaseEntity.self)
        try context.delete(model: RebalanceProposalEntity.self)
        resetSelfTimeLog()
        settingsEntity?.trendSuggestionsEnabled = nil
        trendSuggestionsEnabled = true
        settingsEntity?.onboardingCompleted = false
        settingsEntity?.themeRaw = AppThemeKind.softMinimal.rawValue
        settingsEntity?.colorStyleRaw = nil
        colorStyle = .blue
        settingsEntity?.marginComfortRaw = MarginComfortLevel.standard.rawValue
        settingsEntity?.marginNudgeThresholdRaw = MarginNudgeThreshold.standard.rawValue
        settingsEntity?.weekStartRaw = WeekStartDay.monday.rawValue
        settingsEntity?.whitespaceMeterDirectionRaw = nil
        settingsEntity?.deviceHolidaysEnabled = false
        settingsEntity?.updatedAt = .now
        try context.save()
        calendarDisplayOptions = CalendarDisplayOptions()
    }
}
