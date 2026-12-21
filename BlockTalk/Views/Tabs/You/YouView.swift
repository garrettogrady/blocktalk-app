import SwiftUI

struct YouView: View {
    @Environment(AppState.self) private var appState
    @Environment(OfflineStore.self) private var offline
    @Environment(NotificationStore.self) private var notifications
    @State private var showNotifications = false
    @State private var showSettings = false
    @State private var showFeedback = false
    #if DEBUG
    @State private var demoOpened = false
    @State private var showHowItWorksDemo = false
    #endif
    @State private var postCount = 0
    @State private var replyCount = 0
    @State private var totalScore = 0
    @State private var downvoteCount = 0
    /// Level to celebrate with the one-time banner, if any.
    @State private var pendingLevelUp: AuthorityLevel?
    /// Set when the Day One banner's X is tapped, so it leaves right away.
    @State private var dayOneDismissed = false

    private var showDayOneBanner: Bool {
        guard !dayOneDismissed, let user = appState.currentUser else { return false }
        return DayOneBannerTracker.shouldShow(userId: user.id, earlyMember: user.earlyMember)
    }

    var body: some View {
        @Bindable var appState = appState
        NavigationStack {
            ScrollView {
                VStack(spacing: BTSpacing.xxl) {
                    // One-time banners above the identity card: Day One (once
                    // ever), then level-up (once per level). Each is dismissed
                    // on its own.
                    if showDayOneBanner || pendingLevelUp != nil {
                        VStack(spacing: BTSpacing.md) {
                            if showDayOneBanner {
                                DayOneBanner {
                                    if let user = appState.currentUser {
                                        DayOneBannerTracker.markDismissed(userId: user.id)
                                    }
                                    withAnimation { dayOneDismissed = true }
                                }
                                .transition(.opacity)
                            }
                            if let level = pendingLevelUp {
                                LevelUpBanner(level: level) {
                                    if let user = appState.currentUser, let aura = user.aura {
                                        LevelUpTracker.markSeen(userId: user.id, aura: aura)
                                    }
                                    withAnimation { pendingLevelUp = nil }
                                }
                                .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, BTSpacing.lg)
                    }

                    // Identity strip
                    if let user = appState.currentUser {
                        IdentityStrip(user: user, postCount: postCount, replyCount: replyCount,
                                      totalScore: totalScore, downvoteCount: downvoteCount,
                                      homeShortCode: appState.homeNeighborhood?.shortCode)
                            .padding(.horizontal, BTSpacing.lg)
                    }

                    // Notifications: always second, right under the identity, so
                    // it never moves. Unread shows as a lime edge and a count.
                    notificationsCard
                        .padding(.horizontal, BTSpacing.lg)

                    // Reminder while push is off (hidden once it's on)
                    PushNudgeRow()
                        .padding(.horizontal, BTSpacing.lg)

                    // Authority card (tier name in display type, progress, levels left)
                    if let aura = appState.currentUser?.aura {
                        AuthorityCard(aura: aura) { appState.showAuthorityPage = true }
                            .padding(.horizontal, BTSpacing.lg)
                    }

                    // Settings + Feedback — visible on landing (not buried under
                    // the Personal Board scroll)
                    quickActionsRow
                        .padding(.horizontal, BTSpacing.lg)

                    // Personal board — posts run full-width like the Feed (the board
                    // pads its own header/empty state); don't wrap it in horizontal padding.
                    PersonalBoard()

                    Spacer(minLength: BTSpacing.xxxl)
                }
                .padding(.top, BTSpacing.md)
            }
            .background(Color.btBg)
            .toolbar(.hidden, for: .navigationBar)
            // Personal Board rows push Post Detail onto THIS stack, so the
            // detail's back button returns to the You tab.
            .navigationDestination(for: Post.self) { post in
                PostDetailView(post: post)
            }
            .navigationDestination(isPresented: $appState.showAuthorityPage) {
                AuthorityView()
            }
            // onAppear so stats + notifications also refresh when you return to
            // the tab (e.g. after posting), not just on first launch.
            .onAppear {
                #if DEBUG
                // Simulator demo: open straight to a screen for a look.
                if FeedDemo.isOn, !demoOpened {
                    demoOpened = true
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("-feedDemoNotifications") {
                        Task {
                            if let id = appState.currentUser?.id { await notifications.load(userId: id) }
                            showNotifications = true
                        }
                    }
                    if args.contains("-feedDemoHowItWorks") { showHowItWorksDemo = true }
                }
                #endif
                Task {
                    await loadStats()
                    await refreshAura()
                    if let userId = appState.currentUser?.id {
                        await notifications.load(userId: userId)
                    }
                }
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsView()
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    SettingsHubView()
                }
            }
            .sheet(isPresented: $showFeedback) {
                FeedbackView()
            }
            #if DEBUG
            .sheet(isPresented: $showHowItWorksDemo) {
                NavigationStack { HowBlockTalkWorksView() }
            }
            #endif
        }
    }

    // MARK: - Notifications Card

    private var hasUnread: Bool { notifications.unreadCount > 0 }

    private var notificationsCard: some View {
        Button {
            showNotifications = true
        } label: {
            VStack(alignment: .leading, spacing: BTSpacing.md) {
                HStack(spacing: BTSpacing.sm) {
                    Image(systemName: hasUnread ? "bell.badge.fill" : "bell.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(hasUnread ? Color.btLime : Color.btText2)
                    Text("Notifications")
                        .font(BTFont.bodySemibold(size: 16))
                        .foregroundStyle(Color.btText)
                    if hasUnread {
                        Text("\(notifications.unreadCount) NEW")
                            .font(BTFont.monoBold(size: 9))
                            .foregroundStyle(Color.btOnAccent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.btPink).clipShape(Capsule())
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.btText3)
                }

                if notifications.items.isEmpty {
                    Text(notifications.loadFailed ? "Couldn't load notifications. Pull to refresh or reopen the tab." : "No notifications yet. You'll hear when someone replies or votes.")
                        .font(BTFont.body(size: 13))
                        .foregroundStyle(Color.btText3)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(notifications.items.prefix(2)) { notif in
                        HStack(alignment: .top, spacing: BTSpacing.sm) {
                            Circle()
                                .fill(notif.unread ? Color.btLime : Color.clear)
                                .frame(width: 6, height: 6)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(notif.title)
                                    .font(BTFont.bodySemibold(size: 13))
                                    .foregroundStyle(Color.btText)
                                    .lineLimit(1)
                                if let p = notif.preview {
                                    Text(p)
                                        .font(BTFont.body(size: 12))
                                        .foregroundStyle(Color.btText2)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                    }

                    Text(hasUnread ? "See all \(notifications.unreadCount) new" : "See all")
                        .font(BTFont.bodySemibold(size: 12))
                        .foregroundStyle(hasUnread ? Color.btLime : Color.btText2)
                }
            }
            .padding(BTSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.btSurface)
            .overlay(
                RoundedRectangle(cornerRadius: BTRadius.md)
                    .stroke(hasUnread ? Color.btLime.opacity(0.45) : Color.btLine, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Quick actions (Settings + Feedback) — on landing

    private var quickActionsRow: some View {
        HStack(spacing: BTSpacing.md) {
            quickAction(icon: "gearshape", title: "Settings") { showSettings = true }
            quickAction(icon: "envelope", title: "Feedback") { showFeedback = true }
        }
    }

    private func quickAction(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: BTSpacing.sm) {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Color.btText2)
                Text(title).font(BTFont.bodyMedium(size: 15)).foregroundStyle(Color.btText)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Color.btText3)
            }
            .padding(BTSpacing.lg)
            .frame(maxWidth: .infinity)
            .background(Color.btSurface)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        }
        .buttonStyle(.plain)
    }

    private func loadStats() async {
        guard let userId = appState.currentUser?.id else { return }
        do {
            struct StatsResult: Decodable {
                let postCount: Int
                let replyCount: Int
                let totalScore: Int
                let downvoteCount: Int
                enum CodingKeys: String, CodingKey {
                    case postCount = "post_count"
                    case replyCount = "reply_count"
                    case totalScore = "total_score"
                    case downvoteCount = "downvote_count"
                }
            }
            let results: [StatsResult] = try await supabase.rpc(
                "user_stats",
                params: ["p_user_id": userId.uuidString]
            ).execute().value
            if let stats = results.first {
                postCount = stats.postCount
                replyCount = stats.replyCount
                totalScore = stats.totalScore
                downvoteCount = stats.downvoteCount
            }
        } catch {
            print("Failed to load user stats: \(error)")
        }
    }

    /// Refresh the cached aura so the card, banner and own-post badges are current.
    private func refreshAura() async {
        guard let userId = appState.currentUser?.id else { return }
        struct Row: Decodable { let aura: Int }
        do {
            let row: Row = try await supabase.from("users")
                .select("aura")
                .eq("id", value: userId.uuidString)
                .single()
                .execute()
                .value
            appState.currentUser?.aura = row.aura
            let due = LevelUpTracker.pendingLevel(userId: userId, aura: row.aura)
            // Don't re-trigger the banner animation on every tab visit.
            if due != pendingLevelUp { pendingLevelUp = due }
        } catch {
            print("Failed to load aura: \(error)")
        }
    }
}

#Preview {
    YouView()
        .environment(AppState())
        .environment(OfflineStore())
        .environment(NotificationStore())
        .preferredColorScheme(.dark)
}
