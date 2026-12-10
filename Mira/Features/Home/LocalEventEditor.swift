import SwiftUI

struct LocalEventEditor: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: CalendarItemSnapshot
    let palette: MiraThemePalette

    @State private var title: String
    @State private var start: Date
    @State private var end: Date
    @State private var isAllDay: Bool
    @State private var review: ChangePreview?
    @State private var showSaveError = false
    @FocusState private var titleFocused: Bool

    init(item: CalendarItemSnapshot, palette: MiraThemePalette) {
        self.item = item
        self.palette = palette
        _title = State(initialValue: item.title)
        _start = State(initialValue: item.startDate)
        _end = State(initialValue: item.endDate)
        _isAllDay = State(initialValue: item.isAllDay)
    }

    private var validDates: Bool {
        isAllDay ? end.startOfDay() >= start.startOfDay() : end > start
    }

    var body: some View {
        Form {
            Section("タイトル") {
                TextField("予定名", text: $title)
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .accessibilityIdentifier("localEventTitle")
            }
            Section {
                Toggle("終日", isOn: $isAllDay)
                DatePicker("開始日", selection: $start, displayedComponents: .date)
                if !isAllDay {
                    DatePicker("開始時刻", selection: $start, displayedComponents: .hourAndMinute)
                        .environment(\.locale, timeLocale)
                        .accessibilityIdentifier("localEventStartTime")
                }
                DatePicker("終了日", selection: $end, displayedComponents: .date)
                if !isAllDay {
                    DatePicker("終了時刻", selection: $end, displayedComponents: .hourAndMinute)
                        .environment(\.locale, timeLocale)
                        .accessibilityIdentifier("localEventEndTime")
                }
            } header: {
                Text("日時")
            } footer: {
                if !validDates {
                    Text(isAllDay ? "終了日は開始日以降にしてください。" : "終了は開始より後にしてください。")
                        .foregroundStyle(palette.warning)
                }
            }
        }
        .datePickerStyle(.compact)
        .miraFormStyle(palette)
        .navigationTitle("予定を編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: prepareSave)
                    .disabled(!validDates || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("localEventSave")
            }
        }
        .alert("予定の変更による影響を確認", isPresented: Binding(
            get: { review != nil },
            set: { if !$0 { review = nil } }
        ), presenting: review) { preview in
            Button("影響を承認して保存") { save(preview) }
            Button("キャンセル", role: .cancel) {}
        } message: { preview in
            let margins = preview.impact.overlappingMargins.map(\.title)
            let details = preview.conflicts
                + (margins.isEmpty ? [] : ["消費する余白：" + margins.joined(separator: "、")])
                + (preview.impact.protectionLevel == .flexible ? [] : ["余白の保護ルールに影響します。"])
            Text(details.joined(separator: "\n"))
        }
        .alert("変更を保存できませんでした", isPresented: $showSaveError) {
            Button("編集に戻る", role: .cancel) {}
        } message: {
            Text("入力は残っています。予定と余白の状況を確認し、もう一度お試しください。")
        }
    }

    private var timeLocale: Locale {
        Locale(identifier: store.calendarDisplayOptions.uses24HourTime ? "ja_JP@hours=h23" : "ja_JP@hours=h12")
    }

    private func prepareSave() {
        guard let preview = store.previewLocalEventEdit(id: item.id, title: title,
            start: start, end: end, isAllDay: isAllDay) else {
            showSaveError = true
            return
        }
        if preview.conflicts.isEmpty, preview.impact.overlappingMargins.isEmpty, preview.impact.protectionLevel == .flexible {
            save(preview)
        } else {
            review = preview
        }
    }

    private func save(_ preview: ChangePreview) {
        if store.saveLocalEventEdit(preview) {
            dismiss()
        } else {
            showSaveError = true
        }
    }
}
