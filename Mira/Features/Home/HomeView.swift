import SwiftUI
import UIKit

private struct MonthHeaderPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onEnded: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        onEnded(recognizer.translation(in: nil))
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let scrollView = otherGestureRecognizer.view as? UIScrollView else { return false }
            return otherGestureRecognizer === scrollView.panGestureRecognizer
        }
    }
}

struct HomeView: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let palette: MiraThemePalette
    var onOpenSettings: () -> Void = {}

    @State private var selectedItem: CalendarItemSnapshot?
    @State private var selectedTentative: CalendarTentativeEntry?
    @State private var selectedDayDestination: DayTimelineDestination?
    @State private var openedDate: Date?
    @State private var showSavedDrafts = false
    @State private var draftToResume: UUID?
    @State private var isFriendView = false
    @State private var friendShareImage: Image?
    @State private var renderedFriendSignature: Int?
    @State private var friendRecipientID: UUID?
    @State private var showFriendImagePreview = false
    @State private var dayPanelHeight: CGFloat = 0
    @State private var showWhitespaceExplanation = false
    @State private var showGoalDetails = false
    @State private var suggestedDay: Date?
    @State private var topFadeAmount: CGFloat = 0
    @State private var calendarPosition = ScrollPosition(edge: .top)
    @State private var concept = HomeConcept.launchSelection
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private let scrollFadeHeight = MiraLayout.Home.scrollFadeHeight

    private var supportsConcepts: Bool {
        !isFriendView && verticalSizeClass != .compact && !dynamicTypeSize.isAccessibilitySize
    }

    private var activeConcept: HomeConcept? {
        guard supportsConcepts else { return nil }
        if let concept { return concept }
        return store.calendarDisplayOptions.agendaPresentation == .pinned ? .standard : nil
    }

    private var friendRecipient: ImportantPersonEntity? {
        store.importantPeople.first { $0.id == friendRecipientID }
    }

    private var friendLevel: FriendShareLevel {
        friendRecipient.map { store.friendShareLevel(for: $0) } ?? .freeOnly
    }

    private var agendaDate: Date? {
        guard !isFriendView else { return nil }
        return store.calendarDisplayOptions.agendaPresentation == .always ? store.selectedDate : openedDate
    }

    var body: some View {
        let nudge = isFriendView ? nil : store.currentMonthNudge
        Group {
            if let activeConcept {
                conceptHome(activeConcept)
            } else {
                overlayHome
            }
        }
        .miraScreenBackground(palette)
        .sheet(isPresented: $showWhitespaceExplanation) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: MiraSpacing.lg) {
                        Label("自分に戻れる時間を、ひと目で。", systemImage: "circle.dotted")
                            .font(.title2.weight(.semibold))
                        Text(store.whitespaceMeterDirection.explanation)
                        Text("重なる予定は一度だけ数えます。休息や読書などの余白、予定前後のゆとり、誕生日、終日メモは減らしません。時間を使わない予定は、詳細の「時間を使う予定」をオフにできます。")
                        Text("今月の合計は、過去の日も含むひと月全体の余白です。起きる時間と寝る時間は「基本時間」で変更できます。")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(MiraSpacing.lg)
                }
                .miraScreenBackground(palette)
                .navigationTitle("余白メーターについて")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { showWhitespaceExplanation = false }
                } }
            }
            .tint(palette.accent)
        }
        .fullScreenCover(isPresented: $showFriendImagePreview) {
            if let friendShareImage {
                FriendShareImagePreview(image: friendShareImage)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(activeConcept == nil ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                friendViewButton
            }
            ToolbarItem(placement: .topBarTrailing) {
                addMenu
            }
            if !isFriendView {
                ToolbarItem(placement: .topBarTrailing) {
                    settingsButton
                }
                ToolbarItem(placement: .principal) {
                    goalMeter(nudge: nudge)
                }
            }
        }
        .sheet(isPresented: $showGoalDetails, onDismiss: openSuggestedDay) {
            HomeGoalNudgeDetailSheet(
                month: store.selectedMonth, nudge: nudge, statuses: monthGoalStatuses, palette: palette
            ) { interval in
                suggestedDay = interval.start
                showGoalDetails = false
            }
        }
        .sheet(item: $selectedItem) { item in
            EventDetailSheet(item: item, palette: palette)
        }
        .calendarTentativeDetail($selectedTentative, palette: palette)
        .sheet(isPresented: $showSavedDrafts, onDismiss: {
            if let id = draftToResume {
                draftToResume = nil
                store.resumeSavedDraft(id: id)
            }
        }) {
            SavedDraftsSheet(palette: palette) { draftToResume = $0 }
        }
        .navigationDestination(item: $selectedDayDestination) { destination in
            DayTimelineView(date: destination.date, palette: palette)
        }
        .onChange(of: store.selectedMonth) { _, month in
            if let date = openedDate, !Calendar.mira.isDate(date, equalTo: month, toGranularity: .month) {
                openedDate = nil
            }
        }
        .onChange(of: activeConcept) { _, _ in openedDate = nil }
        .onChange(of: isFriendView) { _, _ in openedDate = nil }
        .onChange(of: friendRecipientID) { _, _ in
            if isFriendView { openedDate = nil }
        }
        .onChange(of: friendLevel) { _, _ in
            if isFriendView { openedDate = nil }
        }
        .task(id: MonthKey(date: store.selectedMonth)) {
            await store.refreshDeviceCalendar(around: store.selectedMonth)
        }
    }

    private var overlayHome: some View {
        GeometryReader { viewport in
            calendarScroll
                .overlay(alignment: .bottom) {
                    if let date = agendaDate {
                        dayPanel(for: date)
                            .frame(maxHeight: viewport.size.height * 0.60, alignment: .bottom)
                            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                            .padding(.horizontal, screenInset)
                            .padding(.bottom, MiraSpacing.xs)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dayPanelHeight = $0 }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
        }
    }

    private func conceptHome(_ style: HomeConcept) -> some View {
        let vertical = store.calendarDisplayOptions.pagesVertically
        return VStack(spacing: 0) {
            ConceptMasthead(
                style: style, palette: palette, month: store.selectedMonth,
                vertical: vertical, changeMonth: changeMonth, today: {
                    openDay(store.now)
                    calendarPosition.scrollTo(edge: .top)
                }, standardHeading: { monthHeading }
            ) {
                goalMeter(nudge: store.currentMonthNudge)
                    .padding(.trailing, 6)
                friendViewButton.labelStyle(.iconOnly)
                addMenu
                settingsButton
            }
            .gesture(MonthHeaderPan(isEnabled: vertical) { translation in
                pageMonth(primary: translation.y, secondary: translation.x)
            })
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        monthGrid(height: proxy.size.height)
                        homeSummary
                    }
                }
                .scrollPosition($calendarPosition)
                .onChange(of: store.selectedMonth) { calendarPosition.scrollTo(edge: .top) }
                .accessibilityIdentifier("homeScroll")
            }
            dayPanel(for: store.selectedDate)
        }
        .background {
            if style != .standard { style.paper(palette).ignoresSafeArea() }
        }
    }

    private var homeSummary: some View {
        VStack(spacing: MiraSpacing.lg) {
            whitespaceSummary
            nextStepCard
            progressSummary
        }
        .padding(.horizontal, screenInset)
        .padding(.vertical, MiraSpacing.lg)
        .background { palette.homeSummaryGradient }
    }

    private var calendarScroll: some View {
        let summaryGradient = palette.homeSummaryGradient
        return GeometryReader { _ in
            ScrollView {
                // The calendar leads; everything else is secondary and sits below
                // it, while talking to Mira lives in the tab bar.
                VStack(spacing: 0) {
                    VStack(spacing: MiraSpacing.lg) {
                        monthHeader
                            .padding(.horizontal, screenInset)

                        if isFriendView {
                            friendViewBanner
                                .padding(.horizontal, screenInset)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        monthGrid()
                    }

                    if !isFriendView {
                        homeSummary
                    }
                }
                .padding(.bottom, isFriendView ? MiraSpacing.lg : 0)
                .animation(MiraMotion.selection(reduceMotion: reduceMotion), value: isFriendView)
                .padding(.top, MiraSpacing.xs)
            }
            .contentMargins(
                .bottom,
                (summaryGradient == nil ? MiraLayout.Home.bottomScrollPadding : 0) + (agendaDate == nil ? 0 : dayPanelHeight),
                for: .scrollContent
            )
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let offset = geometry.contentOffset.y + geometry.contentInsets.top
                return min(1, max(0, offset / scrollFadeHeight))
            } action: { _, amount in
                topFadeAmount = amount
            }
            .accessibilityIdentifier("homeScroll")
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.white.opacity(1 - topFadeAmount), .white],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: scrollFadeHeight)
                Color.white
            }
        }
        .padding(.bottom, summaryGradient == nil ? 0 : MiraLayout.Home.bottomScrollPadding + MiraSpacing.xs)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func monthGrid(height: CGFloat? = nil) -> some View {
        MonthCalendarGrid(
            month: store.selectedMonth,
            selectedDate: Binding(
                get: { store.selectedDate },
                set: { store.selectedDate = $0 }
            ),
            items: isFriendView ? store.itemsIncludingHolds : store.items,
            palette: palette,
            concept: activeConcept == .standard ? nil : activeConcept,
            preferredHeight: height,
            weekStartDay: store.weekStartDay,
            whitespaceMeterDirection: store.whitespaceMeterDirection,
            displayOptions: isFriendView ? nil : store.calendarDisplayOptions,
            showsPublicHolidays: store.showsPublicHolidays,
            referenceDate: store.now,
            allowsDragging: !isFriendView,
            privacyMode: isFriendView,
            friendLevel: friendLevel,
            baseRules: store.fetchBaseRules(),
            openedDate: activeConcept == nil ? (agendaDate ?? openedDate) : store.selectedDate,
            workDays: store.workDayResolver,
            sleepSchedule: store.sleepSchedule,
            onMoveItem: { id, date in store.moveItem(id: id, to: date) },
            onSelectDate: openDay,
            onSelectItem: { item in if !isFriendView { selectedItem = item } },
            tentativesByDay: isFriendView ? [:] : store.calendarTentativesByDay,
            onSelectTentative: { selectedTentative = $0 }
        )
        .simultaneousGesture(
            horizontalMonthSwipe,
            isEnabled: !store.calendarDisplayOptions.pagesVertically
        )
    }

    private func dayPanel(for date: Date) -> some View {
        let items = store.items.filter { $0.overlapsDay(date) }.sorted { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            return lhs.startDate < rhs.startDate
        }
        return SelectedDayPanel(
            date: date,
            items: items,
            palette: palette,
            onAdd: { store.presentedEventForm = store.calendarDisplayOptions.newEventDraft(on: date) },
            onClose: store.calendarDisplayOptions.agendaPresentation == .always ? nil : closeDay,
            onOpenTimeline: { selectedDayDestination = DayTimelineDestination(date: date) },
            onSelectItem: { selectedItem = $0 },
            workIntervals: store.workDayResolver.intervals(on: date, rules: store.fetchBaseRules()),
            displayOptions: store.calendarDisplayOptions,
            tentatives: store.calendarTentativesByDay[Calendar.mira.startOfDay(for: date), default: []],
            referenceDate: store.now,
            onSelectTentative: { selectedTentative = $0 },
            concept: activeConcept
        )
    }

    private var monthItems: [CalendarItemSnapshot] {
        let interval = MonthKey(date: store.selectedMonth).interval
        return store.items.filter { $0.startDate < interval.end && $0.endDate > interval.start }
    }

    private var screenInset: CGFloat { MiraLayout.Home.screenInset }

    private var nextStepCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            if let draft = store.savedDrafts.first {
                HStack {
                    Label("続きからで大丈夫", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Button("下書き一覧") { showSavedDrafts = true }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                Text(draft.content.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(draft.content.nextStep)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                Button {
                    store.resumeSavedDraft(id: draft.id)
                } label: {
                    Label("この続きから", systemImage: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                }
                .accessibilityIdentifier("resumeLatestDraft")
            } else if let event = nextEvent {
                Label(event.startDate <= store.now ? "いまの予定" : "次の予定", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
                Button {
                    selectedItem = event
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.title).font(.headline)
                            Text("\(event.startDate.japaneseShortDate) \(event.timeDescription)")
                                .font(.subheadline)
                                .foregroundStyle(palette.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if event.bufferBeforeMinutes > 0 {
                    Text("支度・移動の余裕：\(event.bufferBeforeMinutes)分")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
            } else {
                Label(store.assistantEnabled ? "誘いや思いつきは「Mira」に相談" : "右上の＋から予定や余白を追加できます", systemImage: "leaf")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
            }
            if let margin = nextMargin {
                Text("次の余白：\(margin.startDate.japaneseShortDate) \(margin.title)")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .foregroundStyle(palette.primaryText)
        .tint(palette.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("homeNextStepCard")
        .miraPeekingCatDecoration(palette, theme: store.theme)
    }

    private var nextEvent: CalendarItemSnapshot? {
        store.items.filter { $0.countsAgainstWhitespace && $0.endDate > store.now }
            .min { $0.startDate < $1.startDate }
    }

    private var nextMargin: CalendarItemSnapshot? {
        store.items.filter { $0.kind == .margin && $0.endDate > store.now }
            .min { $0.startDate < $1.startDate }
    }

    private func goalMeter(nudge: WhitespaceGoalNudge?) -> some View {
        let goals = store.currentMonthGoals.filter { $0.isEnabled && $0.targetCount > 0 }
        let achieved = goals.reduce(0) { $0 + min($1.targetCount, store.progress(for: $1).current) }
        let target = goals.reduce(0) { $0 + $1.targetCount }
        return HomeGoalMeterButton(achieved: achieved, target: target, nudge: nudge, palette: palette) {
            showGoalDetails = true
        }
    }

    private var monthGoalStatuses: [WhitespaceGoalStatus] {
        WhitespaceGoalNudgeEvaluator(workDays: store.workDayResolver, sleepSchedule: store.sleepSchedule).goalStatuses(
            month: store.selectedMonth, now: store.now, items: store.items,
            goals: store.currentMonthGoals, baseRules: store.fetchBaseRules()
        )
    }

    private func openSuggestedDay() {
        guard let suggestedDay else { return }
        self.suggestedDay = nil
        selectedDayDestination = DayTimelineDestination(date: suggestedDay)
    }

    private var monthHeader: some View {
        let vertical = store.calendarDisplayOptions.pagesVertically
        return HStack {
            Button {
                changeMonth(by: -1)
            } label: {
                Image(systemName: vertical ? "chevron.up" : "chevron.left")
                    .frame(width: MiraLayout.controlSize, height: MiraLayout.controlSize)
            }
            .accessibilityLabel("前の月")

            Spacer()
            monthHeading
            Spacer()

            Button {
                changeMonth(by: 1)
            } label: {
                Image(systemName: vertical ? "chevron.down" : "chevron.right")
                    .frame(width: MiraLayout.controlSize, height: MiraLayout.controlSize)
            }
            .accessibilityLabel("次の月")
        }
        .foregroundStyle(palette.accent)
        .contentShape(Rectangle())
        .gesture(MonthHeaderPan(isEnabled: vertical) { translation in
            pageMonth(primary: translation.y, secondary: translation.x)
        })
    }

    private var horizontalMonthSwipe: some Gesture {
        DragGesture(minimumDistance: 26).onEnded { drag in
            pageMonth(primary: drag.translation.width, secondary: drag.translation.height)
        }
    }

    private func pageMonth(primary: CGFloat, secondary: CGFloat) {
        guard abs(primary) > 44, abs(primary) > abs(secondary) * 1.5 else { return }
        changeMonth(by: primary < 0 ? 1 : -1)
    }

    private var monthHeading: some View {
        let showsTentative = !isFriendView && store.currentMonthHasTentativeGoals
        let eventCount = monthItems.filter { $0.kind == .confirmed }.count
        let pinned = activeConcept == .standard
        return VStack(alignment: pinned ? .leading : .center, spacing: pinned ? 6 : 2) {
            Text(store.selectedMonth.japaneseMonthTitle)
                .font(.system(pinned ? .title : .title2, design: .serif, weight: .medium))
            HStack(spacing: MiraSpacing.xs) {
                Text("\(eventCount)件の予定")
                    .foregroundStyle(palette.secondaryText)
                if showsTentative {
                    Text("仮の余白")
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accent)
                }
            }
            .font(.caption)
        }
        .lineLimit(pinned ? 1 : nil)
        .minimumScaleFactor(0.7)
        .foregroundStyle(palette.primaryText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(store.selectedMonth.japaneseMonthTitle)、\(eventCount)件の予定" + (showsTentative ? "、仮の余白" : ""))
        .accessibilityIdentifier("homeMonthHeading")
    }

    private var whitespaceSummary: some View {
        let calendar = Calendar.mira
        let month = MonthKey(date: store.selectedMonth)
        let days = calendar.range(of: .day, in: .month, for: month.firstDay) ?? 1..<31
        let rules = store.fetchBaseRules()
        let lastDay = month.firstDay.addingDays(days.upperBound - 2, calendar: calendar)
        let wakeEnd = store.sleepSchedule.wakingWindow(on: lastDay, calendar: calendar).end
        let items = store.items.filter { $0.startDate < wakeEnd && $0.endDate > month.firstDay }
        let minutes = days.reduce(0) { total, day in
            let date = calendar.date(byAdding: .day, value: day - 1, to: month.firstDay) ?? month.firstDay
            return total + DayWhitespace(date: date, items: items, baseRules: rules, workDays: store.workDayResolver, sleepSchedule: store.sleepSchedule).availableMinutes
        }
        return Button { showWhitespaceExplanation = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: MiraSpacing.sm) {
                Text("今月の余白")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Text("\(minutes / 60)")
                    .font(.system(.title, design: .serif, weight: .medium))
                    .monospacedDigit()
                Text("時間")
                    .font(.caption)
                Image(systemName: "info.circle")
                    .font(.caption)
            }
            .foregroundStyle(palette.accent)
            .padding(.horizontal, MiraSpacing.lg)
            .padding(.vertical, MiraSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(palette.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.cardBorder, lineWidth: 1.5) }
        }
        .buttonStyle(MiraPressStyle())
        .accessibilityLabel("今月の余白、\(minutes / 60)時間。計算方法を見る")
        .accessibilityIdentifier("monthWhitespaceSummary")
    }

    private var friendViewButton: some View {
        Button {
            isFriendView.toggle()
        } label: {
            Label(isFriendView ? "見せる用" : "友だちに見せる", systemImage: isFriendView ? "eye.slash.fill" : "eye")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(isFriendView ? palette.accentSoft : palette.surface.opacity(activeConcept == nil ? 0.7 : 0), in: Capsule())
                .contentShape(Rectangle())
                .frame(minHeight: 44)
        }
        .buttonStyle(MiraPressStyle())
        .foregroundStyle(palette.accent)
        .accessibilityLabel(isFriendView ? "見せる用モードを終える" : "友だちに見せる用の表示にする")
        .accessibilityIdentifier("friendViewToggle")
    }

    private var friendViewBanner: some View {
        VStack(alignment: .leading) {
            FriendShareControls(recipientID: $friendRecipientID, palette: palette)
            if ProcessInfo.processInfo.arguments.contains("-friend-share-image-preview"),
               friendLevel != .hidden, renderedFriendSignature == friendShareSignature, friendShareImage != nil {
                Button("共有画像を確認") { showFriendImagePreview = true }
                    .accessibilityIdentifier("friendShareExactImagePreview")
            }
            HStack(spacing: MiraSpacing.sm) {
                Image(systemName: "eye.slash.fill")
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("見せる用モード")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text(friendLevel.explanation)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("戻る") { isFriendView = false }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.bottom, 52)
            .overlay(alignment: .bottom) {
                HStack(spacing: MiraSpacing.xs) {
                    if friendLevel != .hidden, renderedFriendSignature == friendShareSignature, let friendShareImage {
                        ShareLink(
                            item: friendShareImage,
                            preview: SharePreview("\(store.selectedMonth.japaneseMonthTitle)の空き", image: friendShareImage)
                        ) {
                            Label("画像で送る", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(palette.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.accent, in: RoundedRectangle(cornerRadius: MiraRadius.small, style: .continuous))
                        }
                        .accessibilityIdentifier("friendShareImage")
                    }
                    if friendLevel != .hidden {
                        ShareLink(item: FriendAvailabilityText.text(from: store.now, items: store.itemsIncludingHolds, baseRules: store.fetchBaseRules(), level: friendLevel, workDays: store.workDayResolver)) {
                            Label("文字で送る", systemImage: "text.bubble")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small, style: .continuous))
                        }
                        .accessibilityIdentifier("friendShareText")
                    }
                }
            }
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .task(id: friendShareSignature) {
            let signature = friendShareSignature
            friendShareImage = FriendShareRenderer.image(for: FriendShareCard(
                month: store.selectedMonth,
                items: store.itemsIncludingHolds,
                palette: palette,
                weekStartDay: store.weekStartDay,
                referenceDate: store.now,
                baseRules: store.fetchBaseRules(),
                level: friendLevel,
                recipientName: friendRecipient?.name,
                workDays: store.workDayResolver
            ))
            renderedFriendSignature = signature
        }
    }

    private var friendShareSignature: Int {
        var hasher = Hasher()
        hasher.combine(friendRecipientID)
        hasher.combine(friendRecipient?.name)
        hasher.combine(friendLevel)
        hasher.combine(MonthKey(date: store.selectedMonth))
        hasher.combine(store.itemsIncludingHolds)
        hasher.combine(store.weekStartDay)
        hasher.combine(store.theme)
        hasher.combine(store.workDayOverrides)
        hasher.combine(store.excludeHolidaysFromWorkDays)
        hasher.combine(store.workDayResolver.holidays)
        for rule in store.fetchBaseRules() {
            hasher.combine(rule.weekday)
            hasher.combine(rule.startMinute)
            hasher.combine(rule.endMinute)
        }
        return hasher.finalize()
    }

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
                .font(.headline)
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("設定")
        .accessibilityIdentifier("homeSettingsButton")
    }

    private var addMenu: some View {
        Menu {
            Button { store.presentedEventForm = store.calendarDisplayOptions.newEventDraft(on: store.selectedDate) } label: {
                Label("予定・余白を追加", systemImage: "plus")
            }
            Button { store.startManualScheduling() } label: {
                Label("日程を探す", systemImage: "calendar.badge.clock")
            }
            #if DEBUG || MIRA_TESTFLIGHT
            if supportsConcepts {
                Section("ホームの比較") {
                    Button("A　月の手帳") { concept = .journal }
                    Button("B　余白の湖") { concept = .lake }
                    Button("現在のホーム") { concept = nil }
                }
            }
            #endif
        } label: {
            if concept == nil || !supportsConcepts {
                MiraToolbarAddIcon(palette: palette)
            } else {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(palette.accent)
                    .frame(width: 44, height: 44)
            }
        }
        .accessibilityLabel(concept == nil || !supportsConcepts ? "追加メニュー" : "ホームメニュー")
    }

    private func changeMonth(by offset: Int) {
        withAnimation(reduceMotion ? nil : MiraMotion.standard) {
            store.selectedMonth = store.selectedMonth.addingMonths(offset)
            store.selectedDate = MonthKey(date: store.selectedMonth).firstDay
            store.ensurePlan(for: store.selectedMonth)
            store.updateMarginRecommendation(for: store.selectedMonth)
            store.recalculateBalance(for: store.selectedMonth)
        }
    }

    @ViewBuilder
    private var progressSummary: some View {
        let visibleGoals = store.currentMonthGoals.filter { [.rest, .reading, .importantPeople].contains($0.kind) }
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MiraSpacing.sm))
            : AnyLayout(FlowLayout(spacing: MiraSpacing.sm))
        layout {
            ForEach(visibleGoals) { goal in
                let progress = store.progress(for: goal)
                ProgressPill(
                    symbol: goal.kind.symbolName,
                    title: shortTitle(goal.kind),
                    current: progress.current,
                    target: progress.target,
                    palette: palette
                )
                .accessibilityIdentifier("homeGoalPill")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("homeGoalSummary")
    }

    private var selectedDaySection: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.selectedDate.japaneseDayTitle)
                        .font(.title3.bold())
                        .foregroundStyle(palette.primaryText)
                    Text(dayLoadSummary)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                Button("追加") { store.presentedEventForm = store.calendarDisplayOptions.newEventDraft(on: store.selectedDate) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 60, minHeight: 44)
            }

            if store.selectedDayItems.isEmpty {
                EmptyStateView(
                    symbol: "sparkles",
                    title: "何も入っていない日",
                    message: "予定を増やす前に、余白として守ることもできます。",
                    palette: palette
                )
                .miraCard(palette)
            } else {
                ForEach(store.selectedDayItems) { item in
                    Button {
                        selectedItem = item
                    } label: {
                        AgendaRow(item: item, palette: palette)
                    }
                    .buttonStyle(MiraPressStyle())
                }
            }
        }
    }

    private var dayLoadSummary: String {
        let values = store.selectedDayItems.filter { ($0.kind == .margin || $0.countsAgainstWhitespace) }
        guard let maxLoad = values.map(\.loadClass).max() else { return "今日はまだ余裕があります" }
        switch maxLoad {
        case .light: return "軽めの日"
        case .normal: return "ほどよい予定量"
        case .heavy: return "少し重めの日"
        case .veryHeavy: return "回復時間もほしい日"
        }
    }

    private func openDay(_ date: Date) {
        store.selectedDate = date
        guard !isFriendView || friendLevel == .busyTimes else { return }
        if !isFriendView && !Calendar.mira.isDate(date, equalTo: store.selectedMonth, toGranularity: .month) {
            store.selectedMonth = MonthKey(date: date).firstDay
            store.ensurePlan(for: date)
            store.updateMarginRecommendation(for: date)
            store.recalculateBalance(for: date)
        }
        guard activeConcept == nil else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78)) {
            openedDate = openedDate.map { Calendar.mira.isDate($0, inSameDayAs: date) } == true ? nil : date
        }
    }

    private func closeDay() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78)) {
            openedDate = nil
        }
    }

    private func shortTitle(_ kind: MarginKind) -> String {
        switch kind {
        case .rest: "休息"
        case .reading: "読書・映像"
        case .importantPeople: "大切な時間"
        default: kind.title
        }
    }
}

struct AssistantCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let message: AssistantMessage
    let palette: MiraThemePalette
    let action: () -> Void

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: MiraSpacing.sm)) : AnyLayout(HStackLayout(spacing: MiraSpacing.md))
        layout {
            Image(systemName: message.mood == .warning ? "exclamationmark.circle.fill" : "leaf.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(message.mood == .warning ? palette.warning : palette.accent)
                .frame(width: 70)
                .accessibilityHidden(true)
                .miraCompanion(palette, mood: message.mood)

            VStack(alignment: .leading, spacing: 5) {
                Text(message.title)
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text(message.body)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle = message.actionTitle {
                    Button(action: action) {
                        HStack(spacing: 8) {
                            Text(actionTitle)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(palette.accentSoft.opacity(0.85), in: Capsule())
                    }
                    .buttonStyle(MiraPressStyle())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .background {
            if palette.isCatSkin { MiraCompanionBackdrop(palette: palette) }
        }
        .miraCard(palette)
        .accessibilityElement(children: .contain)
    }
}

private struct AgendaRow: View {
    let item: CalendarItemSnapshot
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            RoundedRectangle(cornerRadius: 3)
                .fill(palette.color(for: item))
                .frame(width: 5, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    if item.isImportantTime {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(palette.important)
                            .accessibilityLabel("大切な人との時間")
                    }
                }
                Text(item.timeDescription)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            Text(item.loadClass.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(item.loadClass >= .heavy ? palette.warning : palette.secondaryText)
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if item.kind == .margin { return item.marginKind?.symbolName ?? "leaf.fill" }
        if item.kind == .confirmed && !item.countsAgainstWhitespace { return "note.text" }
        if item.kind == .birthday { return "gift.fill" }
        return item.exactTimeKnown ? "calendar" : "clock.badge.questionmark"
    }
}
