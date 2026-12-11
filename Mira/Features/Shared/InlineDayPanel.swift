import SwiftUI

private struct AgendaScrollViewport: Layout {
    let rowHeight: CGFloat
    let rowSpacing: CGFloat
    let rowLimit: Int
    let alignsToWholeRows: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let idealHeight = CGFloat(rowLimit) * (rowHeight + rowSpacing) - rowSpacing
        let availableHeight = min(proposal.height ?? idealHeight, idealHeight)
        let rows = floor((availableHeight + rowSpacing) / (rowHeight + rowSpacing))
        let height = !alignsToWholeRows || rows < 1 ? availableHeight : rows * (rowHeight + rowSpacing) - rowSpacing
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct SelectedDayPanel: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let date: Date
    let items: [CalendarItemSnapshot]
    let palette: MiraThemePalette
    let onAdd: () -> Void
    let onOpenTimeline: () -> Void
    let onSelectItem: (CalendarItemSnapshot) -> Void
    let workIntervals: [DateInterval]
    let displayOptions: CalendarDisplayOptions
    let tentatives: [CalendarTentativeEntry]
    let referenceDate: Date
    let onSelectTentative: (CalendarTentativeEntry) -> Void
    @State private var lastRowHeight: CGFloat = 44
    private let minimumRowHeight: CGFloat = 44
    private let rowSpacing = MiraSpacing.xs

    var body: some View {
        Group {
            if verticalSizeClass == .compact {
                ScrollView {
                    panelContent(scrollsAsOne: true)
                }
                .id(Calendar.mira.startOfDay(for: date))
            } else {
                panelContent(scrollsAsOne: false)
            }
        }
        .foregroundStyle(palette.primaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(date.japaneseShortDate)の予定")
        .accessibilityIdentifier("inlineDayPanel")
    }

    private func panelContent(scrollsAsOne: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(DateFormatter.mira("yyyy年M月d日(E)").string(from: date))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("\(date.japaneseShortDate)に予定を追加")
                .accessibilityIdentifier("inlineDayAdd")
            }

            InlineWorkDayRow(date: date, hours: workIntervals.map(workTime).joined(separator: "、"), palette: palette)

            if scrollsAsOne && (!items.isEmpty || !tentatives.isEmpty) {
                agendaRows
            } else {
                agenda
                    .frame(maxHeight: .infinity, alignment: .topLeading)
            }

            timeBar
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var agenda: some View {
        if items.isEmpty && tentatives.isEmpty {
            if workIntervals.isEmpty {
                Text("予定なし。ゆっくり過ごせる一日です。")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("inlineDayEmpty")
            } else {
                Color.clear.accessibilityHidden(true)
            }
        } else {
            let limit = displayOptions.agendaHeight
            ViewThatFits(in: .vertical) {
                agendaRows
                    .fixedSize(horizontal: false, vertical: true)
                AgendaScrollViewport(
                    rowHeight: minimumRowHeight,
                    rowSpacing: rowSpacing,
                    rowLimit: limit,
                    alignsToWholeRows: tentatives.isEmpty
                ) {
                    GeometryReader { viewport in
                        ScrollView {
                            agendaRows
                        }
                        .contentMargins(.bottom, tentatives.isEmpty ? max(0, viewport.size.height - lastRowHeight) : 0, for: .scrollContent)
                        .scrollTargetBehavior(.viewAligned)
                        .clipped()
                        .accessibilityIdentifier("selectedDayEventScroll")
                    }
                }
            }
            .frame(maxHeight: items.count > limit ? CGFloat(limit) * (minimumRowHeight + rowSpacing) - rowSpacing : nil)
            .id(Calendar.mira.startOfDay(for: date))
        }
    }

    @ViewBuilder
    private var agendaRows: some View {
        if tentatives.isEmpty {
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

    private var timeBar: some View {
        Button(action: onOpenTimeline) {
            VStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.primaryText.opacity(0.06))
                        ForEach(Array(workIntervals.enumerated()), id: \.offset) { _, interval in
                            let start = Calendar.mira.startOfDay(for: date)
                            let end = Calendar.mira.date(byAdding: .day, value: 1, to: start) ?? start
                            let length = end.timeIntervalSince(start)
                            let lower = max(0, min(1, interval.start.timeIntervalSince(start) / length))
                            let upper = max(lower, min(1, interval.end.timeIntervalSince(start) / length))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(palette.secondaryText.opacity(0.3))
                                .frame(width: geometry.size.width * (upper - lower))
                                .offset(x: geometry.size.width * lower)
                        }
                        ForEach(items.filter { $0.countsAgainstWhitespace && $0.exactTimeKnown }) { item in
                            let start = Calendar.mira.startOfDay(for: date)
                            let end = Calendar.mira.date(byAdding: .day, value: 1, to: start) ?? start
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
                    Text("12時")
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
        .accessibilityValue(workIntervals.map {
            "仕事 \(workTime($0))"
        }.joined(separator: "、"))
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
                                .lineLimit(item.kind == .confirmed && !item.countsAgainstWhitespace ? displayOptions.memoLines : nil)
                            Text(displayOptions.timeDescription(for: item) + duration(for: item))
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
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
        }
        .scrollTargetLayout(isEnabled: tentatives.isEmpty)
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
