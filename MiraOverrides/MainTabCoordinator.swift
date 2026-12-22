import SwiftUI
import UIKit
import EventKit

struct MainTabView: View {
    @Environment(MiraStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    let palette: MiraThemePalette

    @State private var selectedTab: MiraTab = .home
    @State private var showSettings = false
    @State private var reminderAdjustment: AdjustmentEntity?
    @State private var reminderInvitation: PendingInvitationEntity?
    @AppStorage("mira.ui.pendingReminderDestination") private var pendingReminderRawValue = ""

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: tabSelectionBinding) {
                NavigationStack {
                    HomeView(palette: palette, onOpenSettings: { showSettings = true })
                        .navigationDestination(isPresented: $showSettings) {
                            SettingsView(palette: palette)
                                .toolbar(.visible, for: .navigationBar)
                                .anchorPreference(key: MiraOverlayLayoutKey.self, value: .bottom) {
                                    $0
                                }
                        }
                        .anchorPreference(key: MiraOverlayLayoutKey.self, value: .bottom) {
                            $0
                        }
                }
                .tabItem { Label("カレンダー", systemImage: "calendar") }
                .tag(MiraTab.home.rawValue)
                .toolbar(.visible, for: .tabBar)

                NavigationStack {
                    AdjustmentsView(palette: palette)
                        .anchorPreference(key: MiraOverlayLayoutKey.self, value: .bottom) {
                            $0
                        }
                }
                .tabItem { Label("調整", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") }
                .tag(MiraTab.adjustments.rawValue)
                .toolbar(.visible, for: .tabBar)

                NavigationStack {
                    MarginsView(palette: palette)
                        .anchorPreference(key: MiraOverlayLayoutKey.self, value: .bottom) {
                            $0
                        }
                }
                .tabItem { Label("余白", systemImage: "leaf") }
                .tag(MiraTab.margins.rawValue)
                .toolbar(.visible, for: .tabBar)

                if store.assistantEnabled {
                    MiraChatView(palette: palette)
                        .tabItem { Label("Mira", systemImage: "bubble.left.and.text.bubble.right") }
                        .tag(MiraTab.chat.rawValue)
                        .badge(chatNeedsAttention ? "" : nil as String?)
                        .toolbar(.visible, for: .tabBar)
                }
            }
            .tint(palette.accent)
        }
        .background(palette.background)
        .onReceive(NotificationCenter.default.publisher(for: .miraOpenChat)) { _ in
            openChat()
        }
        .task {
            if UserDefaults.standard.bool(forKey: MiraStore.openChatRequestKey) { openChat() }
        }
        .onChange(of: store.assistantEnabled) { _, enabled in
            if !enabled, selectedTab == .chat { selectedTab = .home }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            Task { await store.refreshDeviceCalendar() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .miraOpenReminder)) { _ in
            Task { await receivePendingReminder() }
        }
        .task(id: store.isReady) {
            if store.isReady { await receivePendingReminder() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refreshDeviceCalendar()
                    await receivePendingReminder()
                }
            }
        }
        .task(id: "\(pendingReminderRawValue):\(scenePhase == .active):\(store.isReady)") {
            await openPendingReminderWhenAvailable()
        }
        .sheet(item: Binding(
            get: { store.presentedEventForm },
            set: { store.presentedEventForm = $0 }
        )) { draft in
            NewItemSheet(palette: palette, initialDate: draft.date, draft: draft)
        }
        .sheet(item: $reminderAdjustment) { session in
            AdjustmentDetailSheet(session: session, palette: palette)
                .onAppear { acknowledgeReminder(.init(kind: .adjustment, id: session.id)) }
        }
        .sheet(item: $reminderInvitation) { invitation in
            PendingInvitationDetailSheet(invitation: invitation, palette: palette)
                .onAppear { acknowledgeReminder(.init(kind: .invitation, id: invitation.id)) }
        }
        .sheet(isPresented: schedulingPresented) {
            SchedulingModeView(palette: palette)
        }
        .sheet(isPresented: clarificationPresented) {
            ConversationClarificationSheet(palette: palette)
        }
        .sheet(isPresented: declinePresented) {
            DeclineDraftSheet(palette: palette)
        }
        .sheet(isPresented: changePreviewPresented) {
            ChangePreviewSheet(palette: palette)
        }
        .sheet(isPresented: eventCreationPresented) {
            EventCreationPreviewSheet(palette: palette)
        }
        .sheet(isPresented: rebalancePresented) {
            RebalanceProposalSheet(palette: palette)
        }
    }

    private var tabSelectionBinding: Binding<String> {
        Binding(
            get: { selectedTab.rawValue },
            set: { selection in
                guard let tab = MiraTab(rawValue: selection) else { return }
                // Tapping the calendar tab again always comes back to the calendar.
                if tab == .home, selectedTab == .home { showSettings = false }
                selectedTab = tab
            }
        )
    }

    private func openChat() {
        guard store.assistantEnabled else { return }
        selectedTab = .chat
    }

    @MainActor
    private func receivePendingReminder() async {
        guard store.isReady,
              let destination = await NotificationService.shared.consumePendingDestination() else { return }
        // Keep the route until the destination actually appears, including across a relaunch.
        pendingReminderRawValue = destination.rawValue
    }

    @MainActor
    private func openPendingReminderWhenAvailable() async {
        guard store.isReady, scenePhase == .active,
              let destination = ReminderDestination(rawValue: pendingReminderRawValue) else { return }
        var announcedWait = false
        while isReminderPresentationBlocked {
            if !announcedWait {
                store.toast = "通知を受け取りました。今の画面を閉じると開きます。"
                announcedWait = true
            }
            do { try await Task.sleep(for: .milliseconds(400)) }
            catch { return }
            guard !Task.isCancelled, scenePhase == .active,
                  pendingReminderRawValue == destination.rawValue else { return }
        }
        guard !Task.isCancelled, pendingReminderRawValue == destination.rawValue else { return }
        selectedTab = .adjustments
        switch destination.kind {
        case .adjustment:
            reminderAdjustment = store.adjustments.first { $0.id == destination.id }
            if reminderAdjustment == nil {
                store.toast = "この日程調整は完了または削除されています。"
                acknowledgeReminder(destination)
            }
        case .invitation:
            reminderInvitation = store.pendingInvitations.first { $0.id == destination.id }
            if reminderInvitation == nil {
                store.toast = "この誘いは完了または削除されています。"
                acknowledgeReminder(destination)
            }
        }
    }

    @MainActor
    private var isReminderPresentationBlocked: Bool {
        if store.activeSchedulingDraft != nil || store.activeClarification != nil ||
            store.activeDeclineDraft != nil || store.pendingChangePreview != nil ||
            store.pendingEventCreationPreview != nil || store.presentedEventForm != nil ||
            (store.isRebalanceProposalPresented && store.activeRebalanceProposal != nil) ||
            reminderAdjustment != nil || reminderInvitation != nil { return true }
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return true }
        return hasPresentedController(root)
    }

    @MainActor
    private func hasPresentedController(_ controller: UIViewController) -> Bool {
        controller.presentedViewController != nil || controller.isBeingDismissed ||
            controller.children.contains(where: { hasPresentedController($0) })
    }

    private func acknowledgeReminder(_ destination: ReminderDestination) {
        if pendingReminderRawValue == destination.rawValue { pendingReminderRawValue = "" }
    }

    private var chatNeedsAttention: Bool {
        store.hasUnreadMiraSuggestion || store.currentAssistantMessage.actionTitle != nil || store.currentAssistantMessage.mood == .warning
    }

    private var schedulingPresented: Binding<Bool> {
        Binding(
            get: { store.activeSchedulingDraft != nil },
            set: { if !$0 { store.activeSchedulingDraft = nil } }
        )
    }

    private var clarificationPresented: Binding<Bool> {
        Binding(
            get: { store.activeClarification != nil },
            set: { if !$0 { store.activeClarification = nil } }
        )
    }

    private var declinePresented: Binding<Bool> {
        Binding(
            get: { store.activeDeclineDraft != nil && !store.hostsDeclineDraftLocally },
            set: { if !$0 { store.activeDeclineDraft = nil } }
        )
    }

    private var changePreviewPresented: Binding<Bool> {
        Binding(
            get: { store.pendingChangePreview != nil },
            set: { if !$0 { store.pendingChangePreview = nil } }
        )
    }

    private var eventCreationPresented: Binding<Bool> {
        Binding(
            get: { store.pendingEventCreationPreview != nil },
            set: { if !$0 { store.pendingEventCreationPreview = nil } }
        )
    }

    private var rebalancePresented: Binding<Bool> {
        Binding(
            get: { store.isRebalanceProposalPresented && store.activeRebalanceProposal != nil },
            set: { store.isRebalanceProposalPresented = $0 }
        )
    }
}

private enum MiraTab: String {
    case home, adjustments, margins, chat
}
