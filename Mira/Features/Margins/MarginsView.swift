import SwiftUI

struct MarginsView: View {
    @Environment(MiraStore.self) private var store
    let palette: MiraThemePalette

    @State private var selectedGoal: MarginGoalSnapshot?
    @State private var showBaseRulesEditor = false
    @State private var showRebalanceSheet = false
    @State private var showCustomGoalEditor = false

    var body: some View {
        ScrollView {
            VStack(spacing: MiraSpacing.lg) {
                monthPicker
                if store.currentMonthHasTentativeGoals {
                    tentativePlanCard
                }
                overviewCard
                automaticPlanCard
                goalsSection
                WeeklyReviewCard(palette: palette)
                baseRulesCard
                futureMonthCard
            }
            .padding(.horizontal, MiraSpacing.lg)
            .padding(.top, MiraSpacing.sm)
            .padding(.bottom, MiraSpacing.md)
        }
        .scrollBounceBehavior(.basedOnSize)
        .miraScreenBackground(palette)
        .navigationTitle("マイ余白")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.presentedEventForm = ManualEventDraft(date: store.selectedDate, isMargin: true)
                } label: {
                    Image(systemName: "plus")
                        .font(palette.isCatSkin ? .body.weight(.semibold) : .body)
                        .foregroundStyle(palette.isCatSkin ? palette.onAccent : palette.accent)
                        .frame(width: 44, height: 44)
                        .background {
                            if palette.isCatSkin {
                                Circle().fill(palette.actionGradient)
                            }
                        }
                }
                .accessibilityLabel("余白を追加")
            }
        }
        .sheet(item: $selectedGoal) { goal in
            GoalEditorSheet(goal: goal, palette: palette)
        }
        .sheet(isPresented: $showCustomGoalEditor) {
            GoalEditorSheet(month: store.selectedMonth, palette: palette)
        }
        .sheet(isPresented: $showBaseRulesEditor) {
            BaseRulesEditorSheet(initialRules: store.fetchBaseRules(), sleepSchedule: store.sleepSchedule, palette: palette)
        }
        .sheet(isPresented: $showRebalanceSheet) {
            RebalanceProposalSheet(palette: palette)
        }
        .task(id: MonthKey(date: store.selectedMonth)) {
            await store.refreshDeviceCalendar(around: store.selectedMonth)
            store.updateMarginRecommendation(for: store.selectedMonth)
            store.recalculateBalance(for: store.selectedMonth)
        }
    }

    private var monthPicker: some View {
        HStack {
            Button {
                changeMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
                    .background {
                        Circle().fill(palette.surface)
                    }
            }
            .accessibilityLabel("前の月")

            Spacer()
            VStack(spacing: 2) {
                Text(store.selectedMonth.japaneseMonthTitle)
                    .font(.title2.bold())
                    .foregroundStyle(palette.primaryText)
                Text("この月に残したい時間")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()

            Button {
                changeMonth(by: 1)
                store.ensurePlan(for: store.selectedMonth)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 44, height: 44)
                    .background {
                        Circle().fill(palette.surface)
                    }
            }
            .accessibilityLabel("次の月")
        }
        .foregroundStyle(palette.accent)
    }

    private var tentativePlanCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            Label("仮の余白", systemImage: "calendar.badge.clock")
                .font(.headline)
                .foregroundStyle(palette.accent)
            Text("前の月の目標を引き継いでいます。この月に合うか見直してから確定できます。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                store.confirmMarginPlan(for: store.selectedMonth)
            } label: {
                Label("この月の目標を確定", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(palette.accent)
        }
        .miraCard(palette)
    }

    private var overviewCard: some View {
        HStack(spacing: MiraSpacing.md) {
            if store.theme.isCat {
                MiraCatView(mood: overallMood, size: 72)
            } else {
                Image(systemName: "leaf.circle.fill")
                    .font(.system(size: 50))
                    .foregroundStyle(palette.accent)
                    .frame(width: 72)
            }

            VStack(alignment: .leading, spacing: MiraSpacing.xs) {
                Text(overallTitle)
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text(overallMessage)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button(store.activeRebalanceProposal == nil ? "おすすめ配置を更新" : "完成した組み直し案を見る") {
                    if store.activeRebalanceProposal != nil {
                        showRebalanceSheet = true
                    } else {
                        store.autoPlaceMargins(for: store.selectedMonth)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minHeight: 44)
                .padding(.horizontal, MiraSpacing.sm)
                .background {
                    Capsule().fill(palette.accentSoft)
                }
            }
            Spacer(minLength: 0)
        }
        .background(alignment: .bottomTrailing) {
            if palette.isCatSkin {
                MiraBotanicalAccent(palette: palette)
                    .frame(width: 66, height: 88)
                    .opacity(0.35)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .miraCard(palette)
    }

    private var automaticPlanCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            HStack {
                Label("Miraにおまかせ", systemImage: "sparkles.rectangle.stack.fill")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Text(store.marginComfortLevel.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accent)
            }

            Text("決まっている予定の負荷から、必要な休息や自分のための時間を自動計算します。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)

            HStack(spacing: 7) {
                ForEach(MarginComfortLevel.allCases) { level in
                    Button {
                        store.setMarginComfortLevel(level, applyRecommendation: false)
                    } label: {
                        Text(level.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(store.marginComfortLevel == level ? palette.onAccent : palette.primaryText)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(store.marginComfortLevel == level ? palette.accent : palette.elevatedSurface, in: Capsule())
                    }
                    .buttonStyle(MiraPressStyle())
                }
            }

            if let recommendation = store.currentMarginRecommendation {
                HStack(spacing: MiraSpacing.md) {
                    recommendationMetric(.rest, recommendation: recommendation)
                    recommendationMetric(.reading, recommendation: recommendation)
                    recommendationMetric(.personalProject, recommendation: recommendation)
                }
                ForEach(recommendation.reasons.prefix(2), id: \.self) { reason in
                    Text("・\(reason)")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Button {
                store.applyCurrentMarginRecommendation()
            } label: {
                Label("このおすすめで目標を更新", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small))
            }
            .foregroundStyle(palette.accent)
            .buttonStyle(MiraPressStyle())
        }
        .miraCard(palette)
    }

    private func recommendationMetric(_ kind: MarginKind, recommendation: MarginRecommendation) -> some View {
        VStack(spacing: 3) {
            Image(systemName: kind.symbolName)
                .foregroundStyle(palette.accent)
            Text("\(recommendation.targets[kind, default: 0])")
                .font(.headline.monospacedDigit())
            Text(shortTitle(kind))
                .font(.caption2)
                .foregroundStyle(palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            HStack {
                Text("今月の目標")
                    .font(.title3.bold())
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Text("優先度順")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            ForEach(store.currentMonthGoals) { goal in
                Button {
                    selectedGoal = goal
                } label: {
                    GoalRow(goal: goal, palette: palette)
                }
                .buttonStyle(MiraPressStyle())
            }
            Button { showCustomGoalEditor = true } label: {
                Label("オリジナルの目標を追加", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(palette.accent)
        }
    }

    private var baseRulesCard: some View {
        Button {
            showBaseRulesEditor = true
        } label: {
            HStack(alignment: .top, spacing: MiraSpacing.sm) {
                Image(systemName: "clock.fill")
                    .font(.title3)
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
                    .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("普段は予定を置かない時間")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text(baseRulesSummary)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("タップして睡眠・曜日ごとの時間を変更")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(palette.secondaryText)
                    .padding(.top, 14)
                    .accessibilityHidden(true)
            }
            .miraCard(palette)
        }
        .buttonStyle(MiraPressStyle())
        .accessibilityLabel("普段は予定を置かない時間。\(baseRulesSummary)")
        .accessibilityHint("睡眠と曜日ごとの時間を編集")
    }

    private var futureMonthCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            Label("未来の自分も守る", systemImage: "calendar.badge.clock")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            Text("予定を1件でも入れた月は、自動で余白管理の対象になります。急いでいるときは前月設定を仮コピーできます。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
            HStack {
                ForEach(1...3, id: \.self) { offset in
                    let month = store.now.addingMonths(offset)
                    Button(month.formatted(Date.FormatStyle.mira.month(.abbreviated))) {
                        store.selectedMonth = month
                        store.selectedDate = MonthKey(date: month).firstDay
                        store.ensurePlan(for: month)
                        store.updateMarginRecommendation(for: month)
                        store.recalculateBalance(for: month)
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.accent)
                    .frame(minHeight: 44)
                }
            }
        }
        .miraCard(palette)
    }

    private var baseRulesSummary: String {
        let rules = store.fetchBaseRules()
        guard !rules.isEmpty else {
            return "曜日ごとの設定なし"
        }

        let weekdays = Set(rules.map(\.weekday))
        let standardWeekdays = Set(2...6)
        let standardHours = rules.allSatisfy { $0.startMinute == 9 * 60 && $0.endMinute == 18 * 60 }
        if weekdays == standardWeekdays && standardHours {
            return "月〜金 9:00–18:00。余白や候補日はこの時間を避けます。"
        }

        let sorted = AvailabilityRuleDraft.orderedWeekdays.compactMap { weekday in
            rules.first(where: { $0.weekday == weekday })
        }
        let details = sorted.prefix(4).map { rule in
            "\(weekdayTitle(rule.weekday)) \(timeText(rule.startMinute))–\(timeText(rule.endMinute))"
        }
        let remaining = max(0, sorted.count - details.count)
        return details.joined(separator: "・") + (remaining > 0 ? "・ほか\(remaining)日" : "")
    }

    private func changeMonth(by offset: Int) {
        store.selectedMonth = store.selectedMonth.addingMonths(offset)
        store.selectedDate = MonthKey(date: store.selectedMonth).firstDay
        store.updateMarginRecommendation(for: store.selectedMonth)
        store.recalculateBalance(for: store.selectedMonth)
    }

    private func shortTitle(_ kind: MarginKind) -> String {
        switch kind {
        case .rest: "休息"
        case .freeEvening: "自由な夜"
        case .solo: "一人時間"
        default: kind.title
        }
    }

    private func weekdayTitle(_ weekday: Int) -> String {
        switch weekday {
        case 1: "日"
        case 2: "月"
        case 3: "火"
        case 4: "水"
        case 5: "木"
        case 6: "金"
        case 7: "土"
        default: "?"
        }
    }

    private func timeText(_ minute: Int) -> String {
        String(format: "%d:%02d", minute / 60, minute % 60)
    }

    private var overallMood: CatMood {
        let deficits = store.currentMonthGoals.filter { store.progress(for: $0).current < store.progress(for: $0).target }
        return deficits.isEmpty ? .relaxed : (deficits.count >= 3 ? .thinking : .idle)
    }

    private var overallTitle: String {
        let deficits = store.currentMonthGoals.filter { store.progress(for: $0).current < store.progress(for: $0).target }
        if deficits.isEmpty { return store.theme.isCat ? "ちゃんと守れています" : "目標を満たしています" }
        return store.theme.isCat ? "あと少し整えられます" : "まだ置ける余白があります"
    }

    private var overallMessage: String {
        let missing = store.currentMonthGoals.compactMap { goal -> String? in
            let progress = store.progress(for: goal)
            let difference = max(0, progress.target - progress.current)
            return difference > 0 ? "\(goal.kind.title) \(difference)回" : nil
        }
        if missing.isEmpty { return "予定と自分の時間の両方に、居場所があります。" }
        return "不足：" + missing.prefix(3).joined(separator: "・")
    }
}

private struct GoalRow: View {
    @Environment(MiraStore.self) private var store
    let goal: MarginGoalSnapshot
    let palette: MiraThemePalette

    var body: some View {
        let progress = store.progress(for: goal)
        HStack(spacing: MiraSpacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: MiraRadius.small, style: .continuous)
                    .fill(goalColor)
                    .frame(width: 48, height: 48)
                Image(systemName: goal.kind.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.title)
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text("1回 \(goal.durationDescription)")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                HStack(spacing: 6) {
                    ProgressView(value: Double(min(progress.current, progress.target)), total: Double(max(progress.target, 1)))
                        .tint(palette.accent)
                    Text("\(progress.current)/\(progress.target)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(palette.secondaryText)
                .accessibilityHidden(true)
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityHint("目標回数と所要時間を編集")
    }

    private var goalColor: Color {
        switch goal.kind {
        case .rest, .freeEvening, .solo: palette.rest
        case .reading: palette.reading
        case .importantPeople: palette.important
        default: palette.accentSoft
        }
    }
}

private struct GoalEditorSheet: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let goal: MarginGoalSnapshot?
    let month: Date
    let palette: MiraThemePalette

    @State private var target: Int
    @State private var title: String
    @State private var minutes: Int

    init(goal: MarginGoalSnapshot, palette: MiraThemePalette) {
        self.goal = goal
        self.month = MonthKey(year: goal.year, month: goal.month).firstDay
        self.palette = palette
        _target = State(initialValue: goal.targetCount)
        _title = State(initialValue: goal.title)
        _minutes = State(initialValue: goal.effectiveDurationMinutes)
    }

    init(month: Date, palette: MiraThemePalette) {
        self.goal = nil
        self.month = month
        self.palette = palette
        _target = State(initialValue: 1)
        _title = State(initialValue: "")
        _minutes = State(initialValue: 60)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: MiraSpacing.md) {
                        Image(systemName: (goal?.kind ?? .custom).symbolName)
                            .font(.system(size: 30))
                            .foregroundStyle(palette.accent)
                            .frame(width: 52, height: 52)
                            .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(goal?.title ?? "自分のための目標")
                                .font(.headline)
                            Text("最初は大きめに確保し、必要なときだけ動かします。")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                }
                .listRowBackground(palette.surface)

                if goal == nil || goal?.kind == .custom {
                    Section("目標の名前") {
                        TextField("例：ギターの練習", text: $title)
                            .accessibilityIdentifier("customGoalTitle")
                    }
                    .listRowBackground(palette.surface)
                }

                Section("1回の所要時間") {
                    Picker("時間", selection: $minutes) {
                        ForEach(Array(stride(from: 30, through: 24 * 60, by: 30)), id: \.self) { value in
                            Text(value % 60 == 0 ? "\(value / 60)時間" : (value < 60 ? "30分" : "\(value / 60)時間30分")).tag(value)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("これから置く余白に使います。配置済みの枠は、カレンダーの詳細から1枠ずつ変更できます。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                .listRowBackground(palette.surface)

                Section("この月にほしい回数") {
                    Stepper("\(target)回", value: $target, in: 0...20)
                }
                .listRowBackground(palette.surface)

                Section {
                    Text("0回にすると、この月だけ目標から外れます。翌月の設定はそのまま残ります。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                .listRowBackground(palette.surface)
            }
            .scrollContentBackground(.hidden)
            .miraFormStyle(palette)
            .miraScreenBackground(palette)
            .navigationTitle(goal == nil ? "目標を追加" : "余白目標")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let goal {
                            store.updateGoal(goal, target: target, durationMinutes: minutes, title: title)
                            dismiss()
                        } else if store.addCustomGoal(title: title, target: target, durationMinutes: minutes, month: month) {
                            dismiss()
                        }
                    }
                    .disabled((goal == nil || goal?.kind == .custom) && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tint(palette.accent)
    }
}
