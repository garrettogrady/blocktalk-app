import Foundation
import PostHog

enum Analytics {
    static func setup() {
        let config = PostHogConfig(apiKey: "phc_mRG44ZoagZjHHVWggXRh9nSF4B3GsH32HRLhKq6o98rX", host: "https://us.i.posthog.com")
        // Fatal crashes are saved to disk and sent as $exception events on the next launch.
        // Disabled automatically while a debugger is attached, so test from the home screen.
        config.errorTrackingConfig.autoCapture = true
        // Off: PostHog (3.69+) swizzles the app delegate's push callbacks for its own
        // Workflows push. Under SwiftUI's delegate adaptor that swallows the APNs token,
        // so our AppDelegate never gets it and the phone never gets a device_tokens row.
        config.capturePushNotificationSubscriptions = false
        config.capturePushNotificationOpened = false
        PostHogSDK.shared.setup(config)
    }

    /// Breadcrumb attached to any crash that follows, so a crash report shows what the person was doing.
    static func step(_ message: String) {
        PostHogSDK.shared.addExceptionStep(message)
    }

    static func identify(userId: UUID, isSeed: Bool) {
        PostHogSDK.shared.identify(userId.uuidString, userProperties: [
            "is_seed": isSeed,
        ])
    }

    static func reset() {
        PostHogSDK.shared.reset()
    }

    // MARK: - Events

    static func appOpened() {
        PostHogSDK.shared.capture("app_opened")
    }

    static func signupCompleted() {
        PostHogSDK.shared.capture("signup_completed")
    }

    static func postCreated(isDailyPrompt: Bool) {
        PostHogSDK.shared.capture("post_created", properties: [
            "is_daily_prompt": isDailyPrompt,
        ])
    }

    static func replyCreated() {
        PostHogSDK.shared.capture("reply_created")
    }

    static func voteCast(direction: Int) {
        PostHogSDK.shared.capture("vote_cast", properties: [
            "direction": direction == 1 ? "up" : "down",
        ])
    }

    static func shareTapped() {
        PostHogSDK.shared.capture("share_tapped")
    }

    static func locationPermissionResult(granted: Bool) {
        PostHogSDK.shared.capture("location_permission_result", properties: [
            "granted": granted,
        ])
    }

    static func reportSubmitted(reason: String) {
        PostHogSDK.shared.capture("report_submitted", properties: [
            "reason": reason,
        ])
    }

    static func bellEnrolled(enrolled: Bool) {
        PostHogSDK.shared.capture("bell_enrolled", properties: [
            "enrolled": enrolled,
        ])
    }

    // MARK: - Push Notifications

    static func pushPermissionGranted() {
        PostHogSDK.shared.capture("push_permission_granted")
    }

    static func pushPermissionDenied() {
        PostHogSDK.shared.capture("push_permission_denied")
    }

    // MARK: - Push token pipeline (is a phone getting and saving its token?)

    static func pushTokenReceived(signedIn: Bool) {
        PostHogSDK.shared.capture("push_token_received", properties: ["signed_in": signedIn])
    }

    static func pushTokenSaved() {
        PostHogSDK.shared.capture("push_token_saved")
    }

    static func pushTokenSaveFailed(error: String) {
        PostHogSDK.shared.capture("push_token_save_failed", properties: ["error": error])
    }

    static func pushRegistrationFailed(error: String) {
        PostHogSDK.shared.capture("push_registration_failed", properties: ["error": error])
    }

    static func pushTokenMissing(isRegistered: Bool, permission: String) {
        PostHogSDK.shared.capture("push_token_missing", properties: [
            "is_registered": isRegistered,
            "permission": permission,
        ])
    }

    static func pushSoftAskShown() {
        PostHogSDK.shared.capture("push_soft_ask_shown")
    }

    static func pushSoftAskAccepted() {
        PostHogSDK.shared.capture("push_soft_ask_accepted")
    }

    static func pushSoftAskDeclined() {
        PostHogSDK.shared.capture("push_soft_ask_declined")
    }
}
