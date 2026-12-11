import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Moves plans out of another calendar by reading screenshots or photos of
/// it (PC Yahoo!カレンダー works best: titles are never cut off).
struct LegacyImportView: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let palette: MiraThemePalette

    private enum Phase: Equatable {
        case choose
        case reading(done: Int, total: Int)
        case review
        case finished(count: Int)
    }

    @State private var phase: Phase = .choose
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showGeminiSettings = false
    @State private var candidates: [ImportCandidate] = []
    @State private var failures: [String] = []
    @State private var hasKey = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .miraScreenBackground(palette)
            .navigationTitle("カレンダーの引っ越し")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showGeminiSettings = true } label: { Image(systemName: "key.fill") }
                        .accessibilityLabel("Geminiの設定")
                }
            }
            .onAppear {
                hasKey = store.canReadCalendarImages
                #if DEBUG
                loadUITestReviewFixtureIfNeeded()
                #endif
            }
            .sheet(isPresented: $showGeminiSettings, onDismiss: { hasKey = store.canReadCalendarImages }) {
                GeminiSettingsSheet(palette: palette)
            }
            .onChange(of: pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task { await readPhotos(items) }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await readFiles(urls) } }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .choose: chooser
        case .reading(let done, let total): reading(done: done, total: total)
        case .review: review
        case .finished(let count): finished(count)
        }
    }

    // MARK: - Choose

    private var chooser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiraSpacing.lg) {
                VStack(alignment: .leading, spacing: MiraSpacing.xs) {
                    Text("前のカレンダーの予定を、写真から引っ越し")
                        .font(.title3.bold())
                        .foregroundStyle(palette.primaryText)
                    Text("カレンダー画面のスクショや、PC画面を撮った写真を選ぶと、Miraが予定・メモ・余白を自動で仕分けて読み取ります。追加する前に、ひとつずつ確認・変更できます。")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: MiraSpacing.sm) {
                    tip("1", "PC版のYahoo!カレンダーを月表示で開く（予定名が省略されません）")
                    tip("2", "1か月ずつ、画面全体が入るように撮る。斜めでもOK")
                    tip("3", "何枚でもまとめて選べます")
                }
                .miraCard(palette)

                if !hasKey {
                    Button { showGeminiSettings = true } label: {
                        Label("設定の「アカウント」でサインインしてね（または右上🔑で自分のキー）", systemImage: "person.crop.circle.badge.questionmark")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.warning.opacity(0.15), in: RoundedRectangle(cornerRadius: MiraRadius.small))
                    }
                    .foregroundStyle(palette.warning)
                }

                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 24, matching: .images) {
                    Label("写真・スクショを選ぶ", systemImage: "photo.on.rectangle.angled")
                        .font(.headline)
                        .foregroundStyle(palette.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(palette.accent, in: RoundedRectangle(cornerRadius: MiraRadius.medium))
                }
                .disabled(!hasKey)
                .accessibilityIdentifier("importPickPhotos")

                Button { showFileImporter = true } label: {
                    Label("PDF・画像ファイルを選ぶ", systemImage: "doc.richtext")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: MiraRadius.medium))
                }
                .foregroundStyle(palette.accent)
                .disabled(!hasKey)

                Text(store.account?.premium == true
                     ? "プレミアム：画像はMiraのサーバー経由でGeminiに読み取られます。予定はこのiPhoneの中だけに保存されます。"
                     : "画像はGoogleのGeminiに送られて読み取られます。予定はこのiPhoneの中だけに保存されます。")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(MiraSpacing.md)
        }
    }

    private func tip(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: MiraSpacing.sm) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.onAccent)
                .frame(width: 22, height: 22)
                .background(palette.accent, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Reading

    private func reading(done: Int, total: Int) -> some View {
        VStack(spacing: MiraSpacing.md) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(palette.accent)
                .frame(maxWidth: 240)
            Text("\(done) / \(total)枚 読み取り中…")
                .font(.headline.monospacedDigit())
                .foregroundStyle(palette.primaryText)
            Text("1枚に数十秒かかることがあります")
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
        }
        .padding(MiraSpacing.lg)
    }

    private func readPhotos(_ items: [PhotosPickerItem]) async {
        var images: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                images.append(contentsOf: ImportImagePreparer.jpegs(fromImageData: data))
            }
        }
        pickedPhotos = []
        await read(images)
    }

    private func readFiles(_ urls: [URL]) async {
        var images: [Data] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if url.pathExtension.lowercased() == "pdf" {
                images.append(contentsOf: ImportImagePreparer.jpegs(fromPDF: url))
            } else if let data = try? Data(contentsOf: url) {
                images.append(contentsOf: ImportImagePreparer.jpegs(fromImageData: data))
            }
        }
        await read(images)
    }

    private func read(_ images: [Data]) async {
        guard !images.isEmpty else {
            failures = ["画像を読み込めませんでした"]
            return
        }
        failures = []
        var found: [ImportCandidate] = []
        for (index, image) in images.enumerated() {
            phase = .reading(done: index, total: images.count)
            do {
                found += try await store.readCalendarImage(image, sourceIndex: index)
            } catch {
                failures.append("\(index + 1)枚目：\(error.localizedDescription)")
            }
        }
        let colored = found.sorted { $0.start < $1.start }.map { candidate -> ImportCandidate in
            var value = candidate
            if value.kind.calendarItemKind != .margin {
                value.colorTag = store.suggestedColor(forTitle: candidate.title) ?? store.colorProfile.fallbackColor
            }
            return value
        }
        candidates = ImportCandidateBuilder.markDuplicates(colored, existing: store.items)
        phase = candidates.isEmpty && !failures.isEmpty ? .choose : .review
        if candidates.isEmpty && failures.isEmpty { failures = ["予定が見つかりませんでした"] }
    }

    // MARK: - Review

    private var review: some View {
        List {
            if !failures.isEmpty {
                Section {
                    ForEach(failures, id: \.self) { failure in
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.warning)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(selectedCount)件を追加 / 全\(candidates.count)件")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(allSelected ? "全部外す" : "全部選ぶ") { toggleAll() }
                            .font(.subheadline)
                    }
                    if !kindBreakdownText.isEmpty {
                        Text(kindBreakdownText)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            } footer: {
                Text("すでにある予定と同じものは最初から外してあります。種別（予定・メモ・余白）や色は各行から変えられます。")
            }
            ForEach(groupedDays, id: \.self) { day in
                Section(day.japaneseShortDate) {
                    ForEach($candidates) { $candidate in
                        if Calendar.mira.isDate(candidate.start, inSameDayAs: day) {
                            ImportCandidateRow(candidate: $candidate, palette: palette)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Button {
                    let added = store.importCandidates(candidates)
                    phase = .finished(count: added)
                } label: {
                    Text("\(selectedCount)件をカレンダーに追加")
                        .font(.headline)
                        .foregroundStyle(palette.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(
                            selectedCount > 0 ? palette.accent : palette.secondaryText.opacity(0.4),
                            in: RoundedRectangle(cornerRadius: MiraRadius.medium)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MiraRadius.medium))
                }
                .buttonStyle(.plain)
                .disabled(selectedCount == 0)
                .accessibilityIdentifier("importCommit")
            }
            .padding(MiraSpacing.md)
            .background(.bar)
        }
    }

    private var groupedDays: [Date] {
        var days: [Date] = []
        for candidate in candidates {
            let day = Calendar.mira.startOfDay(for: candidate.start)
            if days.last != day && !days.contains(day) { days.append(day) }
        }
        return days
    }

    private var selectedCount: Int { candidates.filter(\.isSelected).count }
    private var allSelected: Bool { !candidates.isEmpty && candidates.allSatisfy(\.isSelected) }

    private var kindBreakdownText: String {
        let selected = candidates.filter(\.isSelected)
        guard !selected.isEmpty else { return "" }
        let eventCount = selected.filter { $0.kind == .event }.count
        let memoCount = selected.filter { $0.kind == .memo }.count
        let marginCount = selected.filter { if case .margin = $0.kind { true } else { false } }.count
        let birthdayCount = selected.filter { $0.kind == .birthday }.count
        var parts: [String] = []
        if eventCount > 0 { parts.append("予定 \(eventCount)") }
        if memoCount > 0 { parts.append("メモ \(memoCount)") }
        if marginCount > 0 { parts.append("余白 \(marginCount)") }
        if birthdayCount > 0 { parts.append("誕生日 \(birthdayCount)") }
        return parts.joined(separator: "・")
    }

    private func toggleAll() {
        let target = !allSelected
        for index in candidates.indices { candidates[index].isSelected = target }
    }

    #if DEBUG
    private func loadUITestReviewFixtureIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ui-testing"),
              arguments.contains("-ui-import-review"),
              phase == .choose,
              candidates.isEmpty else { return }
        let page = ExtractedCalendarPage(events: [
            .init(title: "歯医者", date: "2026-09-10", startTime: "14:00", endTime: "15:00", allDay: false, kind: "event", confidence: 0.95),
            .init(title: "新刊発売日", date: "2026-09-10", allDay: true, kind: "memo", confidence: 0.92),
            .init(title: "何もしない・休息", date: "2026-09-11", allDay: true, kind: "margin", marginKind: "rest", confidence: 0.90),
            .init(title: "母の誕生日", date: "2026-09-11", allDay: true, kind: "birthday", confidence: 0.95),
            .init(title: "有馬記念", date: "2026-09-12", startTime: "15:40", allDay: false, kind: "memo", confidence: 0.50)
        ])
        let built = ImportCandidateBuilder.candidates(from: page, sourceIndex: 0).map { candidate -> ImportCandidate in
            var value = candidate
            if value.kind.calendarItemKind != .margin {
                value.colorTag = store.suggestedColor(forTitle: candidate.title) ?? store.colorProfile.fallbackColor
            }
            return value
        }
        candidates = ImportCandidateBuilder.markDuplicates(built, existing: store.items)
        phase = .review
    }
    #endif

    // MARK: - Finished

    private func finished(_ count: Int) -> some View {
        VStack(spacing: MiraSpacing.md) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(palette.success)
            Text("\(count)件を引っ越しました")
                .font(.title3.bold())
                .foregroundStyle(palette.primaryText)
            Text("間違いがあれば、画面下の「取り消す」でまとめて戻せます。続けて別の月も取り込めます。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
            Button("続けて取り込む") {
                candidates = []
                failures = []
                phase = .choose
            }
            .font(.headline)
            .frame(minHeight: 44)
            Button("閉じる") { dismiss() }
                .frame(minHeight: 44)
        }
        .padding(MiraSpacing.lg)
    }
}

private struct ImportCandidateRow: View {
    @Environment(MiraStore.self) private var store
    @Binding var candidate: ImportCandidate
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: MiraSpacing.sm) {
            Button {
                candidate.isSelected.toggle()
            } label: {
                Image(systemName: candidate.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(candidate.isSelected ? palette.accent : palette.secondaryText)
                    .frame(width: 32, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(candidate.isSelected ? "追加する" : "追加しない")

            VStack(alignment: .leading, spacing: 5) {
                TextField("予定名", text: $candidate.title)
                    .font(.subheadline.weight(.semibold))
                Text(timeText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
                HStack(spacing: 6) {
                    kindMenu
                    if candidate.kind == .event && candidate.isImportantTime {
                        badge("大切な時間", palette.important)
                    }
                    if let duplicate = candidate.duplicateOf {
                        badge("登録済み：\(duplicate)", palette.secondaryText)
                    }
                    if candidate.needsReview {
                        badge("要確認", palette.warning)
                    }
                }
            }

            Spacer(minLength: 0)

            if candidate.kind.calendarItemKind != .margin {
                Menu {
                    ForEach(EventColorTag.allCases) { tag in
                        Button(store.label(for: tag).map { "\($0)（\(tag.title)）" } ?? tag.title) { candidate.colorTag = tag }
                    }
                    Button("色なし") { candidate.colorTag = nil }
                } label: {
                    Circle()
                        .fill(candidate.colorTag.map(palette.swatch(for:)) ?? palette.secondaryText.opacity(0.2))
                        .overlay { Circle().strokeBorder(palette.primaryText.opacity(0.2), lineWidth: 1) }
                        .frame(width: 26, height: 26)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("色：\(candidate.colorTag.map(store.displayName(for:)) ?? "なし")")
            } else {
                Image(systemName: candidate.kind.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.success)
                    .frame(width: 26, height: 26)
                    .background(palette.success.opacity(0.14), in: Circle())
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .opacity(candidate.isSelected ? 1 : 0.55)
    }

    private var kindMenu: some View {
        Menu {
            Button {
                applyKind(.event)
            } label: {
                Label("予定（時間を使う）", systemImage: "calendar")
            }
            Button {
                applyKind(.memo)
            } label: {
                Label("メモ（時間を取らない）", systemImage: "note.text")
            }
            Menu {
                ForEach(MarginKind.userSelectableCases) { marginKind in
                    Button {
                        applyKind(.margin(marginKind))
                    } label: {
                        Label(marginKind.title, systemImage: marginKind.symbolName)
                    }
                }
            } label: {
                Label("余白", systemImage: "leaf.fill")
            }
            Button {
                applyKind(.birthday)
            } label: {
                Label("誕生日", systemImage: "gift.fill")
            }
            if candidate.kind == .event {
                Divider()
                Button {
                    candidate.isImportantTime.toggle()
                } label: {
                    Label(
                        candidate.isImportantTime ? "大切な人との時間を外す" : "大切な人との時間にする",
                        systemImage: candidate.isImportantTime ? "heart.slash" : "heart.fill"
                    )
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: candidate.kind.symbolName)
                Text(candidate.kind.title)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(kindColor)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(kindColor.opacity(0.13), in: Capsule())
        }
        .accessibilityLabel("種別：\(candidate.kind.title)")
        .accessibilityIdentifier("importKind-\(candidate.title)")
    }

    private var kindColor: Color {
        switch candidate.kind {
        case .event: palette.accent
        case .memo: palette.secondaryText
        case .margin: palette.success
        case .birthday: palette.important
        }
    }

    private func applyKind(_ newKind: ImportCandidateKind) {
        candidate.kind = newKind
        if newKind != .event {
            candidate.isImportantTime = false
        }
        if newKind == .birthday {
            let start = Calendar.mira.startOfDay(for: candidate.start)
            candidate.start = start
            candidate.end = Calendar.mira.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            candidate.isAllDay = true
        }
        if newKind.calendarItemKind == .margin {
            candidate.colorTag = nil
        } else if candidate.colorTag == nil {
            candidate.colorTag = store.suggestedColor(forTitle: candidate.title) ?? store.colorProfile.fallbackColor
        }
    }

    private var timeText: String {
        let calendar = Calendar.mira
        let lastDay = candidate.end.addingTimeInterval(-1)
        let span = calendar.isDate(candidate.start, inSameDayAs: lastDay) ? "" : "〜\(lastDay.japaneseShortDate)"
        if candidate.isAllDay { return "終日\(span)" }
        let style = Date.FormatStyle.mira.hour().minute()
        return "\(candidate.start.formatted(style))–\(candidate.end.formatted(style))\(span)"
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

// PERSONAL BUILD ONLY — remove before submitting to the App Store.
struct GeminiSettingsSheet: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let palette: MiraThemePalette

    @State private var key = ""
    @State private var model = GeminiSettingsStore.shared.model
    @State private var message: String?
    @State private var hasKey = GeminiSettingsStore.shared.hasKey

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(hasKey ? "保存済み（変更するときだけ入力）" : "APIキー", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("モデル", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Gemini")
                } footer: {
                    Text("キーはこのiPhoneのキーチェーンにだけ保存されます。モデルの初期値は \(GeminiSettingsStore.defaultModel) です。")
                }
                Section {
                    Toggle("ミラ用の色ルール", isOn: Binding(
                        get: { store.colorProfile == .mira },
                        set: { store.setColorProfile($0 ? .mira : .standard) }
                    ))
                } footer: {
                    Text("ふだんはアカウントで自動的に切り替わります。この端末で試すとき用です。")
                }
                if hasKey {
                    Section {
                        Button("保存したキーを削除", role: .destructive) {
                            GeminiSettingsStore.shared.removeKey()
                            hasKey = false
                        }
                    }
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(palette.warning)
                }
            }
            .navigationTitle("Geminiの設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        GeminiSettingsStore.shared.setModel(model)
                        if !key.isEmpty {
                            guard GeminiSettingsStore.shared.saveKey(key) else {
                                message = "キーを保存できませんでした。形式を確認してね。"
                                return
                            }
                        }
                        dismiss()
                    }
                }
            }
        }
        .tint(palette.accent)
    }
}
