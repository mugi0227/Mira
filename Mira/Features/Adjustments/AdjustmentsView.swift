import SwiftUI

struct AdjustmentsView: View {
    @Environment(MiraStore.self) private var store
    let palette: MiraThemePalette

    @State private var segment: AdjustmentSegment = .adjustments
    @State private var showPendingCreate = false
    @State private var selectedAdjustment: AdjustmentEntity?
    @State private var selectedInvitation: PendingInvitationEntity?
    @FocusState private var invitationInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MiraSpacing.md) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("会う日を、すっと決める")
                        .font(.title3.bold())
                        .foregroundStyle(palette.primaryText)
                    Text("候補を送る → 返事待ち → 日程を確定")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer(minLength: 0)
                MiraBotanicalAccent(palette: palette)
                    .frame(width: 48, height: 60)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, MiraSpacing.lg)
            .padding(.top, MiraSpacing.sm)

            Picker("表示", selection: $segment) {
                ForEach(AdjustmentSegment.allCases) { segment in
                    Text(segment.title).tag(segment)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, MiraSpacing.lg)
            .padding(.vertical, MiraSpacing.sm)

            ScrollView {
                LazyVStack(spacing: MiraSpacing.lg) {
                    if segment != .pending {
                        if segment == .adjustments { manualSchedulingCard }
                        adjustmentList
                    } else {
                        MiraQuickInputBar(palette: palette, isFocused: $invitationInputFocused, mode: .invitation)
                        invitationList
                    }
                }
                .padding(.horizontal, MiraSpacing.lg)
                .padding(.bottom, MiraSpacing.md)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .miraScreenBackground(palette)
        .navigationTitle("調整")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if segment != .confirmed {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if segment == .adjustments {
                            store.startManualScheduling()
                        } else {
                            showPendingCreate = true
                        }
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
                    .accessibilityLabel(segment == .adjustments ? "日程を探す" : "検討中の誘いを追加")
                }
            }
        }
        .sheet(isPresented: $showPendingCreate) {
            NewPendingInvitationSheet(palette: palette)
        }
        .sheet(item: $selectedAdjustment) { session in
            AdjustmentDetailSheet(session: session, palette: palette)
        }
        .sheet(item: $selectedInvitation) { invitation in
            PendingInvitationDetailSheet(invitation: invitation, palette: palette)
        }
        .onChange(of: store.capturedInvitationID) { _, id in
            guard let id else { return }
            store.capturedInvitationID = nil
            selectedInvitation = store.pendingInvitations.first { $0.id == id }
        }
    }

    private var manualSchedulingCard: some View {
        Button {
            store.startManualScheduling()
        } label: {
            HStack(spacing: MiraSpacing.sm) {
                Image(systemName: "calendar.badge.plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 48, height: 48)
                    .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.medium))
                VStack(alignment: .leading, spacing: 4) {
                    Text("新しい日程を探す")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text("Miraが候補を選びます。\nカレンダーで整えて送るだけ。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(palette.secondaryText)
            }
            .miraCard(palette, padding: MiraSpacing.md)
        }
        .buttonStyle(MiraPressStyle())
    }

    @ViewBuilder
    private var adjustmentList: some View {
        let active = store.adjustments.filter { segment.includes($0.status) }
        if active.isEmpty {
            EmptyStateView(
                symbol: "calendar.badge.plus",
                title: segment == .confirmed ? "確定済みの日程はありません" : "調整中の日程はありません",
                message: segment == .confirmed ? "確定した日程はここで確認できます。" : "候補日を仮押さえして、ダブルブッキングを防げます。",
                palette: palette
            )
            .miraCard(palette)
            .padding(.top, MiraSpacing.sm)
        } else {
            ForEach(active, id: \.id) { session in
                Button { selectedAdjustment = session } label: {
                    AdjustmentRow(session: session, palette: palette)
                }
                .buttonStyle(MiraPressStyle())
            }
        }
    }

    @ViewBuilder
    private var invitationList: some View {
        let active = store.pendingInvitations.filter { $0.status == .considering }
        if active.isEmpty {
            EmptyStateView(
                symbol: "tray",
                title: "検討中の誘いはありません",
                message: "届いた文面を上に貼るか、＋から誘いを一度ここへ置けます。",
                palette: palette
            )
            .miraCard(palette)
        } else {
            ForEach(active, id: \.id) { invitation in
                Button { selectedInvitation = invitation } label: {
                    PendingInvitationRow(invitation: invitation, palette: palette)
                }
                .buttonStyle(MiraPressStyle())
            }
        }
    }
}

enum AdjustmentSegment: String, CaseIterable, Identifiable {
    case adjustments
    case pending
    case confirmed

    var id: String { rawValue }
    var title: String {
        switch self {
        case .adjustments: "調整中"
        case .pending: "検討中"
        case .confirmed: "確定済み"
        }
    }

    func includes(_ status: AdjustmentStatus) -> Bool {
        switch self {
        case .adjustments: status == .draft || status == .waiting
        case .confirmed: status == .confirmed
        case .pending: false
        }
    }
}

private struct AdjustmentRow: View {
    let session: AdjustmentEntity
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: MiraRadius.small)
                    .fill(palette.adjustment)
                    .frame(width: 52, height: 52)
                Image(systemName: session.status == .confirmed ? "calendar.badge.checkmark" : "calendar.badge.clock")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
            }
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                nextAction
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(palette.secondaryText)
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var nextAction: some View {
        switch session.status {
        case .draft:
            VStack(alignment: .leading, spacing: 4) {
                Label("候補を送る", systemImage: "paperplane.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.accentSoft, in: Capsule())
                if let deadline = session.responseDeadline {
                    Text("返事期限 \(deadline.japaneseShortDate)")
                        .font(.caption2)
                        .foregroundStyle(palette.warning)
                }
            }
        case .waiting:
            VStack(alignment: .leading, spacing: 4) {
                Label("返事待ち", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.warning.opacity(0.12), in: Capsule())
                Text("返事が来たら日程を確定")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                if let deadline = session.responseDeadline {
                    Text("返事期限 \(deadline.japaneseShortDate)")
                        .font(.caption2)
                        .foregroundStyle(palette.warning)
                }
            }
        case .confirmed:
            Label("確定済み", systemImage: "checkmark.circle")
                .font(.caption2)
                .foregroundStyle(palette.success)
        case .cancelled:
            EmptyView()
        }
    }

    private var detail: String? {
        if session.status == .confirmed {
            guard let name = session.contactName, !name.isEmpty else { return nil }
            return name
        }
        return "候補 \(session.candidates.filter { $0.status == .held }.count)件" + contactSuffix
    }

    private var contactSuffix: String {
        guard let name = session.contactName, !name.isEmpty else { return "" }
        return "・\(name)"
    }
}

private struct PendingInvitationRow: View {
    let invitation: PendingInvitationEntity
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: MiraRadius.small)
                    .fill(palette.pending)
                    .frame(width: 52, height: 52)
                Image(systemName: "questionmark.bubble.fill")
                    .font(.title3)
                    .foregroundStyle(palette.primaryText)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(invitation.title)
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text(invitation.candidates.first?.startDate.japaneseShortDate ?? "日付未定")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                if let deadline = invitation.replyDeadline {
                    Text("返事は \(deadline.japaneseShortDate) まで")
                        .font(.caption2)
                        .foregroundStyle(palette.warning)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(palette.secondaryText)
        }
        .miraCard(palette, padding: MiraSpacing.sm)
        .accessibilityElement(children: .combine)
    }
}
