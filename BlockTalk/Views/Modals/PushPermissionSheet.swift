import SwiftUI

struct PushPermissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Shown after a vote, where "when people reply" would not make sense yet.
    var general = false

    var body: some View {
        VStack(spacing: BTSpacing.xl) {
            Spacer()

            Image(systemName: "bell.badge.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.btLime)

            VStack(spacing: BTSpacing.sm) {
                Text(general ? "Turn on\nnotifications?" : "Want to know when\npeople reply?")
                    .font(BTFont.display(size: 24))
                    .foregroundStyle(Color.btText)
                    .multilineTextAlignment(.center)

                Text(general
                     ? "So you hear when someone replies to you or to a post you follow. Never spam."
                     : "Replies on posts you follow, and your own level-ups. Never spam.")
                    .font(BTFont.body(size: 14))
                    .foregroundStyle(Color.btText2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, BTSpacing.xl)
            }

            Spacer()

            VStack(spacing: BTSpacing.md) {
                Button {
                    pushManager.requestPermission()
                    Analytics.pushSoftAskAccepted()
                    dismiss()
                } label: {
                    Text("Turn on")
                        .font(BTFont.bodyBold(size: 16))
                        .foregroundStyle(Color.btOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.btLime)
                        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
                }
                .buttonStyle(.plain)

                Button {
                    Analytics.pushSoftAskDeclined()
                    dismiss()
                } label: {
                    Text("Not now")
                        .font(BTFont.bodyMedium(size: 14))
                        .foregroundStyle(Color.btText2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BTSpacing.xl)
            .padding(.bottom, BTSpacing.xxxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.btBg.ignoresSafeArea())
        .onAppear {
            Analytics.pushSoftAskShown()
        }
    }
}

/// A standing reminder on the You tab while push is off, so the one-time
/// prompt after a first post isn't the only chance to turn it on. Shows
/// nothing once notifications are allowed.
struct PushNudgeRow: View {
    @Environment(\.openURL) private var openURL
    @State private var showAsk = false

    var body: some View {
        if pushManager.permissionState != .granted {
            let denied = pushManager.permissionState == .denied
            HStack(spacing: BTSpacing.md) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.btWarn)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Push is off")
                        .font(BTFont.bodySemibold(size: 13)).foregroundStyle(Color.btText)
                    Text(denied
                         ? "Turn it on in Settings to hear about replies when the app is closed."
                         : "You'll only see replies when you open the app.")
                        .font(BTFont.body(size: 12)).foregroundStyle(Color.btText2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(denied ? "Settings" : "Turn on") {
                    if denied {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } else {
                        showAsk = true
                    }
                }
                .font(BTFont.bodyBold(size: 12))
                .foregroundStyle(Color.btOnAccent)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.btLime)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
            .padding(BTSpacing.lg)
            .background(Color.btSurface)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btWarn.opacity(0.35), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
            .sheet(isPresented: $showAsk) { PushPermissionSheet() }
        }
    }
}

/// One rule for when the app offers to turn on push. Posting, replying or
/// voting each count as a moment to ask, at most once a day and three times in
/// all, and only while iOS itself has never been asked. Tapping a bell always
/// asks, because the person has just said they want to be notified. After the
/// third ask only the "Push is off" row on the You tab remains.
enum PushAskThrottle {
    enum Trigger { case post, reply, vote, bell }

    private static let key = "push.lastReplyAsk"
    private static let countKey = "push.askCount"
    static let interval: TimeInterval = 24 * 60 * 60
    static let maxAsks = 3

    static func shouldAsk(after trigger: Trigger, state: PushPermissionState, now: Date = Date(),
                          defaults: UserDefaults = .standard) -> Bool {
        guard state == .undetermined else { return false }
        if trigger == .bell { return true }
        guard defaults.integer(forKey: countKey) < maxAsks else { return false }
        guard let last = defaults.object(forKey: key) as? Date else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    static func shouldAskAfterReply(state: PushPermissionState, now: Date = Date(),
                                    defaults: UserDefaults = .standard) -> Bool {
        shouldAsk(after: .reply, state: state, now: now, defaults: defaults)
    }

    static func markAsked(now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: key)
        defaults.set(defaults.integer(forKey: countKey) + 1, forKey: countKey)
    }
}

#Preview {
    PushPermissionSheet()
        .preferredColorScheme(.dark)
}
