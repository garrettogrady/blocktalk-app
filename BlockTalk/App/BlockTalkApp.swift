import SwiftUI
import UserNotifications

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        print("[Push] AppDelegate didFinishLaunching")
        print("[Push] isRegisteredForRemoteNotifications = \(application.isRegisteredForRemoteNotifications)")
        // Before anything that reports: PostHog drops every event sent ahead of
        // setup, and the token callback can land before the first frame.
        Analytics.setup()
        // Must be set before launch finishes, or the tap that launched the app
        // from a push is never delivered to didReceive.
        UNUserNotificationCenter.current().delegate = pushManager
        // Register immediately
        application.registerForRemoteNotifications()
        // Retry at staggered intervals — some devices need the app fully
        // initialized before iOS will deliver the token callback
        for delay in [1.0, 3.0, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if pushManager.hasToken { return }
                print("[Push] Retry registerForRemoteNotifications (after \(delay)s)")
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        // Still nothing: iOS can quietly skip the token callback (seen on reinstalls),
        // so tear the registration down and start a clean one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
            if pushManager.hasToken { return }
            print("[Push] No token after 8s — forcing a clean re-registration")
            UIApplication.shared.unregisterForRemoteNotifications()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        // Last look, so a phone that never gets a token shows up in PostHog.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.0) {
            if pushManager.hasToken { return }
            Analytics.pushTokenMissing(
                isRegistered: UIApplication.shared.isRegisteredForRemoteNotifications,
                permission: "\(pushManager.permissionState)"
            )
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        print("[Push] ✅ didRegisterForRemoteNotifications — token length: \(deviceToken.count) bytes")
        pushManager.didRegisterToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("[Push] ❌ didFailToRegisterForRemoteNotifications: \(error)")
        Analytics.pushRegistrationFailed(error: error.localizedDescription)
    }
}

@main
struct BlockTalkApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var appState = AppState()
    @State private var locationService = LocationService()
    @State private var moderation = ModerationStore()
    @State private var blockStore = BlockStore()
    @State private var offline = OfflineStore()
    @State private var localContent = LocalContentStore()
    @State private var edits = ContentEditStore()
    @State private var pinStore = PinStore()
    @State private var notifications = NotificationStore()
    @State private var neighborhoodCache = NeighborhoodCache()
    @State private var enrollments = EnrollmentStore()
    /// Drives the cosmetic launch logo overlay ONLY. Never touched by session restore
    /// or any network call — dismissed by a local, hard-capped timer (see body .task),
    /// so it can never trap the app. Starts true so the logo shows the instant we render.
    @State private var showLaunchLogo = true
    @State private var showOpenPushAsk = false
    @Environment(\.scenePhase) private var scenePhase

    /// Connect the banner to the rest of the app: where its window comes from,
    /// what a tap opens, and what counts as read.
    private func wireBanner() {
        bannerCenter.onWillShow = { BannerWindow.show() }
        bannerCenter.onDidHide = { BannerWindow.hide() }
        pushManager.onForegroundPush = {
            guard let userId = appState.currentUser?.id else { return }
            Task { await notifications.load(userId: userId) }
        }
        // The thread was already open: the new comment appears there, so the rows
        // about it are read.
        bannerCenter.onSeenInOpenThread = { postId in
            notifications.markRead(postId: postId)
            if let userId = appState.currentUser?.id {
                Task { try? await NotificationService().markRead(userId: userId, postId: postId) }
            }
        }
        bannerCenter.onTap = { item in
            guard appState.stage == .app else { return }
            if item.isSummary {
                appState.selectedTab = 3
                return
            }
            if let postId = item.postId {
                notifications.markRead(postId: postId)
                if let userId = appState.currentUser?.id {
                    Task { try? await NotificationService().markRead(userId: userId, postId: postId) }
                }
                pushManager.navigateToPost(postId, replyId: item.replyId, appState: appState)
            } else if let id = item.notificationId {
                notifications.markRead(id: id)
                Task { try? await NotificationService().markRead(id: id) }
            }
            if item.kind == "authority" {
                appState.selectedTab = 3
                appState.showAuthorityPage = true
            }
        }
        #if DEBUG
        // Launch with -bannerDemo to see a sample banner without a second account.
        if ProcessInfo.processInfo.arguments.contains("-bannerDemo") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                bannerCenter.offer(BannerItem(line1: "@parkbench replied to your comment",
                                              line2: "They said the fence repair is done Friday, so maybe the weekend if the rain holds off.",
                                              kind: "reply", postId: nil, replyId: nil, notificationId: nil))
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch appState.stage {
                case .splash:
                    SplashView()
                case .inviteCode:
                    InviteCodeView()
                case .how:
                    HowItWorksView()
                case .tone:
                    ToneRulesView()
                case .profile:
                    ProfileCreationView()
                case .username:
                    UsernameCreationView()
                case .app:
                    MainTabView()
                }
            }
            .environment(appState)
            .environment(locationService)
            .environment(moderation)
            .environment(blockStore)
            .environment(offline)
            .environment(localContent)
            .environment(pinStore)
            .environment(notifications)
            .environment(neighborhoodCache)
            .environment(enrollments)
            .environment(edits)
            // The launch load runs before a fresh sign-in has a session, and the
            // neighborhoods table is readable only when signed in, so reload the
            // cache once the user reaches the app if it came back empty.
            .task(id: appState.stage) {
                if appState.stage == .app, neighborhoodCache.neighborhoods.isEmpty {
                    await neighborhoodCache.loadAll()
                }
            }
            .preferredColorScheme(.dark)
            // Cosmetic launch cover: the block.talk logo on dark, sitting ON TOP of the
            // real landing (which renders underneath the whole time — the known-good
            // setup). This is an overlay, NOT a gate, so it can never stop the app from
            // rendering. If anything ever went wrong, the worst case is the logo lingers
            // a beat — never a black screen.
            .overlay {
                if showLaunchLogo {
                    LoadingSplashView()
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.35), value: showLaunchLogo)
            .task {
                // Dismiss the logo with a LOCAL timer that depends on nothing external —
                // no network, no session restore. Fade out as soon as the app has settled
                // into its real stage, or after a hard 2.5s cap, whichever is first.
                for _ in 0..<25 {
                    if appState.stage == .app { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                showLaunchLogo = false
            }
            .fullScreenCover(item: Binding(
                get: { appState.deepLinkedPost },
                set: { appState.deepLinkedPost = $0 }
            )) { post in
                SharedPostView(post: post)
                    .environment(appState)
                    .environment(locationService)
                    .environment(moderation)
                    .environment(blockStore)
                    .environment(offline)
                    .environment(localContent)
                    .environment(pinStore)
                    .environment(notifications)
                    .environment(neighborhoodCache)
                    .environment(enrollments)
                    .environment(edits)
                    .preferredColorScheme(.dark)
            }
            // A post opened from the user's own notification (in-app row or push tap):
            // the normal thread view, not the "shared with you" card.
            .fullScreenCover(item: Binding(
                get: { appState.openedPost },
                set: { appState.openedPost = $0 }
            )) { post in
                NavigationStack {
                    PostDetailView(post: post)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") { appState.openedPost = nil }
                                    .foregroundStyle(Color.btText2)
                            }
                        }
                }
                .environment(appState)
                .environment(locationService)
                .environment(moderation)
                .environment(blockStore)
                .environment(offline)
                .environment(localContent)
                .environment(pinStore)
                .environment(notifications)
                .environment(neighborhoodCache)
                .environment(enrollments)
                .environment(edits)
                .preferredColorScheme(.dark)
                // "View on map" switches tabs underneath — dismiss so the map is visible.
                .onChange(of: appState.selectedTab) { _, tab in
                    appState.openedPost = nil
                    let name: String
                    switch tab {
                    case 0: name = "Feed"
                    case 1: name = "Map"
                    case 2: name = "Discover"
                    case 3: name = "You"
                    default: name = String(tab)
                    }
                    Analytics.step("Switched to tab \(name)")
                }
            }
            .onOpenURL { url in handleDeepLink(url) }
            // The "turn on notifications?" ask when the app opens (see offerPushAtOpen).
            .sheet(isPresented: $showOpenPushAsk) { PushPermissionSheet(general: true) }
            // Keep the notification list fresh while the app is open, so the You
            // badge moves and new rows become banners without waiting for a relaunch.
            .task(id: "\(appState.stage == .app)-\(scenePhase == .active)") {
                guard appState.stage == .app, scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    if Task.isCancelled { break }
                    if let userId = appState.currentUser?.id {
                        await notifications.load(userId: userId)
                    }
                }
            }
            .task {
                wireBanner()
                UNUserNotificationCenter.current().delegate = pushManager
                pushManager.appState = appState
                pushManager.checkPermission()
                await restoreSession()
            }
            .onChange(of: appState.stage) { old, stage in
                if stage == .app, let userId = appState.currentUser?.id {
                    pushManager.currentUserId = userId
                    pushManager.checkPermission()
                    pushManager.saveToken(userId: userId)
                    // Load the inbox now so the You-tab badge is right from the start,
                    // not only after the tab is visited.
                    Task { await notifications.load(userId: userId) }
                    // The account's push switches, so the bell and the You tab
                    // are right on a phone that has never opened that screen.
                    Task { await NotificationPrefsCache.sync(userId: userId) }
                    // Reported and appealed posts, so the flag and Appeal states
                    // survive a relaunch.
                    Task { await moderation.load(userId: userId) }
                    Task { await blockStore.load(userId: userId) }
                }
                // Signed out (or account deleted): every session store must go, or a
                // second Apple ID on this phone inherits the first one's posts, edits,
                // hidden posts, notifications, analytics identity and push token.
                if stage == .splash, old != .splash {
                    pushManager.unregister()
                    Analytics.reset()
                    offline.reset()
                    localContent.reset()
                    edits.reset()
                    pinStore.reset()
                    notifications.reset()
                    bannerCenter.reset()
                    enrollments.reset()
                    moderation.reset()
                    blockStore.reset()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { PushAskThrottle.noteBackground() }
                if phase == .active {
                    PushAskThrottle.noteActive()
                    offerPushAtOpen()
                    locationService.checkPermission()
                    pushManager.checkPermission()
                    Analytics.appOpened()
                    UNUserNotificationCenter.current().setBadgeCount(0) { _ in }
                    if appState.stage == .app, let userId = appState.currentUser?.id {
                        Task { await notifications.load(userId: userId) }
                    }
                    // Retry token registration if we still don't have one
                    if !pushManager.hasToken {
                        print("[Push] No token yet on .active — retrying registration")
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                    pushManager.retryTokenSaveIfNeeded()
                }
            }
            .onChange(of: locationService.currentNeighborhood) { old, resolved in
                if let resolved, locationService.permissionState == .granted {
                    appState.physicalNeighborhood = resolved
                    // First GPS fix: also switch the feed to where the user
                    // actually is (overrides the home-neighborhood default).
                    if old == nil {
                        appState.viewingNeighborhood = resolved
                    }
                } else if resolved == nil {
                    // Location revoked or lost: posting must stop until it's back.
                    appState.physicalNeighborhood = nil
                }
            }
        }
    }

    /// From the second session on, opening the app is one of the moments it may
    /// offer push, so people who only read are asked too. Same pace as the asks
    /// after a post, reply or vote (see PushAskThrottle).
    private func offerPushAtOpen() {
        Task {
            // Let the launch settle and the phone's permission be re-read first.
            try? await Task.sleep(for: .seconds(2.5))
            #if DEBUG
            // -pushAskDemo shows the sheet in the simulator; add -pushAskRefused
            // for the version shown after the iPhone pop-up was refused.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-pushAskDemo") {
                if args.contains("-pushAskRefused") { pushManager.permissionState = .denied }
                showOpenPushAsk = true
                return
            }
            if FeedDemo.isOn { return }
            #endif
            guard scenePhase == .active, appState.stage == .app, appState.currentUser != nil,
                  appState.openedPost == nil,
                  PushAskThrottle.shouldAsk(after: .open, state: pushManager.permissionState) else { return }
            PushAskThrottle.markAsked()
            showOpenPushAsk = true
        }
    }

    /// Route an incoming link to the post it points at.
    private func handleDeepLink(_ url: URL) {
        let segments = url.pathComponents.filter { $0 != "/" }
        let idString: String?
        if url.host == "p" {
            idString = segments.first
        } else if let i = segments.firstIndex(of: "p"), i + 1 < segments.count {
            idString = segments[i + 1]
        } else {
            idString = segments.last
        }
        guard let idString, let id = UUID(uuidString: idString) else { return }
        // Check local store first, then fetch from Supabase
        if let post = localContent.post(id: id) {
            appState.deepLinkedPost = post
        } else {
            Task {
                let postService = PostService()
                if let post = try? await postService.fetchPost(id: id) {
                    await MainActor.run {
                        appState.deepLinkedPost = post
                    }
                }
            }
        }
    }

    /// Restore an existing Supabase session on launch. If a session exists,
    /// fetch the user profile and advance to .app. Otherwise stay on .splash.
    private func restoreSession() async {
        #if DEBUG
        // Jump straight to an onboarding screen for design iteration, e.g.
        //   xcrun simctl launch booted com.blocktalk.nyc -onboardingStage how
        // Accepts how / tone / profile / username. Debug builds only.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-onboardingStage"), i + 1 < args.count {
            switch args[i + 1] {
            case "inviteCode": appState.stage = .inviteCode
            case "how": appState.stage = .how
            case "tone": appState.stage = .tone
            case "profile": appState.stage = .profile
            case "username": appState.stage = .username
            default: break
            }
            if appState.stage != .splash { return }
        }
        // Sample feed with no account: see FeedDemo.
        if FeedDemo.isOn {
            appState.currentUser = FeedDemo.user
            appState.homeNeighborhood = FeedDemo.home
            appState.viewingNeighborhood = FeedDemo.home
            // -feedDemoElsewhere starts on another neighborhood, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-feedDemoElsewhere") {
                appState.viewingNeighborhood = FeedDemo.neighborhoods[1]
            }
            if ProcessInfo.processInfo.arguments.contains("-feedDemoDiscover") { appState.selectedTab = 2 }
            appState.hasResolvedInitialNeighborhood = true
            appState.stage = .app
            return
        }
        #endif

        // Load the neighborhood cache at startup.
        await neighborhoodCache.loadAll()

        do {
            let session = try await supabase.auth.session
            appState.session = session

            // Fetch user profile from users table
            let users: [BlockTalkUser] = try await supabase.from("users")
                .select()
                .eq("id", value: session.user.id.uuidString)
                .execute()
                .value

            guard let user = users.first else {
                // Session exists but no profile — new user, stay on splash
                return
            }

            appState.currentUser = user
            pushManager.currentUserId = user.id
            Analytics.identify(userId: user.id, isSeed: user.isSeed ?? true)

            // Resolve home neighborhood for initial viewing
            if let homeId = user.homeNeighborhoodId {
                if let home = neighborhoodCache.neighborhood(id: homeId) {
                    appState.homeNeighborhood = home
                    appState.viewingNeighborhood = home
                    // Do NOT seed physicalNeighborhood from home — GPS-only (see above).
                    appState.hasResolvedInitialNeighborhood = true
                } else {
                    // ID not in cache (stale/synthetic UUID) — fetch directly
                    let fetched: [Neighborhood] = (try? await supabase.from("neighborhoods")
                        .select("id, name, short_code, borough")
                        .eq("id", value: homeId.uuidString)
                        .limit(1)
                        .execute()
                        .value) ?? []
                    if let home = fetched.first {
                        appState.homeNeighborhood = home
                        appState.viewingNeighborhood = home
                        // NOTE: do NOT set physicalNeighborhood here. "Physical" means
                        // where you actually are right now, and is set ONLY from a real
                        // GPS fix (see .onChange on locationService.currentNeighborhood).
                        // Seeding it from home let a user post to their home neighborhood
                        // while physically elsewhere (e.g. abroad).
                        appState.hasResolvedInitialNeighborhood = true
                    }
                    // If still nil, FeedView.resolveInitialNeighborhood will handle it
                }
            }

            await enrollments.load(userId: user.id)
            appState.advanceTo(.app)
        } catch {
            // No valid session — stay on splash
        }
    }
}
