import SwiftUI

struct HomeGoalMeterButton: View {
    let achieved: Int
    let target: Int
    let nudge: WhitespaceGoalNudge?
    let palette: MiraThemePalette
    let action: () -> Void

    private var progress: CGFloat { target > 0 ? CGFloat(achieved) / CGFloat(target) : 0 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if palette.isCatSkin && nudge != nil {
                    MiraCatView(mood: .thinking, size: 30)
                }
                ZStack {
                    Circle().strokeBorder(palette.goalRingTrack, lineWidth: 2.5)
                    Circle()
                        .inset(by: 1.25)
                        .trim(from: 0, to: progress)
                        .stroke(palette.goalRingProgress, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: nudge?.highlightedGoalKind.symbolName ?? "leaf.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.goalRingProgress)
                }
                .frame(width: 32, height: 32)
                .overlay(alignment: .topTrailing) {
                    if nudge != nil {
                        Image(systemName: "exclamationmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(palette.onWarning, palette.warning)
                            .font(.system(size: 13, weight: .bold))
                            .padding(1)
                            .background(palette.background, in: Circle())
                            .offset(x: 9, y: -8)
                    }
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("余白の目標達成状況")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("今月の目標と空き枠を見る")
        .accessibilityIdentifier("homeWhitespaceNudgeBanner")
    }

    private var accessibilityValue: String {
        let progress = target > 0 ? "\(target)回中\(achieved)回" : "目標なし"
        return nudge == nil ? progress : progress + "、残り枠に注意"
    }
}

struct HomeGoalNudgeDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent = .large

    let month: Date
    let nudge: WhitespaceGoalNudge?
    let statuses: [WhitespaceGoalStatus]
    let palette: MiraThemePalette
    let onSelect: (DateInterval) -> Void

    private var suggestedGoals: [WhitespaceGoalStatus] {
        let available = statuses.filter { !$0.suggestions.isEmpty }
        guard let highlighted = available.first(where: { $0.id == nudge?.highlightedGoalID }) else { return available }
        return [highlighted] + available.filter { $0.id != highlighted.id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MiraSpacing.lg) {
                    if let nudge {
                        HomeGoalNudgeMessage(nudge: nudge, palette: palette)
                    }
                    VStack(alignment: .leading, spacing: MiraSpacing.sm) {
                        Text("\(month.japaneseMonthTitle)の目標")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if statuses.isEmpty {
                            Text("この月の余白目標はありません。")
                                .foregroundStyle(palette.secondaryText)
                        } else {
                            ForEach(statuses) { status in
                                goalRow(status)
                            }
                        }
                    }
                    if statuses.contains(where: { $0.remaining > 0 }) {
                        suggestions
                    }
                }
                .padding(MiraSpacing.lg)
            }
            .miraScreenBackground(palette)
            .foregroundStyle(palette.primaryText)
            .navigationTitle("余白の達成状況")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .tint(palette.accent)
        .presentationDetents([.medium, .large], selection: $detent)
    }

    private func goalRow(_ status: WhitespaceGoalStatus) -> some View {
        VStack(alignment: .leading, spacing: MiraSpacing.xs) {
            HStack {
                Label(status.goal.title, systemImage: status.goal.kind.symbolName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(status.achieved) / \(status.goal.targetCount)回")
                    .font(.subheadline.monospacedDigit())
            }
            ProgressView(value: Double(min(status.achieved, status.goal.targetCount)), total: Double(status.goal.targetCount))
                .tint(palette.accent)
                .accessibilityHidden(true)
            Text(status.remaining == 0 ? "達成" : "あと\(status.remaining)回・残り枠\(status.chances)回")
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            Text("空き枠の候補")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if suggestedGoals.isEmpty {
                Text("残りの日に、目標の所要時間がまとまって取れる枠はありません。")
                    .foregroundStyle(palette.secondaryText)
            } else {
                Text("候補を選ぶと、その日の予定を確認できます。目標ごとの空き枠は重なることがあります。")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                ForEach(suggestedGoals) { status in
                    VStack(alignment: .leading, spacing: MiraSpacing.xs) {
                        Text(status.goal.title)
                            .font(.subheadline.weight(.semibold))
                        ForEach(status.suggestions, id: \.self) { interval in
                            Button {
                                onSelect(interval)
                            } label: {
                                suggestionRow(interval)
                            }
                            .buttonStyle(MiraPressStyle())
                            .accessibilityIdentifier("homeGoalSlotSuggestion")
                        }
                    }
                    .miraCard(palette, padding: MiraSpacing.sm)
                }
            }
        }
    }

    private func suggestionRow(_ interval: DateInterval) -> some View {
        let time = DateFormatter.mira("H:mm")
        return HStack {
            Text(interval.start.japaneseShortDate)
            Spacer(minLength: MiraSpacing.xs)
            Text("\(time.string(from: interval.start))–\(time.string(from: interval.end))")
                .foregroundStyle(palette.secondaryText)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
        }
        .font(.subheadline)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct HomeGoalNudgeMessage: View {
    let nudge: WhitespaceGoalNudge
    let palette: MiraThemePalette

    private var fill: Color { palette.accentSoft.opacity(0.65) }

    var body: some View {
        Group {
            if palette.isCatSkin {
                HStack(spacing: MiraSpacing.sm) {
                    MiraCatView(mood: .thinking, size: 38)
                        .accessibilityHidden(true)
                    copy
                        .padding(.horizontal, MiraSpacing.md)
                        .padding(.vertical, MiraSpacing.sm)
                        .background(fill, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                        .background(alignment: .leading) {
                            BubbleTail()
                                .fill(fill)
                                .frame(width: 7, height: 10)
                                .offset(x: -7)
                        }
                }
            } else {
                HStack(spacing: MiraSpacing.sm) {
                    Image(systemName: "sparkles")
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                    copy
                }
                .padding(.horizontal, MiraSpacing.md)
                .padding(.vertical, MiraSpacing.sm)
                .background(fill, in: RoundedRectangle(cornerRadius: MiraRadius.small))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(nudge.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.primaryText)
            if let detail = nudge.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
