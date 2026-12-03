import SwiftUI
import UIKit

/// Lets an outside AI agent (Meta's Muse, or any MCP client) read the schedule
/// and 余白 through the Mira server and send proposals back to the chat.
struct MuseSettingsView: View {
    @Environment(MiraStore.self) private var store
    let palette: MiraThemePalette

    @State private var isEnabled = MuseBridgeService.isEnabled
    @State private var status: MuseBridgeService.Status?
    @State private var connection: MuseBridgeService.Connection?
    @State private var isWorking = false
    @State private var confirmsNewKey = false

    private var isAvailable: Bool {
        store.account?.premium == true && MiraAccountService.shared.serverURL != nil
    }

    var body: some View {
        Form {
            if !isAvailable {
                Section {
                    Text("アカウント画面でプレミアムのアカウントにサインインすると使えます。")
                        .foregroundStyle(palette.secondaryText)
                }
                .listRowBackground(palette.surface)
            } else {
                Section {
                    Toggle("予定と余白をMuseと共有する", isOn: $isEnabled)
                        .onChange(of: isEnabled) { _, value in
                            MuseBridgeService.isEnabled = value
                            if value { Task { await syncNow() } }
                        }
                } footer: {
                    Text("オンにすると、前後約3か月の予定と余白のタイトル・時間、余白目標の進み具合がMiraサーバーに送られ、つないだAIから読めるようになります。AIは予定を直接変えられません。提案はMiraのチャットに届き、入れるかどうかはあなたが決めます。")
                }
                .listRowBackground(palette.surface)

                Section {
                    if let connection {
                        copyRow(title: "MCPのURL", value: connection.endpoint)
                        copyRow(title: "接続キー（この画面を閉じると二度と表示されません）", value: connection.key)
                    }
                    Button(status?.connected == true ? "新しい接続キーを発行" : "接続キーを発行") {
                        if status?.connected == true { confirmsNewKey = true } else { Task { await issueKey() } }
                    }
                    if status?.connected == true {
                        Button("接続を止める", role: .destructive) { Task { await revoke() } }
                    }
                } header: {
                    Text("つなぎ方")
                } footer: {
                    Text("MuseなどのAIに、MCPのURLを伝え、認証には接続キーをBearerトークンとして渡します。新しいキーを発行すると古いキーは使えなくなります。")
                }
                .listRowBackground(palette.surface)

                Section("状態") {
                    LabeledContent("接続", value: status?.connected == true ? "キー発行済み" : "未接続")
                    LabeledContent("最終同期", value: lastSyncText)
                    Button("今すぐ同期") { Task { await syncNow() } }
                        .disabled(!isEnabled)
                }
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .miraScreenBackground(palette)
        .navigationTitle("Museとつなぐ")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isWorking { ProgressView() } }
        .task { await loadStatus() }
        .confirmationDialog("新しいキーを発行すると、いまつないでいるAIは使えなくなります。", isPresented: $confirmsNewKey, titleVisibility: .visible) {
            Button("新しいキーを発行") { Task { await issueKey() } }
        }
    }

    private var lastSyncText: String {
        guard let date = store.lastMuseSyncAt else { return "まだありません" }
        return date.formatted(Date.FormatStyle.mira.month().day().hour().minute())
    }

    private func copyRow(title: String, value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            store.toast = "コピーしました"
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title)（タップでコピー）")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                Text(value)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
    }

    private func loadStatus() async {
        guard isAvailable else { return }
        status = try? await MuseBridgeService().status()
    }

    private func issueKey() async {
        isWorking = true
        defer { isWorking = false }
        do {
            connection = try await MuseBridgeService().issueKey()
            await loadStatus()
        } catch {
            store.toast = error.localizedDescription
        }
    }

    private func revoke() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await MuseBridgeService().revokeKey()
            connection = nil
            await loadStatus()
            store.toast = "接続を止めました"
        } catch {
            store.toast = error.localizedDescription
        }
    }

    private func syncNow() async {
        isWorking = true
        defer { isWorking = false }
        await store.syncMuseBridge(force: true)
        await loadStatus()
    }
}
