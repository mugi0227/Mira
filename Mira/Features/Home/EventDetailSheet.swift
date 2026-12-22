import EventKit
import SwiftUI

struct EventDetailSheet: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let originalItem: CalendarItemSnapshot
    let palette: MiraThemePalette

    private var item: CalendarItemSnapshot {
        store.items.first { $0.id == originalItem.id } ?? originalItem
    }

    @State private var selectedLoad: LoadClass
    @State private var rememberSimilar = false
    @State private var showDeleteConfirmation = false
    @State private var colorTag: EventColorTag?
    @State private var showOccupancyConfirmation = false
    @State private var occupancyWarning = ""
    @State private var occupancyPreview: CalendarItemSnapshot?
    @State private var previewedMarginIDs: Set<UUID> = []
    @State private var marginMinutes: Int
    @State private var occupiesTime: Bool
    @State private var editingLocalEvent = false
    @State private var editingDeviceEvent: DeviceEditorSelection?
    @State private var editRestriction: String?

    private struct DeviceEditorSelection: Identifiable {
        let id = UUID()
        let event: EKEvent
    }

    init(item: CalendarItemSnapshot, palette: MiraThemePalette) {
        self.originalItem = item
        self.palette = palette
        _selectedLoad = State(initialValue: item.loadClass)
        _occupiesTime = State(initialValue: item.countsAgainstWhitespace)
        _colorTag = State(initialValue: item.colorTag)
        _marginMinutes = State(initialValue: max(30, Int(item.endDate.timeIntervalSince(item.startDate) / 60)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: MiraSpacing.lg) {
                    header
                    detailCard
                    if item.kind == .confirmed {
                        VStack(alignment: .leading, spacing: MiraSpacing.xs) {
                            Button {
                                let enabled = !occupiesTime
                                guard let updated = store.occupancyConvertedSnapshot(for: item, occupiesTime: enabled) else { return }
                                if enabled {
                                    let margins = store.previewImpact(for: updated).overlappingMargins
                                    var warnings = store.eventEntryConflicts(for: updated)
                                    if !margins.isEmpty {
                                        warnings.append("消費する余白：" + margins.map(\.title).joined(separator: "、"))
                                    }
                                    occupancyWarning = warnings.joined(separator: "\n")
                                    occupancyPreview = updated
                                    previewedMarginIDs = Set(margins.map(\.id))
                                    showOccupancyConfirmation = true
                                } else if store.setOccupiesTime(itemID: item.id, to: false) {
                                    occupiesTime = false
                                    selectedLoad = item.loadClass
                                }
                            } label: {
                                HStack(spacing: MiraSpacing.md) {
                                    Text("時間を使う予定")
                                        .font(.headline)
                                    Spacer(minLength: 0)
                                    Label(occupiesTime ? "使う" : "メモ", systemImage: occupiesTime ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(palette.accent)
                                .padding(MiraSpacing.sm)
                                .frame(minHeight: 48)
                                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                            }
                            .buttonStyle(MiraPressStyle())
                            .accessibilityLabel("時間を使う予定")
                            .accessibilityValue(occupiesTime ? "オン" : "オフ")
                            .accessibilityIdentifier("eventOccupiesTime")
                            Text("オフにすると、メモとして表示し、日ごとの余白を減らしません。")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }
                        .miraCard(palette)
                    }
                    if item.kind != .margin {
                        colorCard
                    }
                    if item.kind == .confirmed && item.deviceEvent == nil {
                        quickMoveCard
                    }
                    DeviceCalendarActionView(item: item, palette: palette)
                    if occupiesTime {
                        loadCard
                    }
                    if item.kind == .margin {
                        marginCard
                        marginDurationCard
                    }
                    if item.deviceEvent == nil { deleteButton }
                }
                .padding(MiraSpacing.md)
                .padding(.bottom, MiraSpacing.xl)
            }
            .miraScreenBackground(palette)
            .navigationTitle("詳細")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                if item.kind == .confirmed || item.deviceEvent != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("編集", action: startEditing)
                            .accessibilityIdentifier("eventDetailEdit")
                    }
                }
            }
            .navigationDestination(isPresented: $editingLocalEvent) {
                LocalEventEditor(item: item, palette: palette)
            }
            .sheet(item: $editingDeviceEvent, onDismiss: {
                Task { await store.refreshDeviceCalendar(around: item.startDate, through: item.endDate) }
            }) { selection in
                DeviceEventEditor(eventStore: store.deviceCalendarService.eventStore, event: selection.event)
            }
            .alert("この予定は編集できません", isPresented: Binding(
                get: { editRestriction != nil },
                set: { if !$0 { editRestriction = nil } }
            ), presenting: editRestriction) { _ in
                Button("詳細に戻る", role: .cancel) {}
            } message: { reason in
                Text(reason)
            }
            .confirmationDialog("時間を取る予定に変更しますか？", isPresented: $showOccupancyConfirmation) {
                Button("影響を承認して変更") {
                    if store.setOccupiesTime(itemID: item.id, to: true,
                        previewedSnapshot: occupancyPreview, previewedMarginIDs: previewedMarginIDs) {
                        occupiesTime = true
                        selectedLoad = item.loadClass
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(occupancyWarning.isEmpty ? "空き時間の計算に含まれます。前後の余裕を含めて重なる余白は消費されます。" : occupancyWarning)
            }
            .confirmationDialog("この項目を削除しますか？", isPresented: $showDeleteConfirmation) {
                Button("削除", role: .destructive) {
                    store.deleteItem(id: item.id)
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
        .tint(palette.accent)
    }

    private func startEditing() {
        guard let reference = item.deviceEvent else {
            editingLocalEvent = true
            return
        }
        let service = store.deviceCalendarService
        if !service.hasAccess {
            editRestriction = "設定アプリで、Miraにカレンダーのフルアクセスを許可してください。"
        } else if let event = service.event(for: reference) {
            if event.calendar?.allowsContentModifications != true {
                editRestriction = "このiPhoneカレンダーは読み取り専用です。"
            } else if event.status == .canceled {
                editRestriction = "この予定はキャンセルされています。"
            } else if event.organizer?.isCurrentUser == false {
                editRestriction = "招待された予定は、主催者だけが編集できます。"
            } else {
                editingDeviceEvent = DeviceEditorSelection(event: event)
            }
        } else {
            editRestriction = "iPhoneカレンダーに予定が見つかりません。カレンダーを更新してからもう一度お試しください。"
        }
    }

    private var header: some View {
        VStack(spacing: MiraSpacing.sm) {
            ZStack {
                Circle()
                    .fill(headerFill)
                    .frame(width: 76, height: 76)
                    .animation(MiraMotion.quick, value: colorTag)
                Image(systemName: symbol)
                    .font(.system(size: 31, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
            }
            Text(item.title)
                .font(.title2.bold())
                .foregroundStyle(palette.primaryText)
                .multilineTextAlignment(.center)
            if item.isImportantTime {
                Label("大切な人との時間", systemImage: "heart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var headerFill: Color {
        guard item.kind != .margin else { return palette.color(for: item) }
        var preview = item
        preview.colorTag = colorTag
        return palette.color(for: preview)
    }

    private var colorCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.xs) {
            Text("色")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            EventColorPicker(selection: $colorTag, palette: palette) { tag in
                store.setColor(itemID: item.id, to: tag)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .miraCard(palette)
    }

    private var quickMoveCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.xs) {
            Text("日にちを動かす")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            HStack(spacing: MiraSpacing.xs) {
                quickMoveButton(title: "前の日へ", symbol: "chevron.left", days: -1)
                quickMoveButton(title: "次の日へ", symbol: "chevron.right", days: 1)
                quickMoveButton(title: "1週間後へ", symbol: "chevron.forward.2", days: 7)
            }
            Text("カレンダー上で予定を長押しして、別の日へドラッグすることもできます。")
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .miraCard(palette)
    }

    private func quickMoveButton(title: String, symbol: String, days: Int) -> some View {
        Button {
            let target = Calendar.mira.date(byAdding: .day, value: days, to: item.startDate) ?? item.startDate
            dismiss()
            // Let the sheet close first so a follow-up review sheet can present.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                store.moveItem(id: item.id, to: target)
            }
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.small, style: .continuous))
        }
        .buttonStyle(MiraPressStyle())
        .accessibilityIdentifier("quickMove\(days)")
    }

    private var detailCard: some View {
        VStack(spacing: MiraSpacing.sm) {
            DetailRow(symbol: "calendar", title: "日付", value: dateDescription, palette: palette)
            Divider().overlay(palette.primaryText.opacity(0.08))
            DetailRow(
                symbol: item.exactTimeKnown ? "clock" : "clock.badge.questionmark",
                title: "時間",
                value: store.calendarDisplayOptions.timeDescription(for: item),
                palette: palette
            )
            if !item.exactTimeKnown {
                Divider().overlay(palette.primaryText.opacity(0.08))
                HStack(alignment: .top, spacing: MiraSpacing.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(palette.accent)
                        .frame(width: 28)
                    Text("日付と時間帯は確定済みです。正確な集合時刻は、決まった後から雑入力でも追記できます。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            if item.bufferBeforeMinutes > 0 && !item.isAllDay {
                DetailRow(symbol: "figure.walk", title: "準備を始める目安",
                    value: item.startDate.addingTimeInterval(-Double(item.bufferBeforeMinutes) * 60)
                        .formatted(Date.FormatStyle.mira.hour().minute()), palette: palette)
            }
            if item.bufferBeforeMinutes > 0 || item.bufferAfterMinutes > 0 {
                Divider().overlay(palette.primaryText.opacity(0.08))
                DetailRow(
                    symbol: "arrow.left.and.right",
                    title: "前後の余白",
                    value: "前 \(item.bufferBeforeMinutes)分・後 \(item.bufferAfterMinutes)分",
                    palette: palette
                )
            }
        }
        .miraCard(palette)
    }

    private var dateDescription: String {
        let end = item.isAllDay ? item.endDate.addingTimeInterval(-1) : item.endDate
        return Calendar.mira.isDate(item.startDate, inSameDayAs: end)
            ? item.startDate.japaneseDayTitle
            : "\(item.startDate.japaneseDayTitle) – \(end.japaneseDayTitle)"
    }

    private var loadCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.md) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("この予定の負荷")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text(item.loadReason)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                Text(selectedLoad.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(selectedLoad >= .heavy ? palette.warning : palette.accent)
            }

            Picker("負荷", selection: $selectedLoad) {
                ForEach([LoadClass.light, .normal, .heavy], id: \.self) { load in
                    Text(load.title).tag(load)
                }
            }
            .pickerStyle(.segmented)

            Toggle("同じ予定名にも覚えておく", isOn: $rememberSimilar)
                .font(.subheadline)

            PrimaryButton(
                title: "負荷を更新",
                symbol: "checkmark",
                palette: palette,
                isDisabled: selectedLoad == item.loadClass && !rememberSimilar
            ) {
                store.correctLoad(itemID: item.id, to: selectedLoad, rememberKeyword: rememberSimilar)
                dismiss()
            }
        }
        .miraCard(palette)
    }

    private var marginCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.xs) {
            Label("守っている余白", systemImage: "shield.lefthalf.filled")
                .font(.headline)
                .foregroundStyle(palette.accent)
            Text("新しい予定と重なるときは、消す前に別の日への移動候補を出します。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
        }
        .miraCard(palette)
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            showDeleteConfirmation = true
        } label: {
            Label("削除", systemImage: "trash")
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
        .tint(palette.critical)
    }

    private var marginDurationCard: some View {
        VStack(alignment: .leading, spacing: MiraSpacing.sm) {
            Text("この枠の所要時間")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            Picker("所要時間", selection: $marginMinutes) {
                ForEach(Array(stride(from: 30, through: 24 * 60, by: 30)), id: \.self) { minutes in
                    Text(minutes % 60 == 0 ? "\(minutes / 60)時間" : (minutes < 60 ? "30分" : "\(minutes / 60)時間30分")).tag(minutes)
                }
            }
            .pickerStyle(.menu)
            Text("この1枠の時間を変更します。これから置く余白の時間は、「余白」タブの目標から設定できます。")
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
            PrimaryButton(title: "所要時間を変更", symbol: "clock", palette: palette) {
                Task {
                    await store.refreshDeviceCalendar(around: item.startDate, through: item.endDate)
                    store.rescheduleItem(id: item.id, toStart: item.startDate, durationSeconds: Double(marginMinutes) * 60)
                    dismiss()
                }
            }
        }
        .miraCard(palette)
    }

    private var symbol: String {
        if item.kind == .margin { return item.marginKind?.symbolName ?? "leaf.fill" }
        if item.kind == .confirmed && !item.countsAgainstWhitespace { return "note.text" }
        if item.kind == .birthday { return "gift.fill" }
        if item.isImportantTime { return "heart.fill" }
        return item.exactTimeKnown ? "calendar" : "clock.badge.questionmark"
    }
}

private struct DetailRow: View {
    let symbol: String
    let title: String
    let value: String
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(palette.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
