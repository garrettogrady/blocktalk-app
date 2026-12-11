import SwiftUI

struct NotificationsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Environment(NotificationStore.self) private var store
    @State private var isLoading = false
    /// Shown when a tapped notification's post can't be opened (deleted, or someone
    /// else's since-removed post).
    @State private var unavailableMessage: String?

    private var notifications: [BTNotification] { store.items }

    var body: some View {
        NavigationStack {
            Group {
                if notifications.isEmpty && !isLoading {
                    emptyState
                } else {
                    List {
                        ForEach(notifications) { notification in
                            // A row tap (not a Button) — a Button label inside a List
                            // renders its Text underlined/tinted; a plain row + tap
                            // gesture keeps the copy clean.
                            notificationRow(notification)
                                .onTapGesture { open(notification) }
                                .listRowBackground(rowBackground(notification))
                                .listRowSeparatorTint(Color.btLine)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Color.btBg)
            .alert("Post unavailable", isPresented: Binding(
                get: { unavailableMessage != nil },
                set: { if !$0 { unavailableMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(unavailableMessage ?? "")
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Color.btText2)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Mark all read") {
                        markAllRead()
                    }
                    .font(BTFont.body(size: 14))
                    .foregroundStyle(Color.btLime)
                }
            }
        }
    }

    // MARK: - Notification Row

    /// Entering a new tier (Blocktalker I, City Slicker I) gets a tinted row with a
    /// tier-coloured left edge so the two tier crossings stand apart from ordinary
    /// level-ups. Same edge pattern as the street-comment card.
    @ViewBuilder
    private func rowBackground(_ notification: BTNotification) -> some View {
        if let level = notification.authorityLevel, level.isTierEntry {
            let tier = level.tier
            tier.color.opacity(tier == .blocktalker ? 0.05 : 0.07)
                .overlay(alignment: .leading) {
                    Rectangle().fill(tier.color).frame(width: 3)
                }
        } else {
            notification.unread ? Color.btSurface2 : Color.btBg
        }
    }

    private func notificationRow(_ notification: BTNotification) -> some View {
        HStack(alignment: .top, spacing: BTSpacing.md) {
            // Unread indicator
            if notification.unread {
                Circle()
                    .fill(notification.authorityLevel?.tier.color ?? Color.btLime)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
            } else {
                Spacer().frame(width: 8)
            }

            // Icon based on kind
            notificationIcon(notification)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: BTSpacing.xs) {
                Text(notification.title)
                    .font(BTFont.bodySemibold(size: 14))
                    .foregroundStyle(Color.btText)

                if let preview = notification.preview {
                    Text(preview)
                        .font(BTFont.body(size: 13))
                        .foregroundStyle(Color.btText2)
                        .lineLimit(2)
                }

                if let createdAt = notification.createdAt {
                    Text(timeAgo(createdAt))
                        .font(BTFont.body(size: 11))
                        .foregroundStyle(Color.btText3)
                }
            }

            Spacer()

            // Only notifications tied to a post (or a level-up) can be opened.
            if notification.relatedPostId != nil || notification.kind == "authority" {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.btText3)
                    .padding(.top, 4)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, BTSpacing.xs)
    }

    @ViewBuilder
    private func notificationIcon(_ notification: BTNotification) -> some View {
        switch notification.kind {
        case "authority":
            Image(systemName: "bolt.fill")
                .font(.system(size: 14))
                .foregroundStyle(notification.authorityLevel?.tier.color ?? Color.btLime)
        case "reply":
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.btLime)
        case "vote":
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.btLime)
        case "moderation":
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.btWarn)
        default:
            Image(systemName: "bell.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.btText3)
        }
    }

    private var emptyState: some View {
        VStack(spacing: BTSpacing.lg) {
            Image(systemName: "bell.slash")
                .font(.system(size: 36))
                .foregroundStyle(Color.btText3)
            Text("No notifications yet")
                .font(BTFont.body(size: 15))
                .foregroundStyle(Color.btText3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Tapping a notification marks it read and opens the post it's about (deep
    /// drop) via the same SharedPostView cover the push path uses.
    private func open(_ notification: BTNotification) {
        // Mark read immediately (local) + persist.
        if notification.unread {
            store.markRead(id: notification.id)
            Task { try? await NotificationService().markRead(id: notification.id) }
        }
        // Level-ups open the Authority page on the You tab.
        if notification.kind == "authority" {
            Task { @MainActor in
                dismiss()
                try? await Task.sleep(for: .milliseconds(350))
                appState.selectedTab = 3
                appState.showAuthorityPage = true
            }
            return
        }
        // Some notifications (e.g. generic announcements) have no post to open.
        guard let postId = notification.relatedPostId else { return }
        Task { @MainActor in
            guard let post = try? await PostService().fetchPost(id: postId) else {
                // Couldn't load — the post was deleted, or it's someone else's post
                // that's since been removed (RLS hides it).
                unavailableMessage = "This post is no longer available."
                return
            }
            // Option B: your OWN removed/under-review post opens to its moderation
            // notice (so you learn what happened); someone else's removed post just
            // reads "no longer available" rather than surfacing a dead post.
            if post.status != .live && post.status != .deleted && post.userId != appState.currentUser?.id {
                unavailableMessage = "This post is no longer available."
                return
            }
            // Close this sheet first, then present the post thread over the You tab so
            // dismissing it returns cleanly to the tab (not a stacked sheet).
            dismiss()
            try? await Task.sleep(for: .milliseconds(350))
            appState.openedPostFocusReplyId = notification.relatedReplyId
            appState.openedPost = post
        }
    }

    private func markAllRead() {
        store.markAllRead()   // instant local update
        // Persist so they stay read after relaunch (was memory-only before).
        if let userId = appState.currentUser?.id {
            Task { try? await NotificationService().markAllRead(userId: userId) }
        }
    }

    private func timeAgo(_ date: Date) -> String {
        RelativeTime.long(since: date)
    }
}

// MARK: - In-app banner

/// The banner itself: two lines, no icon, a coloured left edge (lime, or orange
/// for a moderation notice). Tap opens what it is about; swipe up dismisses.
struct NotificationBannerView: View {
    let item: BannerItem
    var onTap: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.line1)
                .font(BTFont.bodySemibold(size: 14))
                .foregroundStyle(Color.btText)
                .lineLimit(1)
            if let line2 = item.line2, !line2.isEmpty {
                Text(line2)
                    .font(BTFont.body(size: 13))
                    .foregroundStyle(Color.btText2)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, BTSpacing.md + 3)
        .padding(.trailing, BTSpacing.md)
        .padding(.vertical, 10)
        .background(Color.btSurface2)
        .overlay(alignment: .leading) {
            Rectangle().fill(item.isWarning ? Color.btWarn : Color.btLime).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.btLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .gesture(DragGesture(minimumDistance: 8).onEnded { drag in
            if drag.translation.height < -8 { onDismiss() }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens it")
    }
}

/// What the banner window hosts: nothing, or the current banner sliding in from the top.
private struct BannerHostView: View {
    var body: some View {
        VStack(spacing: 0) {
            if let item = bannerCenter.current {
                NotificationBannerView(item: item,
                                       onTap: { bannerCenter.tapped() },
                                       onDismiss: { bannerCenter.dismiss() })
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(item.id)
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: bannerCenter.current)
        .preferredColorScheme(.dark)
    }
}

/// Shows the banner in its own small window above everything else, so it appears
/// over sheets and full-screen threads too. The window only covers the strip at
/// the top of the screen and only exists while a banner is up, so it never
/// swallows touches meant for the app underneath.
@MainActor
enum BannerWindow {
    private static var window: UIWindow?

    static func show() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let top = scene.windows.first(where: \.isKeyWindow)?.safeAreaInsets.top ?? 47
        let host = UIHostingController(rootView: BannerHostView())
        host.view.backgroundColor = .clear
        let w = UIWindow(windowScene: scene)
        w.frame = CGRect(x: 0, y: 0, width: scene.screen.bounds.width, height: top + 84)
        w.windowLevel = .statusBar
        w.backgroundColor = .clear
        w.overrideUserInterfaceStyle = .dark
        w.rootViewController = host
        w.isHidden = false
        window = w
    }

    static func hide() {
        window?.isHidden = true
        window = nil
    }
}

#Preview {
    NotificationsView()
        .preferredColorScheme(.dark)
}
