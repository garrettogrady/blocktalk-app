import CoreLocation
import Foundation
import Network
import SwiftUI
import Supabase
import UIKit

enum AppStage {
    case splash
    case inviteCode  // new users enter an invite code
    case how
    case tone
    case profile     // step 1: home neighborhood
    case username    // step 2: username (forced choice)
    case app
}

@Observable
final class AppState {
    var stage: AppStage = .splash
    var currentUser: BlockTalkUser?
    var session: Session?
    var isAuthenticated: Bool { session != nil }

    /// The neighborhood the user is currently viewing/interacting with (shared across tabs)
    var viewingNeighborhood: Neighborhood?

    /// The user's HOME neighborhood (resolved at launch) — drives the 🏠 identity
    /// badge. Distinct from viewing, which changes as you browse.
    var homeNeighborhood: Neighborhood?

    /// The neighborhood the user is PHYSICALLY in — the only place they can post
    /// or reply. Mock: set to their home block. [PROD-DIFF: resolve from live GPS.]
    var physicalNeighborhood: Neighborhood?

    /// True when the feed they're viewing is the one they're physically in — the
    /// only case where posting is allowed.
    var canPostInViewing: Bool {
        guard let p = physicalNeighborhood, let v = viewingNeighborhood else { return false }
        return NeighborhoodService.sameNeighborhood(p.name, v.name)
    }
    /// What the Feed tab shows: the viewed neighborhood, or all of NYC. Starts on
    /// the user's last choice.
    var feedScope: FeedScope = FeedScope.remembered ?? .neighborhood
    /// Whether the initial neighborhood has been resolved (prevents resetting on tab switch)
    var hasResolvedInitialNeighborhood = false
    /// Selected tab index for cross-tab navigation
    var selectedTab = 0

    /// In-progress compose text, stashed so it survives the compose→map→compose
    /// pin-placement round-trip (§13)
    var composeDraft = ""
    /// The attached photo, stashed alongside the text so it ALSO survives the
    /// pin-placement round-trip — otherwise a street comment posts without its photo.
    var composeDraftImage: UIImage?
    /// Signal the Map to auto-enter drop mode (set when compose switches to pin mode)
    var pendingPinPlacement = false
    /// Set by anything that shows a post's spot (the small map on a post, the pin
    /// chip, "View on map"): the Map tab centers on this pin and marks it, then
    /// clears this.
    var focusPin: Pin?

    /// Go to the Map tab, centered on this pin with the pin marked.
    func showOnMap(_ pin: Pin) {
        focusPin = pin
        selectedTab = 1
    }

    /// Debug: force the splash to lead into onboarding (bypasses the
    /// returning-user skip) so "Replay onboarding" can show the full flow.
    var forceOnboarding = false

    /// The neighborhood picked on onboarding step 1, carried to step 2 (username)
    /// so the final profile can be assembled once both are chosen.
    var onboardingNeighborhood: Neighborhood?
    /// The alias typed on onboarding step 3, kept so going back and forward
    /// doesn't reshuffle it away.
    var onboardingAlias: String?

    /// A post opened via a shared link (blocktalk://p/<id>). When set, it's
    /// presented full-screen over whatever's on screen — so a recipient reads
    /// the post that hooked them before (or instead of) onboarding.
    /// A post opened from an EXTERNAL share link — presented as SharedPostView
    /// ("shared with you" framing, works pre-onboarding).
    var deepLinkedPost: Post?
    /// A post opened from one of the user's OWN notifications (in-app or push tap) —
    /// presented as the normal post thread (PostDetailView), not the share card.
    var openedPost: Post?
    /// The comment to scroll to and tint when `openedPost` appears. Read once by
    /// the thread view, then cleared.
    var openedPostFocusReplyId: UUID?
    /// Pushes AuthorityView onto the You tab's stack (card tap, notification tap, push tap).
    var showAuthorityPage = false

    func advanceTo(_ stage: AppStage) {
        withAnimation {
            self.stage = stage
        }
    }

    func signOut() {
        // The push token row can only be deleted while still signed in.
        let detached = pushManager.detachForSignOut()
        NotificationPrefsCache.reset()
        Task {
            if let detached { await pushManager.removeToken(userId: detached.userId, token: detached.token) }
            try? await supabase.auth.signOut()
        }
        currentUser = nil
        session = nil
        viewingNeighborhood = nil
        physicalNeighborhood = nil
        homeNeighborhood = nil
        onboardingNeighborhood = nil
        onboardingAlias = nil
        hasResolvedInitialNeighborhood = false
        deepLinkedPost = nil
        openedPost = nil
        composeDraft = ""
        composeDraftImage = nil
        selectedTab = 0
        stage = .splash
    }
}

/// Session-scoped moderation state (mock mechanics — see HANDOFF for the
/// backend-vs-client seam). Currently drives the reporter-side hide: reporting
/// a post collapses it to a tombstone for you, with a Show-anyway reveal.
@MainActor
@Observable
final class ModerationStore {
    /// postId → reason short string, for posts the current user reported
    private(set) var reportedReasons: [UUID: String] = [:]
    /// posts the reporter chose to reveal despite reporting
    private(set) var shownAnyway: Set<UUID> = []
    /// posts whose removal the user has already appealed (one appeal per post)
    private(set) var appealedPostIds: Set<UUID> = []

    func report(postId: UUID, reasonShort: String) {
        reportedReasons[postId] = reasonShort
    }

    /// Restore what the server already knows: posts this user reported and
    /// appeals they filed. Without this both were memory-only and a relaunch
    /// let the user report or appeal the same post twice.
    func load(userId: UUID) async {
        struct ReportRow: Decodable {
            let postId: UUID
            let reason: String
            enum CodingKeys: String, CodingKey { case postId = "post_id", reason }
        }
        struct AppealRow: Decodable {
            let postId: UUID
            enum CodingKeys: String, CodingKey { case postId = "post_id" }
        }
        if let rows: [ReportRow] = try? await supabase.from("reports")
            .select("post_id, reason")
            .eq("reporter_id", value: userId.uuidString)
            .execute().value {
            for r in rows where reportedReasons[r.postId] == nil {
                reportedReasons[r.postId] = ReportReason(rawValue: r.reason)?.short ?? r.reason
            }
        }
        if let rows: [AppealRow] = try? await supabase.from("appeals")
            .select("post_id")
            .eq("user_id", value: userId.uuidString)
            .execute().value {
            appealedPostIds.formUnion(rows.map(\.postId))
        }
    }

    func markAppealed(_ postId: UUID) { appealedPostIds.insert(postId) }
    func hasAppealed(_ postId: UUID) -> Bool { appealedPostIds.contains(postId) }

    func toggleShowAnyway(_ postId: UUID) {
        if shownAnyway.contains(postId) {
            shownAnyway.remove(postId)
        } else {
            shownAnyway.insert(postId)
        }
    }

    func reset() {
        reportedReasons = [:]
        shownAnyway = []
        appealedPostIds = []
    }

    func isReported(_ postId: UUID) -> Bool { reportedReasons[postId] != nil }
    func reasonShort(_ postId: UUID) -> String? { reportedReasons[postId] }
    /// Hidden = reported and not currently revealed
    func isHidden(_ postId: UUID) -> Bool { isReported(postId) && !shownAnyway.contains(postId) }
}

/// Session-scoped user blocks. Loads blocked user IDs on login so posts/replies
/// from blocked users are hidden from the feed.
@MainActor
@Observable
final class BlockStore {
    private(set) var blockedIds: Set<UUID> = []
    private let service = BlockService()

    func load(userId: UUID) async {
        blockedIds = (try? await service.fetchBlockedIds(userId: userId)) ?? []
    }

    func block(blockerId: UUID, blockedId: UUID) async {
        try? await service.block(blockerId: blockerId, blockedId: blockedId)
        blockedIds.insert(blockedId)
    }

    func unblock(blockerId: UUID, blockedId: UUID) async {
        try? await service.unblock(blockerId: blockerId, blockedId: blockedId)
        blockedIds.remove(blockedId)
    }

    func isBlocked(_ userId: UUID) -> Bool { blockedIds.contains(userId) }

    func reset() { blockedIds = [] }
}

/// Session-scoped notifications. Fetches from Supabase on load; report and
/// appeal actions push new ones so they show in the bell + tab badge.
///
/// While the app is open the list is re-read every few seconds (see
/// BlockTalkApp). Rows that are new since the previous read are handed to
/// `bannerCenter`, which is what makes the banner and the live badge work for
/// people who declined phone notifications.
@MainActor
@Observable
final class NotificationStore {
    private(set) var items: [BTNotification] = []
    /// True when the last load failed, so the You tab can say so instead of
    /// showing "No notifications yet" to someone who has some.
    private(set) var loadFailed = false

    /// Notes added on this phone only (report received, appeal submitted). Kept
    /// apart so a re-read from the server does not wipe them.
    private var localNotes: [BTNotification] = []
    /// Every server row seen so far this session. A row outside this set on a
    /// later read is new. Rows that count up in place keep their id, so "4 people
    /// upvoted" does not banner again.
    private var knownIds: Set<UUID> = []
    /// False until the first successful read: what is already waiting when the
    /// app opens belongs to the badge, not to a burst of banners.
    private var hasBaseline = false

    var unreadCount: Int { items.filter(\.unread).count }

    func load(userId: UUID) async {
        #if DEBUG
        // Sample rows for the simulator demo (no account, no database).
        if FeedDemo.isOn {
            if !hasBaseline { items = FeedDemo.notifications; hasBaseline = true }
            return
        }
        #endif
        do {
            let fetched: [BTNotification] = try await supabase.from("notifications")
                .select()
                .eq("user_id", value: userId.uuidString)
                .order("created_at", ascending: false)
                .limit(50)
                .execute()
                .value
            let fresh = hasBaseline ? Self.freshRows(in: fetched, known: knownIds) : []
            knownIds.formUnion(fetched.map(\.id))
            hasBaseline = true
            items = (localNotes + fetched).sorted {
                ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
            loadFailed = false
            // Oldest first, so several arriving together show in the order they happened.
            for row in fresh.reversed() { bannerCenter.offer(BannerItem(row)) }
        } catch {
            loadFailed = true
            print("NotificationStore: failed to load — \(error)")
        }
    }

    /// Unread rows not seen on an earlier read. Anything older than ten minutes is
    /// left to the badge (a read that failed for a while should not replay history).
    static func freshRows(in fetched: [BTNotification], known: Set<UUID>,
                          now: Date = Date()) -> [BTNotification] {
        fetched.filter { row in
            guard row.unread, !known.contains(row.id) else { return false }
            guard let at = row.createdAt else { return true }
            return now.timeIntervalSince(at) < 600
        }
    }

    func add(kind: String, title: String, preview: String? = nil, relatedPostId: UUID? = nil) {
        let note = BTNotification(id: UUID(), userId: UUID(), kind: kind, title: title,
                                  preview: preview, unread: true,
                                  relatedPostId: relatedPostId, createdAt: Date())
        localNotes.insert(note, at: 0)
        items.insert(note, at: 0)
    }

    func markAllRead() {
        for i in items.indices { items[i].unread = false }
        for i in localNotes.indices { localNotes[i].unread = false }
    }

    /// Mark a single notification read locally (instant UI); persist separately.
    func markRead(id: UUID) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].unread = false }
        if let i = localNotes.firstIndex(where: { $0.id == id }) { localNotes[i].unread = false }
    }

    /// Mark everything about one post read locally (banner tap, or its thread was
    /// already open when the notification arrived); persist separately.
    func markRead(postId: UUID) {
        for i in items.indices where items[i].relatedPostId == postId { items[i].unread = false }
        for i in localNotes.indices where localNotes[i].relatedPostId == postId { localNotes[i].unread = false }
    }

    func reset() {
        items = []; localNotes = []; knownIds = []; hasBaseline = false; loadFailed = false
    }
}

/// One in-app banner: two lines, the same two the phone's push carries.
struct BannerItem: Identifiable, Equatable {
    let id = UUID()
    var line1: String
    var line2: String?
    var kind: String
    var postId: UUID?
    var replyId: UUID?
    /// The list row this came from, when it came from the list rather than a push.
    var notificationId: UUID?

    /// Moderation notices get the orange edge.
    var isWarning: Bool { kind == "moderation" }
    /// Several arrived together and were folded into one; a tap opens the list.
    var isSummary: Bool { kind == "summary" }

    /// Two arrivals with the same key inside the dedupe window are the same event
    /// seen twice (once as a push, once as a list row).
    var dedupeKey: String { postId?.uuidString ?? "kind:\(kind):\(line1)" }

    static func == (a: BannerItem, b: BannerItem) -> Bool { a.id == b.id }
}

extension BannerItem {
    init(_ row: BTNotification) {
        self.init(line1: row.title, line2: row.preview, kind: row.kind,
                  postId: row.relatedPostId, replyId: row.relatedReplyId, notificationId: row.id)
    }

    /// From a push that arrived while the app was open.
    init?(pushTitle: String, pushBody: String, userInfo: [AnyHashable: Any]) {
        guard !pushTitle.isEmpty || !pushBody.isEmpty else { return nil }
        let uuid: (String) -> UUID? = { key in (userInfo[key] as? String).flatMap(UUID.init(uuidString:)) }
        self.init(line1: pushTitle.isEmpty ? pushBody : pushTitle,
                  line2: pushTitle.isEmpty ? nil : pushBody,
                  kind: userInfo["kind"] as? String ?? "reply",
                  postId: uuid("post_id"), replyId: uuid("reply_id"), notificationId: nil)
    }
}

/// Decides which banner is on screen. Banners come from two places (a push that
/// arrives while the app is open, and new rows in the notification list); this
/// drops the second sighting of the same event, holds back while the keyboard is
/// up, shows one at a time, and folds a pile-up into a single summary.
@MainActor
@Observable
final class BannerCenter {
    private(set) var current: BannerItem?
    private var queue: [BannerItem] = []
    private var recent: [String: Date] = [:]
    private var dismissTask: Task<Void, Never>?
    private var keyboardUp = false

    /// The thread on screen right now. A notification about it reloads the thread
    /// instead of showing a banner over the conversation it belongs to.
    var visiblePostId: UUID?
    /// Bumped when the open thread has something new; the thread view reloads on change.
    private(set) var threadRefreshTick = 0

    /// Wired up by BlockTalkApp.
    var onTap: ((BannerItem) -> Void)?
    var onSeenInOpenThread: ((UUID) -> Void)?
    /// Called when `current` is about to appear, so the overlay window can be shown first.
    var onWillShow: (() -> Void)?
    var onDidHide: (() -> Void)?

    static let showSeconds: Double = 4
    static let dedupeSeconds: TimeInterval = 45
    static let summaryThreshold = 3

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.keyboardUp = true }
        }
        nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.keyboardUp = false
                self?.pump()
            }
        }
    }

    func offer(_ item: BannerItem) {
        let now = Date()
        recent = recent.filter { now.timeIntervalSince($0.value) < Self.dedupeSeconds }
        guard recent[item.dedupeKey] == nil else { return }
        recent[item.dedupeKey] = now

        if let postId = item.postId, postId == visiblePostId {
            threadRefreshTick += 1
            onSeenInOpenThread?(postId)
            return
        }
        queue.append(item)
        pump()
    }

    /// What to show next from a waiting pile: the oldest one, or a single summary
    /// when three or more have built up.
    static func next(from queue: [BannerItem]) -> (show: BannerItem, rest: [BannerItem])? {
        guard let first = queue.first else { return nil }
        if queue.count >= summaryThreshold {
            return (BannerItem(line1: "\(queue.count) new notifications", line2: "Tap to see them",
                               kind: "summary", postId: nil, replyId: nil, notificationId: nil), [])
        }
        return (first, Array(queue.dropFirst()))
    }

    private func pump() {
        guard current == nil, !keyboardUp, let (show, rest) = Self.next(from: queue) else { return }
        queue = rest
        onWillShow?()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        current = show
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.showSeconds))
            if !Task.isCancelled { self?.dismiss() }
        }
    }

    func dismiss() {
        guard current != nil else { return }
        dismissTask?.cancel()
        current = nil
        Task { [weak self] in
            // Let the slide-out finish before the next one drops in.
            try? await Task.sleep(for: .milliseconds(450))
            guard let self else { return }
            if self.current == nil { self.onDidHide?() }
            self.pump()
        }
    }

    func tapped() {
        guard let item = current else { return }
        dismiss()
        onTap?(item)
    }

    func reset() {
        queue = []; recent = [:]; visiblePostId = nil
        dismiss()
    }
}

@MainActor let bannerCenter = BannerCenter()

/// Session-scoped offline queue. Posts made offline queue locally; when
/// NWPathMonitor detects connectivity they flush to Supabase for real.
@MainActor
@Observable
final class OfflineStore {
    var isOffline = false
    private(set) var pending: [QueuedPost] = []
    private(set) var discarded: [QueuedPost] = []
    /// Posts that were successfully flushed on reconnect — shown at the top of the feed
    private(set) var flushed: [Post] = []
    private(set) var isFlushing = false

    #if DEBUG
    static let graceSeconds: TimeInterval = 120
    #else
    static let graceSeconds: TimeInterval = 3600
    #endif

    /// Not observed by any view, and touched from deinit (which is not on the
    /// main actor), so it is kept outside the class's main-actor isolation.
    @ObservationIgnored nonisolated(unsafe) private var monitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.blocktalk.network-monitor")

    struct QueuedPost: Identifiable {
        let id = UUID()
        let post: Post              // display-only post for the feed UI
        let text: String
        let userId: UUID
        let neighborhoodId: UUID
        let imageData: Data?
        let pinCoordinate: CLLocationCoordinate2D?
        let pinCornerName: String?
        let placeName: String?
        let placeCategory: String?
        let placeSymbol: String?
        let isDailyPrompt: Bool
        let dailyPromptId: UUID?
        let queuedAt: Date
    }

    init() {
        startMonitor()
    }

    deinit {
        // deinit is not on the main actor, so cancel directly instead of
        // calling stopMonitor().
        monitor?.cancel()
    }

    // MARK: - Network Monitor

    func startMonitor() {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let wasOffline = self.isOffline
                self.isOffline = path.status != .satisfied
                if wasOffline && !self.isOffline {
                    Task { await self.flush() }
                }
            }
        }
        m.start(queue: monitorQueue)
        monitor = m
    }

    func stopMonitor() {
        monitor?.cancel()
        monitor = nil
    }

    #if DEBUG
    /// Debug-only manual toggle. In debug builds, the toggle still triggers
    /// flush when going back online — same behavior as NWPathMonitor.
    func toggleOffline() {
        isOffline.toggle()
        if !isOffline {
            Task { await flush() }
        }
    }
    #endif

    // MARK: - Queue

    func enqueue(_ queued: QueuedPost) {
        pending.insert(queued, at: 0)
    }

    /// Flush pending posts to Supabase. Called when connectivity returns.
    /// Posts are sent sequentially in enqueue order (oldest first).
    func flush() async {
        guard !pending.isEmpty, !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }

        // Process oldest first (pending is newest-first, so reverse)
        let toSend = pending.reversed()
        for queued in toSend {
            do {
                var pinId: UUID?

                // 1. Create pin if this is a street comment
                if let coord = queued.pinCoordinate {
                    let pin = try await PinService().createPin(
                        userId: queued.userId,
                        coordinate: coord,
                        cornerName: queued.pinCornerName,
                        neighborhoodId: queued.neighborhoodId,
                        placeName: queued.placeName,
                        placeCategory: queued.placeCategory,
                        placeSymbol: queued.placeSymbol
                    )
                    pinId = pin.id
                }

                // 2. Upload image if attached
                var imageUrl: String?
                if let imageData = queued.imageData,
                   let image = UIImage(data: imageData) {
                    imageUrl = try await ImageService().upload(image: image, userId: queued.userId)
                }

                // 3. Create the post
                let newPost = NewPost(
                    userId: queued.userId,
                    neighborhoodId: queued.neighborhoodId,
                    text: queued.text,
                    imageUrl: imageUrl,
                    pinId: pinId,
                    isDailyPrompt: queued.isDailyPrompt,
                    dailyPromptId: queued.dailyPromptId
                )
                let created = try await PostService().createPost(newPost)

                // 4. Success → move to flushed
                flushed.insert(created, at: 0)
                pending.removeAll { $0.id == queued.id }
            } catch {
                // 5. Failure → move to discarded
                print("OfflineStore: flush failed for post \(queued.id) — \(error)")
                discarded.insert(queued, at: 0)
                pending.removeAll { $0.id == queued.id }
            }
        }
    }

    /// Move any pending older than the grace window to discarded. Runs on a
    /// timer regardless of connectivity.
    func expireStale() {
        guard !pending.isEmpty else { return }
        let now = Date()
        let stale = pending.filter { now.timeIntervalSince($0.queuedAt) >= Self.graceSeconds }
        guard !stale.isEmpty else { return }
        discarded.insert(contentsOf: stale, at: 0)
        pending.removeAll { p in stale.contains { $0.id == p.id } }
    }

    func forceExpire() {
        discarded.insert(contentsOf: pending, at: 0)
        pending = []
    }

    func dismissDiscarded(_ id: UUID) {
        discarded.removeAll { $0.id == id }
    }

    func reset() {
        isOffline = false
        pending = []
        discarded = []
        flushed = []
    }
}

/// Session-scoped store for content the user creates in this run (posts + pins).
/// The mock has no backend, so a new post/street-comment lives here and is
/// merged into the feed + map for the session. [PROD-DIFF: Garrett's Supabase
/// writes replace this — createPost/createPin insert server-side instead.]
@Observable
final class LocalContentStore {
    private(set) var posts: [Post] = []   // newest first
    private(set) var pins: [Pin] = []
    private(set) var repliesByPost: [UUID: [Reply]] = [:]   // postId → replies you sent

    /// Add a freshly-created post (and its pin, for a street comment).
    func add(post: Post, pin: Pin? = nil) {
        if let pin { pins.insert(pin, at: 0) }
        posts.insert(post, at: 0)
    }

    /// Replace local copies with fresher server rows (same id), so a post you
    /// made this session doesn't keep the reply count / score it was born with.
    func sync(with fresh: [Post]) {
        guard !posts.isEmpty, !fresh.isEmpty else { return }
        let byId = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in posts.indices {
            if let latest = byId[posts[i].id], latest != posts[i] { posts[i] = latest }
        }
    }

    /// Persist a reply so it survives leaving + reopening the post this session.
    func addReply(_ reply: Reply, toPost postId: UUID) {
        repliesByPost[postId, default: []].append(reply)
    }

    func replies(forPost postId: UUID) -> [Reply] {
        repliesByPost[postId] ?? []
    }

    /// User-created posts for a given neighborhood, newest first.
    func posts(in neighborhoodId: UUID) -> [Post] {
        posts.filter { $0.neighborhoodId == neighborhoodId }
    }

    func pin(id: UUID) -> Pin? { pins.first { $0.id == id } }
    func post(forPinId pinId: UUID) -> Post? { posts.first { $0.pinId == pinId } }
    func post(id: UUID) -> Post? { posts.first { $0.id == id } }

    func reset() {
        posts = []
        pins = []
        repliesByPost = [:]
    }
}

/// Session-scoped record of your own edits and deletes, so every list that
/// shows the post or reply updates instantly without a refetch. The server
/// (edit_post / delete_post RPCs) decided the outcome; this just mirrors it.
@Observable
final class ContentEditStore {
    struct Patch: Equatable {
        var text: String
        var originalText: String?
        var editedAt: Date?
        var editCount: Int?
    }

    private(set) var postPatches: [UUID: Patch] = [:]
    private(set) var replyPatches: [UUID: Patch] = [:]
    /// Photos added to your own posts this session (post id to photo URL).
    private(set) var photoPatches: [UUID: String] = [:]
    private(set) var tombstonedPosts: Set<UUID> = []
    private(set) var tombstonedReplies: Set<UUID> = []
    private(set) var hardDeletedPosts: Set<UUID> = []
    private(set) var hardDeletedReplies: Set<UUID> = []
    /// Pins whose street comment was deleted this session; the map drops them.
    private(set) var deletedPinIds: Set<UUID> = []

    // MARK: Record

    func recordEdit(postId: UUID, _ patch: Patch) { postPatches[postId] = patch }
    func recordEdit(replyId: UUID, _ patch: Patch) { replyPatches[replyId] = patch }
    func recordPhoto(postId: UUID, url: String) { photoPatches[postId] = url }

    func recordTombstone(postId: UUID) { tombstonedPosts.insert(postId) }
    func recordTombstone(replyId: UUID) { tombstonedReplies.insert(replyId) }

    func recordHardDelete(postId: UUID) { hardDeletedPosts.insert(postId) }
    func recordDeletedPin(_ pinId: UUID) { deletedPinIds.insert(pinId) }
    func recordHardDelete(replyId: UUID) { hardDeletedReplies.insert(replyId) }

    // MARK: Read

    func isHardDeleted(postId: UUID) -> Bool { hardDeletedPosts.contains(postId) }
    func isHardDeleted(replyId: UUID) -> Bool { hardDeletedReplies.contains(replyId) }

    /// The post as it should render right now: server row plus anything you
    /// changed this session.
    func apply(_ post: Post) -> Post {
        var post = post
        if let p = postPatches[post.id] {
            post.text = p.text
            post.originalText = p.originalText
            post.editedAt = p.editedAt
            post.editCount = p.editCount
        }
        if post.imageUrl == nil, let url = photoPatches[post.id] {
            post.imageUrl = url
        }
        if tombstonedPosts.contains(post.id) {
            post.status = .deleted
            post.text = "[deleted]"
            post.originalText = nil
            post.editedAt = nil
            post.imageUrl = nil
        }
        return post
    }

    func apply(_ reply: Reply) -> Reply {
        var reply = reply
        if let p = replyPatches[reply.id] {
            reply.text = p.text
            reply.originalText = p.originalText
            reply.editedAt = p.editedAt
            reply.editCount = p.editCount
        }
        if tombstonedReplies.contains(reply.id) {
            reply.status = .deleted
            reply.text = "[deleted]"
            reply.originalText = nil
            reply.editedAt = nil
        }
        return reply
    }

    func reset() {
        postPatches = [:]; replyPatches = [:]; photoPatches = [:]
        tombstonedPosts = []; tombstonedReplies = []
        hardDeletedPosts = []; hardDeletedReplies = []
        deletedPinIds = []
    }
}

/// App-level cache of pins fetched from Supabase, keyed by id. LocalContentStore
/// only holds pins YOU created this session; this holds the pins behind everyone
/// ELSE's street comments, so any PostCard in any list (feed, search, trending)
/// can render its corner + map snippet — not just your own. Populated on demand
/// as post lists load.
@MainActor
@Observable
final class PinStore {
    private(set) var pinsById: [UUID: Pin] = [:]

    func pin(id: UUID) -> Pin? { pinsById[id] }

    /// Fetch (once) any pins referenced by these posts that aren't cached yet.
    /// PostCard reads reactively, so late-arriving pins pop their map in.
    func ensureLoaded(for posts: [Post]) async {
        let needed = posts.compactMap(\.pinId).filter { pinsById[$0] == nil }
        guard !needed.isEmpty else { return }
        do {
            let pins = try await PinService().fetchPins(ids: Array(Set(needed)))
            for pin in pins { pinsById[pin.id] = pin }
        } catch {
            print("PinStore: failed to load pins — \(error)")
        }
    }

    func reset() { pinsById = [:] }
}

// MARK: - Launch switch

/// The one pre-launch switch (Supabase/00041). While it is on, new sign-ups
/// need an invite code and get the Day One badge; once Garrett turns it off
/// at launch, neither applies.
enum LaunchState {
    /// Asks the database. If the answer can't be fetched (no connection, or
    /// 00041 hasn't run yet) this says "open", so the invite screen stays up
    /// instead of letting people in by accident before launch.
    static func isPrelaunchOpen() async -> Bool {
        do {
            return try await supabase.rpc("is_prelaunch_open").execute().value
        } catch {
            print("LaunchState: couldn't read the pre-launch switch, assuming open: \(error)")
            return true
        }
    }

    /// The same read with no fallback: nil when the answer can't be fetched.
    /// The sign-in screen uses this so its "you'll need a code" note only
    /// shows when pre-launch is known to be open, never by mistake after launch.
    static func prelaunchOpenIfKnown() async -> Bool? {
        try? await supabase.rpc("is_prelaunch_open").execute().value
    }

    /// Where people without a code are sent: the website quiz.
    static let surveyURL = URL(string: "https://blocktalk.nyc")!
}
