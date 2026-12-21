import Foundation
import UIKit
import UserNotifications

enum PushPermissionState {
    case undetermined, granted, denied
}

@Observable
final class PushNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    var permissionState: PushPermissionState = .undetermined
    var showSoftAsk = false
    var currentUserId: UUID?
    /// Set by BlockTalkApp so push taps can navigate directly without NotificationCenter timing issues.
    weak var appState: AppState? {
        didSet { deliverPendingNavigation() }
    }

    /// Set by BlockTalkApp: re-read the notification list when a push lands while the app is open.
    var onForegroundPush: (() -> Void)?

    private(set) var hasToken: Bool = false
    private var deviceTokenHex: String?
    /// "userId|token" last saved successfully this launch, so a failed save is retried and a good one isn't repeated.
    private var savedKey: String?
    private let tokenService = DeviceTokenService()
    private var pendingPostId: UUID?
    private var pendingReplyId: UUID?
    private var pendingAuthority = false

    func checkPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                print("[Push] checkPermission: authorizationStatus = \(settings.authorizationStatus.rawValue)")
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    self.permissionState = .granted
                case .denied:
                    self.permissionState = .denied
                case .notDetermined:
                    self.permissionState = .undetermined
                @unknown default:
                    self.permissionState = .undetermined
                }
            }
        }
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            print("[Push] requestAuthorization result: granted=\(granted) error=\(error?.localizedDescription ?? "none")")
            DispatchQueue.main.async {
                self.permissionState = granted ? .granted : .denied
                if granted {
                    Analytics.pushPermissionGranted()
                    // Retry registration at staggered intervals after permission grant
                    for delay in [0.5, 2.0, 5.0, 10.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            if self.hasToken { return }
                            print("[Push] Calling registerForRemoteNotifications() (post-permission, \(delay)s)")
                            UIApplication.shared.registerForRemoteNotifications()
                        }
                    }
                } else {
                    Analytics.pushPermissionDenied()
                }
            }
        }
    }

    func didRegisterToken(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        deviceTokenHex = hex
        hasToken = true
        print("[Push] didRegisterToken: \(hex.prefix(16))… currentUserId=\(currentUserId?.uuidString.prefix(8) ?? "nil")")
        Analytics.pushTokenReceived(signedIn: currentUserId != nil)
        if let userId = currentUserId {
            saveToken(userId: userId)
        } else {
            print("[Push] ⚠️ Token captured but no userId yet — will save when userId is set")
        }
    }

    func saveToken(userId: UUID) {
        guard let hex = deviceTokenHex else {
            print("[Push] saveToken called but no token captured yet")
            return
        }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        print("[Push] Saving token \(hex.prefix(16))… for user \(userId.uuidString.prefix(8))… sandbox=\(sandbox)")
        let key = "\(userId.uuidString)|\(hex)"
        Task {
            do {
                try await tokenService.register(userId: userId, token: hex, sandbox: sandbox)
                print("[Push] ✅ Token saved to Supabase successfully")
                await MainActor.run { self.savedKey = key }
                Analytics.pushTokenSaved()
            } catch {
                print("[Push] ❌ Failed to save device token: \(error)")
                Analytics.pushTokenSaveFailed(error: error.localizedDescription)
            }
        }
    }

    /// The save runs once when the app opens. If that one call failed (a bad
    /// connection during onboarding, say) nothing else would try again until the
    /// next cold launch, so the foreground handler calls this to retry.
    func retryTokenSaveIfNeeded() {
        guard let userId = currentUserId, let hex = deviceTokenHex,
              savedKey != "\(userId.uuidString)|\(hex)" else { return }
        saveToken(userId: userId)
    }

    /// Sign-out: stop this device receiving the old account's pushes and forget
    /// which user the token belongs to. The token itself stays registered with
    /// APNs so the next sign-in can reuse it.
    func unregister() {
        if let userId = currentUserId, let hex = deviceTokenHex {
            Task {
                do {
                    try await tokenService.remove(userId: userId, token: hex)
                    print("[Push] Token removed for signed-out user")
                } catch {
                    print("[Push] Failed to remove device token: \(error)")
                }
            }
        }
        currentUserId = nil
    }

    /// Sign-out, step one: hand back this phone's token and forget the user, so
    /// the caller can delete the token row BEFORE the session ends. (Deleting it
    /// afterwards is refused by the server, which left the old account's pushes
    /// arriving on a signed-out phone.)
    func detachForSignOut() -> (userId: UUID, token: String)? {
        defer { currentUserId = nil }
        guard let userId = currentUserId, let hex = deviceTokenHex else { return nil }
        return (userId, hex)
    }

    func removeToken(userId: UUID, token: String) async {
        do {
            try await tokenService.remove(userId: userId, token: token)
            print("[Push] Token removed before sign-out")
        } catch {
            print("[Push] Failed to remove device token: \(error)")
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Signed in and in the app: show our own banner (same two lines) and hold
        // back the phone's, so there are never two. Refresh the list so the badge
        // and the matching row are there by the time the banner is tapped.
        let content = notification.request.content
        if appState != nil, currentUserId != nil,
           let item = BannerItem(pushTitle: content.title, pushBody: content.body, userInfo: content.userInfo) {
            Task { @MainActor in
                bannerCenter.offer(item)
                self.onForegroundPush?()
            }
            completionHandler([])
            return
        }
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        print("[Push] didReceive notification tap — userInfo keys: \(userInfo.keys)")
        if userInfo["kind"] as? String == "authority" {
            if let state = appState {
                Task { @MainActor in
                    state.selectedTab = 3
                    state.showAuthorityPage = true
                }
            } else {
                print("[Push] appState nil on authority tap — deferring")
                pendingAuthority = true
            }
            completionHandler()
            return
        }
        if let postIdString = userInfo["post_id"] as? String,
           let postId = UUID(uuidString: postIdString) {
            print("[Push] post_id=\(postIdString) appState=\(appState == nil ? "nil" : "set")")
            let replyId = (userInfo["reply_id"] as? String).flatMap(UUID.init(uuidString:))
            if let state = appState {
                navigateToPost(postId, replyId: replyId, appState: state)
            } else {
                print("[Push] appState nil — stashing postId for later")
                pendingPostId = postId
                pendingReplyId = replyId
            }
        }
        completionHandler()
    }

    /// Open a post's thread, scrolled to `replyId` when there is one. Shared by
    /// push taps and in-app banner taps.
    func navigateToPost(_ postId: UUID, replyId: UUID? = nil, appState state: AppState) {
        Task {
            let postService = PostService()
            if let post = try? await postService.fetchPost(id: postId) {
                await MainActor.run {
                    state.openedPostFocusReplyId = replyId
                    state.openedPost = post
                }
            } else {
                print("[Push] ⚠️ Failed to fetch post \(postId)")
            }
        }
    }

    private func deliverPendingNavigation() {
        guard let state = appState else { return }
        if let postId = pendingPostId {
            print("[Push] Delivering deferred navigation to post \(postId)")
            pendingPostId = nil
            navigateToPost(postId, replyId: pendingReplyId, appState: state)
            pendingReplyId = nil
        }
        if pendingAuthority {
            print("[Push] Delivering deferred authority navigation")
            pendingAuthority = false
            Task { @MainActor in
                state.selectedTab = 3
                state.showAuthorityPage = true
            }
        }
    }
}

let pushManager = PushNotificationManager()
