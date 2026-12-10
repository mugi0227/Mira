import SwiftUI

struct WorkDayToggle: View {
    @Environment(MiraStore.self) private var store
    let date: Date
    let palette: MiraThemePalette
    @State private var showsExplanation = false

    static func symbol(isWorkDay: Bool) -> String {
        isWorkDay ? "briefcase.fill" : "briefcase"
    }

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            Button { showsExplanation = true } label: {
                Image(systemName: Self.symbol(isWorkDay: store.isWorkDay(date)))
                    .font(.title3)
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("仕事の日について")
            .accessibilityIdentifier("workDayInfoButton")

            Button {
                store.setWorkDay(date, !store.isWorkDay(date))
            } label: {
                HStack(spacing: MiraSpacing.sm) {
                    Text("仕事の日")
                    Image(systemName: store.isWorkDay(date) ? "checkmark.circle.fill" : "circle")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(store.isWorkDay(date) ? palette.accent : palette.secondaryText)
                .padding(.horizontal, MiraSpacing.md)
                .frame(minHeight: 44)
                .background(store.isWorkDay(date) ? palette.accentSoft : palette.surface, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("仕事の日")
            .accessibilityValue(store.isWorkDay(date) ? "オン" : "オフ")
            .accessibilityIdentifier("workDayToggle")
        }
        .foregroundStyle(palette.primaryText)
        .workDayExplanationSheet(isPresented: $showsExplanation, date: date, palette: palette)
    }
}

/// One row in the inline day panel: the work hours double as the per-day work toggle.
struct InlineWorkDayRow: View {
    @Environment(MiraStore.self) private var store
    let date: Date
    let hours: String
    let palette: MiraThemePalette
    @State private var showsExplanation = false

    var body: some View {
        let isWorkDay = store.isWorkDay(date)
        let detail = isWorkDay ? (hours.isEmpty ? "時間未設定" : hours) : "なし"
        HStack(spacing: 0) {
            Button {
                store.setWorkDay(date, !isWorkDay)
            } label: {
                HStack(spacing: MiraSpacing.xs) {
                    Image(systemName: isWorkDay ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(isWorkDay ? palette.accent : palette.secondaryText.opacity(0.7))
                    Text("仕事")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isWorkDay ? palette.primaryText : palette.secondaryText)
                    Text(detail)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                    Spacer(minLength: 0)
                }
                .padding(.leading, MiraSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("仕事 \(detail)")
            .accessibilityValue(isWorkDay ? "オン" : "オフ")
            .accessibilityHint("この日を仕事の日にするか切り替えます")
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("workDayToggle")

            Button { showsExplanation = true } label: {
                Image(systemName: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("仕事の日について")
            .accessibilityIdentifier("workDayInfoButton")
        }
        .background(palette.secondaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: isWorkDay)
        .workDayExplanationSheet(isPresented: $showsExplanation, date: date, palette: palette)
    }
}

private struct WorkDayExplanationSheet: ViewModifier {
    @Environment(MiraStore.self) private var store
    @Binding var isPresented: Bool
    let date: Date
    let palette: MiraThemePalette
    @State private var explanationHeight: CGFloat = 280

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            NavigationStack {
                VStack(alignment: .leading, spacing: MiraSpacing.lg) {
                    Label("仕事の日について", systemImage: WorkDayToggle.symbol(isWorkDay: store.isWorkDay(date)))
                        .font(.title2.bold())
                    Text(explanation)
                        .font(.body)
                        .lineSpacing(5)
                        .accessibilityIdentifier("workDayExplanation")
                }
                .foregroundStyle(palette.primaryText)
                .padding(MiraSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    explanationHeight = height + 56
                }
                .miraScreenBackground(palette)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("閉じる") { isPresented = false }
                    }
                }
            }
            .presentationDetents([.height(explanationHeight)])
        }
    }

    private var explanation: String {
        var workDays = store.workDayResolver
        workDays.overrides[Calendar.mira.startOfDay(for: date)] = true
        let intervals = workDays.intervals(on: date, rules: store.fetchBaseRules())
        let hours = intervals.map {
            "\(DateFormatter.mira("H:mm").string(from: $0.start))–\(DateFormatter.mira("H:mm").string(from: $0.end))"
        }.joined(separator: "、")
        let basicHours = hours.isEmpty ? "基本時間（設定で追加できます）" : "基本時間（\(hours)）"
        return "仕事の日は\(basicHours)を仕事として扱い、余白や候補日から外します。この日だけ切り替えられます。祝日の扱いは設定で変更できます。"
    }
}

extension View {
    func workDayExplanationSheet(isPresented: Binding<Bool>, date: Date, palette: MiraThemePalette) -> some View {
        modifier(WorkDayExplanationSheet(isPresented: isPresented, date: date, palette: palette))
    }
}
