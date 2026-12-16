import SwiftUI

private struct AgendaScrollViewport: Layout {
    let rowHeight: CGFloat
    let rowSpacing: CGFloat
    let rowLimit: Int
    let alignsToWholeRows: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let idealHeight = CGFloat(rowLimit) * (rowHeight + rowSpacing) - rowSpacing
        let availableHeight = max(0, min(proposal.height ?? idealHeight, idealHeight))
        let rows = floor((availableHeight + rowSpacing) / (rowHeight + rowSpacing))
        let height = !alignsToWholeRows || rows < 1 ? availableHeight : rows * (rowHeight + rowSpacing) - rowSpacing
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct SelectedDayPanel: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let date: Date
    let items: [CalendarItemSnapshot]
    let palette: MiraThemePalette
    let onAdd: () -> Void
    let onClose: (() -> Void)?
    let onOpenTimeline: () -> Void
    let onSelectItem: (CalendarItemSnapshot) -> Void
    let workIntervals: [DateInterval]
    let displayOptions: CalendarDisplayOptions
    let tentatives: [CalendarTentativeEntry]
    let referenceDate: Date
    let onSelectTentative: (CalendarTentativeEntry) -> Void
    var concept: HomeConcept?
    @State private var lastRowHeight: CGFloat = 44
    private let minimumRowHeight: CGFloat = 44
    private let rowSpacing = MiraSpacing.xs

    var body: some View {
        Group {
            if let concept {
                pinnedDay(concept)
            } else if verticalSizeClass == .compact {
                ScrollView {
                    panelContent(scrollsAsOne: true)
                }
                .id(Calendar.mira.startOfDay(for: date))
            } else {
                panelContent(scrollsAsOne: false)
            }
        }
        .foregroundStyle(palette.primaryText)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: concept == nil ? 20 : 0))
        .overlay {
            if concept == nil {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(palette.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(date.japaneseShortDate)の予定")
        .accessibilityIdentifier("inlineDayPanel")
    }

    private func pinnedDay(_ style: HomeConcept) -> some View {
        let whitespace = DayWhitespace(date: date, items: store.items, baseRules: store.fetchBaseRules(),
                                       workDays: store.workDayResolver, sleepSchedule: store.sleepSchedule)
        let direction = store.whitespaceMeterDirection
        let count = items.count + tentatives.count
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(DateFormatter.mira("M月d日(E)").string(from: date))
                    .font(.system(size: 19, weight: .semibold, design: style == .journal ? .serif : .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text("\(direction.timeLabel) \(whitespace.durationText(for: direction))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.leading, 12)
                Spacer(minLength: 0)
                InlineWorkDayToggle(date: date, palette: palette)
                Button(action: onAdd) {
                    Image(systemName: "plus").font(.headline)
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 32, height: 32)
                        .background(palette.accent, in: Circle())
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("\(date.japaneseShortDate)に予定を追加")
                .accessibilityIdentifier("inlineDayAdd")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            HStack(spacing: 8) {
                if count == 0 {
                    if workIntervals.isEmpty {
                        Text("予定なし")
                            .font(.subheadline.bold())
                            .accessibilityIdentifier("inlineDayEmpty")
                    } else {
                        Text("仕事").font(.subheadline.bold())
                    }
                    Text(workIntervals.isEmpty ? "ゆっくり過ごせる一日です" : workIntervals.map(workTime).joined(separator: "、"))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                } else {
                    agenda
                    if count > 1 {
                        Text("\(count)件")
                            .font(.caption.bold())
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .frame(height: minimumRowHeight)
            timelineBar(slot: style == .lake ? longestOpening : nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background(style == .journal ? style.paper(palette) : palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) {
            Rectangle().fill(style == .journal ? palette.primaryText : palette.calendarDivider)
                .frame(height: 1)
        }
    }

    private func panelContent(scrollsAsOne: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                Text(DateFormatter.mira("yyyy年M月d日(E)").string(from: date))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: MiraSpacing.sm)
                InlineWorkDayToggle(date: date, palette: palette)
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("\(date.japaneseShortDate)に予定を追加")
                .accessibilityIdentifier("inlineDayAdd")
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("閉じる")
                    .accessibilityIdentifier("inlineDayClose")
                }
            }

            if items.isEmpty && tentatives.isEmpty {
                if workIntervals.isEmpty {
                    Text("予定なし。ゆっくり過ごせる一日です。")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("inlineDayEmpty")
                }
            } else if scrollsAsOne {
                agendaRows
            } else {
                agenda
            }

            timelineBar(slot: nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var agenda: some View {
        AgendaScrollViewport(
            rowHeight: minimumRowHeight,
            rowSpacing: rowSpacing,
            rowLimit: displayOptions.agendaHeight,
            alignsToWholeRows: tentatives.isEmpty
        ) {
            GeometryReader { viewport in
                ScrollView {
                    agendaRows
                }
                .contentMargins(.bottom, tentatives.isEmpty && items.count > displayOptions.agendaHeight
                    ? max(0, viewport.size.height - lastRowHeight) : 0, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(concept == nil ? .automatic : .hidden)
                .clipped()
                .accessibilityIdentifier("selectedDayEventScroll")
            }
        }
        .id(Calendar.mira.startOfDay(for: date))
    }

    @ViewBuilder
    private var agendaRows: some View {
        if tentatives.isEmpty || concept != nil {
            eventRows
        } else {
            VStack(alignment: .leading, spacing: rowSpacing) {
                if !items.isEmpty {
                    eventRows
                }
                CalendarTentativeSection(
                    entries: tentatives, palette: palette, referenceDate: referenceDate, onSelect: onSelectTentative
                )
            }
        }
    }

    private var longestOpening: DateInterval? {
        let nextDay = Calendar.mira.startOfDay(for: date).addingDays(1)
        return DayFreeSlot.freeIntervals(
            on: date, occupied: store.items.filter(\.countsAgainstWhitespace).map(\.occupiedInterval),
            baseRules: store.fetchBaseRules(), notBefore: referenceDate, calendar: .mira,
            workDays: store.workDayResolver, sleepSchedule: store.sleepSchedule
        )
        .filter { $0.start < nextDay && $0.duration >= 60 }
        .max { $0.duration < $1.duration }
    }

    private func timelineBar(slot: DateInterval?) -> some View {
        let start = Calendar.mira.startOfDay(for: date)
        let end = start.addingDays(1)
        let slotTitle = slot.map {
            "最長の空き　\(displayOptions.time($0.start))–\($0.end >= end ? "翌" : "")\(displayOptions.time($0.end))"
        }
        return Button(action: onOpenTimeline) {
            VStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.primaryText.opacity(0.06))
                        if let slot {
                            let length = end.timeIntervalSince(start)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LinearGradient(colors: [Color(hex: 0x68D6C4), Color(hex: 0x4DA3CF)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: geometry.size.width * min(slot.duration, end.timeIntervalSince(slot.start)) / length)
                                .offset(x: geometry.size.width * slot.start.timeIntervalSince(start) / length)
                        }
                        ForEach(Array(workIntervals.enumerated()), id: \.offset) { _, interval in
                            let length = end.timeIntervalSince(start)
                            let lower = max(0, min(1, interval.start.timeIntervalSince(start) / length))
                            let upper = max(lower, min(1, interval.end.timeIntervalSince(start) / length))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(palette.secondaryText.opacity(0.3))
                                .frame(width: geometry.size.width * (upper - lower))
                                .offset(x: geometry.size.width * lower)
                        }
                        ForEach(items.filter { $0.countsAgainstWhitespace && $0.exactTimeKnown }) { item in
                            let length = end.timeIntervalSince(start)
                            let lower = max(0, min(1, item.startDate.timeIntervalSince(start) / length))
                            let upper = max(lower, min(1, item.endDate.timeIntervalSince(start) / length))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(item.colorTag == nil ? palette.accent.opacity(0.65) : palette.color(for: item))
                                .frame(width: max(2, geometry.size.width * (upper - lower)))
                                .offset(x: geometry.size.width * lower)
                        }
                    }
                }
                .frame(height: 16)
                HStack {
                    Text("0時")
                    Spacer()
                    if let slotTitle {
                        Label(slotTitle, systemImage: "water.waves")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    } else {
                        Text("12時")
                    }
                    Spacer()
                    Text("24時")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.secondaryText)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.japaneseShortDate)の時間割を開く、予定\(items.count)件")
        .accessibilityValue((workIntervals.map {
            "仕事 \(workTime($0))"
        } + [slotTitle].compactMap { $0 }).joined(separator: "、"))
        .accessibilityIdentifier("inlineDayTimeBar")
    }

    private var eventRows: some View {
        VStack(spacing: rowSpacing) {
            ForEach(items) { item in
                Button { onSelectItem(item) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(item.colorTag == nil ? palette.accent.opacity(0.65) : palette.color(for: item))
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(concept != nil ? 1 : (item.kind == .confirmed && !item.countsAgainstWhitespace ? displayOptions.memoLines : nil))
                            Text(displayOptions.timeDescription(for: item) + duration(for: item))
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(concept != nil ? 1 : nil)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(maxHeight: .infinity)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: minimumRowHeight)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("inlineDayEvent-\(item.id.uuidString)")
                .onGeometryChange(for: CGFloat?.self) { geometry in
                    item.id == items.last?.id ? geometry.size.height : nil
                } action: { height in
                    if let height { lastRowHeight = height }
                }
            }
            if concept != nil {
                ForEach(tentatives) { entry in
                    CalendarTentativeChip(
                        entry: entry, palette: palette, isPinned: true,
                        showsDeadlinePrompt: entry.isOverdue(at: referenceDate)
                    ) { onSelectTentative(entry) }
                }
            }
        }
        .scrollTargetLayout(isEnabled: tentatives.isEmpty || concept != nil)
    }

    private func workTime(_ interval: DateInterval) -> String {
        "\(displayOptions.time(interval.start))–\(displayOptions.time(interval.end))"
    }

    private func duration(for item: CalendarItemSnapshot) -> String {
        guard !item.isAllDay, item.exactTimeKnown else { return "" }
        let minutes = max(0, Int(item.endDate.timeIntervalSince(item.startDate) / 60))
        return "・\(minutes / 60 > 0 ? "\(minutes / 60)時間" : "")\(minutes % 60 > 0 ? "\(minutes % 60)分" : "")"
    }
}

struct InlineDayPanelSlot<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let date: Date?
    @ViewBuilder let content: (Date) -> Content
    @State private var previousDate: Date?
    @State private var progress: CGFloat = 0

    var body: some View {
        Group {
            if let displayedDate = date ?? previousDate {
                content(displayedDate)
            }
        }
            .modifier(InlineDayPanelReveal(progress: progress))
            .allowsHitTesting(date != nil)
            .accessibilityHidden(date == nil)
            .onChange(of: date, initial: true) { oldDate, newDate in
                previousDate = newDate ?? oldDate
                withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.78)) {
                    progress = newDate == nil ? 0 : 1
                } completion: {
                    if newDate == nil { previousDate = nil }
                }
            }
    }
}

private struct InlineDayPanelReveal: AnimatableModifier {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        InlineDayPanelRevealLayout(progress: max(0, progress)) {
            content.transaction { $0.animation = nil }
        }
        .clipped()
    }
}

private struct InlineDayPanelRevealLayout: Layout {
    let progress: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        content.place(at: bounds.origin, anchor: .topLeading,
                      proposal: ProposedViewSize(width: size.width, height: size.height))
    }
}
