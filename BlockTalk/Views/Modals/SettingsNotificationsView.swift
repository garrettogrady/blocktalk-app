import SwiftUI

struct SettingsNotificationsView: View {
    @Environment(AppState.self) private var appState

    // Local cache (AppStorage) — also the offline fallback
    @AppStorage("notif_master") private var masterEnabled = true
    @AppStorage("notif_replies") private var repliesEnabled = true
    @AppStorage("notif_repliedTo") private var repliedToEnabled = true
    @AppStorage("notif_manuallyFollowed") private var manuallyFollowed = true
    @AppStorage("notif_dailyPrompt") private var dailyPromptEnabled = true
    @AppStorage("notif_authority") private var authorityEnabled = true
    @AppStorage("notif_votes") private var votesEnabled = true
    @AppStorage("notif_moderation") private var moderationEnabled = true

    @State private var loaded = false
    @State private var showPushAsk = false

    /// Whether this phone will actually deliver a push. While it won't, every
    /// switch shows off (whatever is saved), and tapping one starts the ask.
    private var deviceOn: Bool { pushManager.permissionState == .granted }

    /// A switch that reads off while the phone has push off. The saved choice
    /// underneath is untouched, so it comes back when push is turned on.
    private func gated(_ saved: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { deviceOn && saved.wrappedValue },
            set: { newValue in
                if deviceOn { saved.wrappedValue = newValue } else { showPushAsk = true }
            }
        )
    }
    private let service = NotificationPreferencesService()

    var body: some View {
        List {
            if !deviceOn {
                Section {
                    HStack(spacing: BTSpacing.md) {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.btWarn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Push notifications are off on this phone")
                                .font(BTFont.bodySemibold(size: 13)).foregroundStyle(Color.btText)
                            Text("Turn it on to use these switches.")
                                .font(BTFont.body(size: 12)).foregroundStyle(Color.btText2)
                        }
                        Spacer(minLength: 0)
                        Button(pushManager.permissionState == .denied ? "Settings" : "Turn on") {
                            showPushAsk = true
                        }
                        .font(BTFont.bodyBold(size: 12))
                        .foregroundStyle(Color.btOnAccent)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.btLime)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(Color.btWarn.opacity(0.08))
            }

            // Master switch
            Section {
                Toggle(isOn: gated($masterEnabled)) {
                    Text("Push notifications")
                        .font(BTFont.bodyMedium(size: 15))
                        .foregroundStyle(Color.btText)
                }
                .tint(Color.btLime)
            } footer: {
                Text("These switches control push notifications. You'll still see everything inside the app.")
                    .font(BTFont.body(size: 12))
                    .foregroundStyle(Color.btText3)
            }
            .listRowBackground(Color.btSurface)
            .listRowSeparatorTint(Color.btLine)

            if masterEnabled || !deviceOn {
                // For Your Posts
                Section {
                    Toggle(isOn: gated($repliesEnabled)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Replies")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("When someone replies to your post or your comment")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)

                    Toggle(isOn: gated($votesEnabled)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Upvotes")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("When people upvote your post or comment")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)
                } header: {
                    Text("FOR YOUR POSTS AND COMMENTS")
                        .font(BTFont.mono(size: 11))
                        .foregroundStyle(Color.btText3)
                }
                .listRowBackground(Color.btSurface)
                .listRowSeparatorTint(Color.btLine)

                // For Posts You Follow
                Section {
                    Toggle(isOn: gated($repliedToEnabled)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Replied-to")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("Other replies on posts you commented on")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)

                    Toggle(isOn: gated($manuallyFollowed)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Manually followed")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("Posts you subscribed to with the bell")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)
                } header: {
                    Text("FOR POSTS YOU FOLLOW")
                        .font(BTFont.mono(size: 11))
                        .foregroundStyle(Color.btText3)
                }
                .listRowBackground(Color.btSurface)
                .listRowSeparatorTint(Color.btLine)

                // For Your Account
                Section {
                    Toggle(isOn: gated($dailyPromptEnabled)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Weekly prompt")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("When a new prompt goes live")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)

                    Toggle(isOn: gated($authorityEnabled)) {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Level ups")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("When you reach a new Authority level")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                    }
                    .tint(Color.btLime)

                    HStack {
                        VStack(alignment: .leading, spacing: BTSpacing.xs) {
                            Text("Moderation")
                                .font(BTFont.bodyMedium(size: 15))
                                .foregroundStyle(Color.btText)
                            Text("Always on for account safety")
                                .font(BTFont.body(size: 12))
                                .foregroundStyle(Color.btText3)
                        }
                        Spacer()
                        Text("LOCKED ON")
                            .font(BTFont.mono(size: 10))
                            .foregroundStyle(Color.btText3)
                            .padding(.horizontal, BTSpacing.sm)
                            .padding(.vertical, BTSpacing.xs)
                            .background(Color.btSurface2)
                            .cornerRadius(BTRadius.sm)
                    }
                } header: {
                    Text("FOR YOUR ACCOUNT")
                        .font(BTFont.mono(size: 11))
                        .foregroundStyle(Color.btText3)
                }
                .listRowBackground(Color.btSurface)
                .listRowSeparatorTint(Color.btLine)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.btBg)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await loadFromServer() }
        .sheet(isPresented: $showPushAsk) { PushPermissionSheet(general: true) }
        .onChange(of: masterEnabled) { _, _ in debounceSave() }
        .onChange(of: repliesEnabled) { _, _ in debounceSave() }
        .onChange(of: repliedToEnabled) { _, _ in debounceSave() }
        .onChange(of: manuallyFollowed) { _, _ in debounceSave() }
        .onChange(of: dailyPromptEnabled) { _, _ in debounceSave() }
        .onChange(of: authorityEnabled) { _, _ in debounceSave() }
        .onChange(of: votesEnabled) { _, _ in debounceSave() }
    }

    private func loadFromServer() async {
        guard let userId = appState.currentUser?.id else { return }
        if let prefs = try? await service.fetch(userId: userId) {
            masterEnabled = prefs.masterEnabled
            repliesEnabled = prefs.replies
            repliedToEnabled = prefs.repliedTo
            manuallyFollowed = prefs.manuallyFollowed
            dailyPromptEnabled = prefs.weeklyPrompt
            authorityEnabled = prefs.authority
            votesEnabled = prefs.votes
        }
        loaded = true
    }

    @State private var saveTask: Task<Void, Never>?

    private func debounceSave() {
        guard loaded, let userId = appState.currentUser?.id else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            let prefs = NotificationPreferences(
                userId: userId,
                masterEnabled: masterEnabled,
                replies: repliesEnabled,
                repliedTo: repliedToEnabled,
                manuallyFollowed: manuallyFollowed,
                weeklyPrompt: dailyPromptEnabled,
                authority: authorityEnabled,
                votes: votesEnabled
            )
            try? await service.upsert(prefs)
        }
    }
}

/// The in-app push switches, as last seen on this phone. Lets the bell and the
/// You tab tell the truth without a network call. Synced at sign-in and whenever
/// the switches screen loads or saves; cleared at sign-out so the next account
/// on this phone does not inherit them.
enum NotificationPrefsCache {
    private static let keys = ["notif_master", "notif_replies", "notif_repliedTo", "notif_manuallyFollowed",
                               "notif_dailyPrompt", "notif_authority", "notif_votes"]

    private static func isOn(_ key: String, _ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// BlockTalk's own master switch.
    static func masterOn(defaults: UserDefaults = .standard) -> Bool { isOn("notif_master", defaults) }

    /// Would a post followed with the bell send a push, as far as the in-app
    /// switches go? (The phone's own permission is checked separately.)
    static func followedPostsPush(defaults: UserDefaults = .standard) -> Bool {
        masterOn(defaults: defaults) && isOn("notif_manuallyFollowed", defaults)
    }

    static func store(_ prefs: NotificationPreferences, defaults: UserDefaults = .standard) {
        defaults.set(prefs.masterEnabled, forKey: "notif_master")
        defaults.set(prefs.replies, forKey: "notif_replies")
        defaults.set(prefs.repliedTo, forKey: "notif_repliedTo")
        defaults.set(prefs.manuallyFollowed, forKey: "notif_manuallyFollowed")
        defaults.set(prefs.weeklyPrompt, forKey: "notif_dailyPrompt")
        defaults.set(prefs.authority, forKey: "notif_authority")
        defaults.set(prefs.votes, forKey: "notif_votes")
    }

    static func reset(defaults: UserDefaults = .standard) {
        keys.forEach { defaults.removeObject(forKey: $0) }
    }

    /// Pull the account's saved switches onto this phone.
    static func sync(userId: UUID) async {
        if let prefs = try? await NotificationPreferencesService().fetch(userId: userId) {
            store(prefs)
        }
    }

    /// Turn the master switch back on, here and on the server.
    static func turnMasterOn(userId: UUID) async {
        UserDefaults.standard.set(true, forKey: "notif_master")
        let service = NotificationPreferencesService()
        guard var prefs = try? await service.fetch(userId: userId) else { return }
        prefs.masterEnabled = true
        try? await service.upsert(prefs)
    }
}

#Preview {
    NavigationStack {
        SettingsNotificationsView()
            .environment(AppState())
    }
    .preferredColorScheme(.dark)
}
