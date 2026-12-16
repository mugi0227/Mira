import SwiftUI

struct CalendarTentativeChip: View {
    let entry: CalendarTentativeEntry
    let palette: MiraThemePalette
    var isCompact = false
    var isPinned = false
    var showsDeadlinePrompt = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isCompact ? 4 : MiraRadius.small)
        Button(action: action) {
            VStack(alignment: isCompact ? .center : .leading, spacing: 3) {
                Text(entry.title)
                    .font(isCompact ? .system(size: 9, weight: .medium, design: .rounded) : .subheadline.weight(.medium))
                    .foregroundStyle(isCompact ? palette.secondaryText : palette.primaryText)
                    .lineLimit(isCompact || isPinned ? 1 : nil)
                    .minimumScaleFactor(isCompact ? 0.8 : 1)
                if isPinned {
                    Text(entry.source.label + (showsDeadlinePrompt ? "・返事の期限を過ぎました" : ""))
                        .font(.caption)
                        .foregroundStyle(showsDeadlinePrompt ? palette.critical : palette.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if !isCompact {
                    Text(entry.source.label)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                    if showsDeadlinePrompt {
                        Text("返事の期限を過ぎました。よければ確認してみましょう。")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: !isCompact)
            .padding(.horizontal, isCompact ? 3 : MiraSpacing.sm)
            .padding(.vertical, isPinned ? 0 : (isCompact ? 1 : MiraSpacing.xs))
            .frame(maxWidth: .infinity, minHeight: isCompact ? 16 : 44, alignment: isCompact ? .center : .leading)
            .background(palette.secondaryText.opacity(0.04), in: shape)
            .overlay {
                shape.strokeBorder(palette.secondaryText.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title)、\(entry.source.label)" + (showsDeadlinePrompt ? "、返事の期限を過ぎました" : ""))
    }
}

struct CalendarTentativeSection: View {
    let entries: [CalendarTentativeEntry]
    let palette: MiraThemePalette
    let referenceDate: Date
    let onSelect: (CalendarTentativeEntry) -> Void

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: MiraSpacing.xs) {
                Text("まだ決まっていない予定")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityAddTraits(.isHeader)

                ForEach(entries) { entry in
                    CalendarTentativeChip(
                        entry: entry,
                        palette: palette,
                        showsDeadlinePrompt: entry.isOverdue(at: referenceDate)
                    ) { onSelect(entry) }
                }
            }
        }
    }
}

private struct CalendarTentativeDetail: View {
    @Environment(MiraStore.self) private var store
    let entry: CalendarTentativeEntry
    let palette: MiraThemePalette

    var body: some View {
        switch entry.source {
        case .adjustment(let id):
            if let session = store.adjustments.first(where: { $0.id == id }) {
                AdjustmentDetailSheet(session: session, palette: palette)
            }
        case .invitation(let id):
            if let invitation = store.pendingInvitations.first(where: { $0.id == id }) {
                PendingInvitationDetailSheet(invitation: invitation, palette: palette, candidateID: entry.id)
            }
        }
    }
}

extension View {
    func calendarTentativeDetail(
        _ selection: Binding<CalendarTentativeEntry?>,
        palette: MiraThemePalette
    ) -> some View {
        sheet(item: selection) { CalendarTentativeDetail(entry: $0, palette: palette) }
    }
}
