import SwiftUI

struct PushPermissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// Shown after a vote or at app open, where "when people reply" would not
    /// make sense yet.
    var general = false
    /// iOS only ever shows its own pop-up once. If the person refused it, the
    /// only way back is the Settings app, so the sheet becomes directions
    /// there. Captured once so the sheet does not change under the person's
    /// finger while it closes.
    @State private var refused = pushManager.permissionState == .denied

    private var title: String {
        if refused { return "Push notifications are off\non this phone" }
        return general ? "Turn on push\nnotifications?" : "Want to know when\npeople reply?"
    }

    private var detail: String {
        if refused { return "You won't hear about replies or upvotes until you turn them on in Settings." }
        return general
            ? "So you hear when someone replies to you, upvotes you, or replies on a post you follow."
            : "Replies and upvotes on your posts, and posts you follow."
    }

    var body: some View {
        VStack(spacing: BTSpacing.xl) {
            Spacer()

            Image(systemName: refused ? "bell.slash.fill" : "bell.badge.fill")
                .font(.system(size: 48))
                .foregroundStyle(refused ? Color.btWarn : Color.btLime)

            VStack(spacing: BTSpacing.sm) {
                Text(title)
                    .font(BTFont.display(size: 24))
                    .foregroundStyle(Color.btText)
                    .multilineTextAlignment(.center)

                Text(detail)
                    .font(BTFont.body(size: 14))
                    .foregroundStyle(Color.btText2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, BTSpacing.xl)
            }

            if refused {
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "Tap Open Settings")
                    step(2, "Tap Notifications")
                    step(3, "Turn on Allow Notifications")
                }
                .padding(BTSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.btSurface)
                .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                .padding(.horizontal, BTSpacing.xl)
            } else {
                // The iPhone's own pop-up comes next and can only be shown once.
                (Text("Next, tap ") + Text("Allow").font(BTFont.bodyBold(size: 13)) + Text(" on the iPhone pop-up"))
                    .font(BTFont.body(size: 13))
                    .foregroundStyle(Color.btLime)
                    .padding(.horizontal, BTSpacing.md)
                    .padding(.vertical, BTSpacing.sm)
                    .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLime.opacity(0.35), lineWidth: 1))
            }

            Spacer()

            VStack(spacing: BTSpacing.md) {
                Button {
                    if refused {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } else {
                        pushManager.requestPermission()
                    }
                    Analytics.pushSoftAskAccepted()
                    dismiss()
                } label: {
                    Text(refused ? "Open Settings" : "Turn on")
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

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: BTSpacing.sm) {
            Text("\(n)").font(BTFont.monoBold(size: 11)).foregroundStyle(Color.btLime)
            Text(text).font(BTFont.body(size: 13)).foregroundStyle(Color.btText2)
        }
    }
}

/// A standing reminder on the You tab while push is off, so the one-time
/// prompt after a first post isn't the only chance to turn it on. Shows
/// nothing once notifications are allowed.
struct PushNudgeRow: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppState.self) private var appState
    @State private var showAsk = false
    /// BlockTalk's own master switch, as last seen on this phone.
    @AppStorage("notif_master") private var masterOn = true

    var body: some View {
        let phoneOn = pushManager.permissionState == .granted
        // Two ways push can be off: the phone refuses it, or the person turned
        // off BlockTalk's own switch. Either way they only hear inside the app.
        if !phoneOn || !masterOn {
            let denied = pushManager.permissionState == .denied
            HStack(spacing: BTSpacing.md) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.btWarn)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Push notifications are off")
                        .font(BTFont.bodySemibold(size: 13)).foregroundStyle(Color.btText)
                    Text(!phoneOn && denied
                         ? "Turn them on in Settings to hear about replies when the app is closed."
                         : "You'll only see replies when you open the app.")
                        .font(BTFont.body(size: 12)).foregroundStyle(Color.btText2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(!phoneOn && denied ? "Settings" : "Turn on") {
                    if !phoneOn {
                        if denied {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } else {
                            showAsk = true
                        }
                    } else if let userId = appState.currentUser?.id {
                        // The phone allows push; only BlockTalk's switch is off.
                        masterOn = true
                        Task { await NotificationPrefsCache.turnMasterOn(userId: userId) }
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

/// What the bell says after you follow a post. It must match what will really
/// happen: following always shows replies inside the app, but a push needs the
/// phone's permission AND BlockTalk's own switches.
enum FollowToast {
    static func followed(phone: PushPermissionState, inAppPush: Bool) -> String {
        switch phone {
        case .undetermined: return "Following this post."
        case .denied: return "Following. You'll see replies in the app only."
        case .granted:
            return inAppPush ? "Following. We'll notify you about new replies."
                             : "Following. You'll see replies in the app only."
        }
    }

    static let unfollowed = "Unfollowed. No more updates from this post."
}

/// One rule for when the app offers to turn on push.
///
/// Moments: right after a post, a reply or a vote, and when the app opens from
/// the second session on (so people who only read get asked too). The pace
/// starts firm and eases off, counted from the day of the first ask:
///
///   days 1 to 3    once a session, at most twice a day
///   days 4 to 10   once a day
///   after that     once a week
///
/// It applies whether iOS has never been asked (the sheet leads to the iPhone
/// pop-up) or the person refused the pop-up (the sheet leads to Settings), and
/// stops for good once push is on. Tapping a bell always asks, because the
/// person has just said they want to be notified. The "Push notifications are off" row on the
/// You tab is always there.
enum PushAskThrottle {
    enum Trigger { case post, reply, vote, bell, open }

    private static let lastKey = "push.lastReplyAsk"
    private static let firstKey = "push.firstAsk"
    private static let dayCountKey = "push.askDayCount"
    private static let askSessionKey = "push.askSession"
    private static let sessionKey = "push.session"
    private static let backgroundKey = "push.lastBackground"

    /// Away this long and the next open counts as a new session.
    static let sessionGap: TimeInterval = 30 * 60
    static let firmDays = 3
    static let firmPerDay = 2
    static let dailyThroughDay = 10
    static let weekly: TimeInterval = 7 * 24 * 60 * 60

    // MARK: Sessions

    /// Call when the app becomes active. Starts a new session on first launch
    /// or after `sessionGap` in the background. Returns the session number.
    @discardableResult
    static func noteActive(now: Date = Date(), defaults: UserDefaults = .standard) -> Int {
        var session = defaults.integer(forKey: sessionKey)
        let away = defaults.object(forKey: backgroundKey) as? Date
        if session == 0 || away.map({ now.timeIntervalSince($0) >= sessionGap }) == true {
            session += 1
            defaults.set(session, forKey: sessionKey)
        }
        defaults.removeObject(forKey: backgroundKey)
        return session
    }

    /// Call when the app goes to the background.
    static func noteBackground(now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: backgroundKey)
    }

    static func session(defaults: UserDefaults = .standard) -> Int {
        max(defaults.integer(forKey: sessionKey), 1)
    }

    // MARK: The rule

    static func shouldAsk(after trigger: Trigger, state: PushPermissionState, now: Date = Date(),
                          defaults: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        guard state != .granted else { return false }
        // A bell tap on a refused phone gets its own "open Settings" alert.
        if trigger == .bell { return state == .undetermined }
        // Never greet someone with this on their very first visit.
        if trigger == .open, session(defaults: defaults) < 2 { return false }

        guard let last = defaults.object(forKey: lastKey) as? Date else { return true }
        let first = defaults.object(forKey: firstKey) as? Date ?? last
        let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                          to: calendar.startOfDay(for: now)).day ?? 0
        let askedToday = calendar.isDate(last, inSameDayAs: now) ? max(defaults.integer(forKey: dayCountKey), 1) : 0

        if day < firmDays {
            if defaults.integer(forKey: askSessionKey) == session(defaults: defaults) { return false }
            return askedToday < firmPerDay
        }
        if day < dailyThroughDay { return askedToday == 0 }
        return now.timeIntervalSince(last) >= weekly
    }

    static func shouldAskAfterReply(state: PushPermissionState, now: Date = Date(),
                                    defaults: UserDefaults = .standard) -> Bool {
        shouldAsk(after: .reply, state: state, now: now, defaults: defaults)
    }

    static func markAsked(now: Date = Date(), defaults: UserDefaults = .standard,
                          calendar: Calendar = .current) {
        let last = defaults.object(forKey: lastKey) as? Date
        let sameDay = last.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        defaults.set(sameDay ? max(defaults.integer(forKey: dayCountKey), 1) + 1 : 1, forKey: dayCountKey)
        if defaults.object(forKey: firstKey) == nil { defaults.set(last ?? now, forKey: firstKey) }
        defaults.set(now, forKey: lastKey)
        defaults.set(session(defaults: defaults), forKey: askSessionKey)
    }
}

#Preview {
    PushPermissionSheet()
        .preferredColorScheme(.dark)
}
