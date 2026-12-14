import XCTest
@testable import BlockTalk

final class AuthorityTests: XCTestCase {

    // MARK: - SQL parity (the one real correctness risk)

    /// The threshold table lives in two places: authority_thresholds() in SQL,
    /// because the level-up trigger must detect boundary crossings, and
    /// Authority.thresholds in Swift, because the client computes progress
    /// locally. SQL is the source of truth; this fails if they drift.
    func testThresholdsMatchMigration() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Models
            .deletingLastPathComponent()   // BlockTalkTests
            .deletingLastPathComponent()   // repo root
        let sqlURL = repoRoot.appendingPathComponent("Supabase/00023_authority.sql")
        let sql = try String(contentsOf: sqlURL, encoding: .utf8)

        guard let start = sql.range(of: "AUTHORITY_THRESHOLDS_BEGIN")?.upperBound,
              let end = sql.range(of: "AUTHORITY_THRESHOLDS_END")?.lowerBound else {
            return XCTFail("Threshold markers missing from 00023_authority.sql")
        }
        let segment = sql[start..<end]
        guard let open = segment.range(of: "ARRAY[")?.upperBound,
              let close = segment[open...].firstIndex(of: "]") else {
            return XCTFail("ARRAY[...] not found between threshold markers")
        }
        let parsed = segment[open..<close]
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

        XCTAssertEqual(parsed, Authority.thresholds)
    }

    // MARK: - Thresholds

    func testThresholdShape() {
        XCTAssertEqual(Authority.thresholds.count, 16)
        XCTAssertEqual(Authority.thresholds.first, 0)
        for (a, b) in zip(Authority.thresholds, Authority.thresholds.dropFirst()) {
            XCTAssertLessThan(a, b)
        }
    }

    func testLevelAtEveryBoundary() {
        for (i, threshold) in Authority.thresholds.enumerated() {
            XCTAssertEqual(Authority.level(for: threshold).index, i + 1, "at \(threshold)")
            if threshold > 0 {
                XCTAssertEqual(Authority.level(for: threshold - 1).index, i, "just below \(threshold)")
            }
        }
    }

    func testLevelClampsOutOfRange() {
        XCTAssertEqual(Authority.level(for: -5).index, 1)
        XCTAssertEqual(Authority.level(for: 999_999).index, 16)
    }

    // MARK: - Names and tiers

    func testLevelNames() {
        XCTAssertEqual(AuthorityLevel(index: 1).name, "Transplant I")
        XCTAssertEqual(AuthorityLevel(index: 4).name, "Blocktalker I")
        XCTAssertEqual(AuthorityLevel(index: 6).name, "Blocktalker III")
        XCTAssertEqual(AuthorityLevel(index: 7).name, "City Slicker I")
        XCTAssertEqual(AuthorityLevel(index: 16).name, "City Slicker X")
    }

    func testTierEntryLevels() {
        XCTAssertEqual(Authority.allLevels.filter(\.isTierEntry).map(\.index), [4, 7])
    }

    func testRomanNumerals() {
        XCTAssertEqual(Authority.roman(1), "I")
        XCTAssertEqual(Authority.roman(4), "IV")
        XCTAssertEqual(Authority.roman(9), "IX")
        XCTAssertEqual(Authority.roman(10), "X")
    }

    // MARK: - Progress

    func testProgress() {
        XCTAssertEqual(Authority.progress(for: 50), 0)
        XCTAssertEqual(Authority.progress(for: 100), 0.5)
        XCTAssertEqual(Authority.progress(for: 22_800), 1)
    }

    func testPercentRoundsDown() {
        XCTAssertEqual(Authority.percent(for: 2_999), 99)
    }

    func testLevelsRemaining() {
        XCTAssertEqual(Authority.levelsRemaining(for: 0), 15)
        XCTAssertEqual(Authority.levelsRemaining(for: 22_800), 0)
    }

    // MARK: - Pace line

    func testPaceLineHiddenInTransplant() {
        XCTAssertNil(Authority.paceLine(aura: 0, dailyRate: 10))
        XCTAssertNil(Authority.paceLine(aura: 149, dailyRate: 10))
        XCTAssertNotNil(Authority.paceLine(aura: 400, dailyRate: 10))
    }

    func testPaceLineNeutralWhenRateIsZero() {
        XCTAssertEqual(Authority.paceLine(aura: 400, dailyRate: 0)?.lead, "Keep going and you'll get there.")
    }

    func testPaceLineToday() {
        // 500 to Blocktalker II at 500/day
        XCTAssertEqual(Authority.paceLine(aura: 400, dailyRate: 500)?.lead, "You'll get there today if you keep this up.")
    }

    func testPaceLineDays() {
        // 500 to Blocktalker II at 100/day
        XCTAssertEqual(Authority.paceLine(aura: 400, dailyRate: 100)?.emphasis, "about 5 days.")
    }

    func testPaceLineWeeks() {
        // 1,400 aura to City Slicker II at 1,400/21 per day = 21 days = 3 weeks
        XCTAssertEqual(Authority.paceLine(aura: 3_000, dailyRate: 1_400.0 / 21)?.emphasis, "about 3 weeks.")
    }

    func testPaceLineSuppressedPast60Days() {
        XCTAssertEqual(Authority.paceLine(aura: 400, dailyRate: 500.0 / 61)?.lead, "Keep going and you'll get there.")
    }

    func testPaceLineAtTop() {
        XCTAssertEqual(Authority.paceLine(aura: 22_800, dailyRate: 10)?.lead,
                       "You're at the top level. There's nothing above this one.")
    }

    // MARK: - Notification level parsing

    func testNotificationAuthorityLevel() {
        let note = BTNotification(id: UUID(), userId: UUID(), kind: "authority", title: "x",
                                  preview: nil, meta: "level:7", unread: true, relatedPostId: nil, createdAt: nil)
        XCTAssertEqual(note.authorityLevel?.index, 7)

        let other = BTNotification(id: UUID(), userId: UUID(), kind: "reply", title: "x",
                                   preview: nil, meta: "level:7", unread: true, relatedPostId: nil, createdAt: nil)
        XCTAssertNil(other.authorityLevel)
    }

    // MARK: - RelativeTime

    func testRelativeTimeShort() {
        let now = Date()
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-30), now: now), "now")
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-240), now: now), "4m")
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-7_200), now: now), "2h")
        XCTAssertEqual(RelativeTime.short(since: now.addingTimeInterval(-259_200), now: now), "3d")
    }
}

final class EarlyMemberTests: XCTestCase {
    func testDayOneBannerShowsOnceForEarlyMembersOnly() {
        let suite = "DayOneBannerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let me = UUID(), other = UUID()

        XCTAssertTrue(DayOneBannerTracker.shouldShow(userId: me, earlyMember: true, defaults: defaults))
        XCTAssertFalse(DayOneBannerTracker.shouldShow(userId: me, earlyMember: false, defaults: defaults))
        XCTAssertFalse(DayOneBannerTracker.shouldShow(userId: me, earlyMember: nil, defaults: defaults))

        DayOneBannerTracker.markDismissed(userId: me, defaults: defaults)
        XCTAssertFalse(DayOneBannerTracker.shouldShow(userId: me, earlyMember: true, defaults: defaults))
        // Dismissal is per account, not per phone.
        XCTAssertTrue(DayOneBannerTracker.shouldShow(userId: other, earlyMember: true, defaults: defaults))
    }

    func testPostAuthorDecodesEarlyMember() throws {
        let json = """
        [{"username": "orchardst", "user_number": 212, "aura": 5, "early_member": true, "home": {"short_code": "LES"}},
         {"username": "latecomer", "user_number": 9001, "aura": 0, "early_member": false, "home": null},
         {"username": "oldpayload", "user_number": 7, "home": null}]
        """.data(using: .utf8)!
        let authors = try JSONDecoder().decode([PostAuthor].self, from: json)
        XCTAssertEqual(authors[0].earlyMember, true)
        XCTAssertEqual(authors[1].earlyMember, false)
        XCTAssertNil(authors[2].earlyMember, "a payload without the column shows no badge instead of failing")
    }

    func testReplyAuthorDecodesEarlyMember() throws {
        let json = """
        [{"username": "orchardst", "user_number": 212, "early_member": true, "home": {"short_code": "LES"}},
         {"username": "oldpayload", "user_number": 7, "home": null}]
        """.data(using: .utf8)!
        let authors = try JSONDecoder().decode([ReplyAuthor].self, from: json)
        XCTAssertEqual(authors[0].earlyMember, true)
        XCTAssertNil(authors[1].earlyMember)
    }

    func testUserNeverSendsEarlyMemberOnInsert() throws {
        let json = """
        {"id": "\(UUID().uuidString)", "username": "newbie", "user_number": 300}
        """.data(using: .utf8)!
        let user = try JSONDecoder().decode(BlockTalkUser.self, from: json)
        XCTAssertNil(user.earlyMember)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(user)) as? [String: Any]
        XCTAssertNil(sent?["early_member"], "the database decides this, the app must not send it")
    }
}

import CoreLocation

final class HomeLocatorTests: XCTestCase {
    /// Two squares side by side at NYC latitude, sharing the edge at -73.990.
    private let polygons: [NeighborhoodPolygon] = {
        func square(_ name: String, west: Double, east: Double) -> NeighborhoodPolygon {
            NeighborhoodPolygon(name: name, rings: [[
                CLLocationCoordinate2D(latitude: 40.700, longitude: west),
                CLLocationCoordinate2D(latitude: 40.700, longitude: east),
                CLLocationCoordinate2D(latitude: 40.710, longitude: east),
                CLLocationCoordinate2D(latitude: 40.710, longitude: west),
            ]])
        }
        return [square("West", west: -74.000, east: -73.990), square("East", west: -73.990, east: -73.980)]
    }()

    /// A point in "West", `meters` short of the shared edge.
    private func westOfEdge(_ meters: Double) -> CLLocationCoordinate2D {
        let metersPerDegree = 111_000 * cos(40.705 * .pi / 180)
        return CLLocationCoordinate2D(latitude: 40.705, longitude: -73.990 - meters / metersPerDegree)
    }

    func testDeepInsideOffersOnlyThatNeighborhood() {
        let found = HomeLocator.matches(at: westOfEdge(400), in: polygons)
        XCTAssertEqual(found.map(\.name), ["West"])
        XCTAssertEqual(found.first?.isHere, true)
    }

    func testNearTheBorderOffersTheNeighborToo() {
        let found = HomeLocator.matches(at: westOfEdge(15), in: polygons)
        XCTAssertEqual(found.map(\.name), ["West", "East"])
        XCTAssertEqual(found.map(\.isHere), [true, false])
    }

    func testJustPastHalfABlockIsNotABorderCase() {
        let found = HomeLocator.matches(at: westOfEdge(HomeLocator.borderMeters + 15), in: polygons)
        XCTAssertEqual(found.map(\.name), ["West"])
    }

    func testOutsideEverythingFindsNothing() {
        let far = CLLocationCoordinate2D(latitude: 41.5, longitude: -73.990)
        XCTAssertTrue(HomeLocator.matches(at: far, in: polygons).isEmpty)
    }

    func testPolygonNamesMapToPickableNeighborhoods() {
        XCTAssertEqual(HomeLocator.neighborhood(for: "lower east side")?.shortCode, "LES")
        XCTAssertNil(HomeLocator.neighborhood(for: "Atlantis"))
    }
}

final class BTIconTests: XCTestCase {
    func testEveryIconDrawsSomethingInsideItsGrid() {
        for icon in BTIcon.allCases {
            let box = icon.strokePath.boundingRect
            XCTAssertFalse(icon.strokePath.isEmpty, "\(icon) has no outline")
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box), "\(icon) draws outside 24x24: \(box)")
        }
    }
}

final class ShareHelperTests: XCTestCase {
    func testPostLinkIsTheWebAddressTheSiteAndAppBothUnderstand() {
        let id = UUID(uuidString: "3F2A9C1E-77B0-4D2A-9E11-5C0D2A6B8F41")!
        XCTAssertEqual(ShareHelper.postURL(id: id).absoluteString,
                       "https://blocktalk.nyc/p/3f2a9c1e-77b0-4d2a-9e11-5c0d2a6b8f41")
    }
}

final class PushAskThrottleTests: XCTestCase {
    private func scratch() -> (UserDefaults, () -> Void) {
        let suite = "PushAskThrottleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Opens a new session (as if back after an hour away) at `now`.
    private func newSession(_ defaults: UserDefaults, at now: Date) {
        PushAskThrottle.noteBackground(now: now.addingTimeInterval(-3600), defaults: defaults)
        PushAskThrottle.noteActive(now: now, defaults: defaults)
    }

    func testAskPaceIsFirmThenDailyThenWeekly() {
        let (defaults, cleanup) = scratch()
        defer { cleanup() }
        let cal = utc
        let hour: TimeInterval = 3600, day: TimeInterval = 86_400
        // Midnight UTC, so the hour offsets below stay inside one day.
        let start = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        func ask(_ t: PushAskThrottle.Trigger, _ at: Date, _ state: PushPermissionState = .undetermined) -> Bool {
            PushAskThrottle.shouldAsk(after: t, state: state, now: at, defaults: defaults, calendar: cal)
        }
        func mark(_ at: Date) { PushAskThrottle.markAsked(now: at, defaults: defaults, calendar: cal) }

        // Days 1 to 3: once a session, twice a day.
        for d in 0..<PushAskThrottle.firmDays {
            let morning = start.addingTimeInterval(Double(d) * day + 9 * hour)
            newSession(defaults, at: morning)
            XCTAssertTrue(ask(.post, morning))
            mark(morning)
            XCTAssertFalse(ask(.vote, morning.addingTimeInterval(60)), "same session")
            newSession(defaults, at: morning.addingTimeInterval(3 * hour))
            XCTAssertTrue(ask(.reply, morning.addingTimeInterval(3 * hour)))
            mark(morning.addingTimeInterval(3 * hour))
            newSession(defaults, at: morning.addingTimeInterval(6 * hour))
            XCTAssertFalse(ask(.vote, morning.addingTimeInterval(6 * hour)), "third ask in a day")
        }
        // Days 4 to 10: once a day, however many sessions.
        let day5 = start.addingTimeInterval(4 * day + 9 * hour)
        newSession(defaults, at: day5)
        XCTAssertTrue(ask(.vote, day5))
        mark(day5)
        newSession(defaults, at: day5.addingTimeInterval(4 * hour))
        XCTAssertFalse(ask(.post, day5.addingTimeInterval(4 * hour)))
        // After day 10: once a week.
        let later = start.addingTimeInterval(20 * day + 9 * hour)
        newSession(defaults, at: later)
        XCTAssertTrue(ask(.post, later))
        mark(later)
        newSession(defaults, at: later.addingTimeInterval(3 * day))
        XCTAssertFalse(ask(.post, later.addingTimeInterval(3 * day)))
        XCTAssertTrue(ask(.post, later.addingTimeInterval(7 * day)))
        // A refused phone is still asked (the sheet points to Settings); a phone
        // with push on never is.
        XCTAssertTrue(ask(.post, later.addingTimeInterval(7 * day), .denied))
        XCTAssertFalse(ask(.post, later.addingTimeInterval(7 * day), .granted))
        // A bell tap always asks until iOS has been answered.
        XCTAssertTrue(ask(.bell, later.addingTimeInterval(60)))
        XCTAssertFalse(ask(.bell, later.addingTimeInterval(60), .denied))
    }

    func testOpeningTheAppAsksOnlyFromTheSecondSession() {
        let (defaults, cleanup) = scratch()
        defer { cleanup() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(PushAskThrottle.noteActive(now: start, defaults: defaults), 1)
        XCTAssertFalse(PushAskThrottle.shouldAsk(after: .open, state: .undetermined, now: start, defaults: defaults))
        // A short trip away is the same session.
        PushAskThrottle.noteBackground(now: start.addingTimeInterval(60), defaults: defaults)
        XCTAssertEqual(PushAskThrottle.noteActive(now: start.addingTimeInterval(300), defaults: defaults), 1)
        // Half an hour away starts a new one.
        PushAskThrottle.noteBackground(now: start.addingTimeInterval(600), defaults: defaults)
        XCTAssertEqual(PushAskThrottle.noteActive(now: start.addingTimeInterval(3000), defaults: defaults), 2)
        XCTAssertTrue(PushAskThrottle.shouldAsk(after: .open, state: .undetermined,
                                                now: start.addingTimeInterval(3000), defaults: defaults))
    }

    func testNeighborhoodNamesMatchAcrossSpellings() {
        XCTAssertTrue(NeighborhoodService.sameNeighborhood("Flatiron District", "Flatiron"))
        XCTAssertTrue(NeighborhoodService.sameNeighborhood("Nolita", "NoLita"))
        XCTAssertFalse(NeighborhoodService.sameNeighborhood("Chelsea", "Clinton"))
        // The picker's short code lookup works with the database spelling too.
        XCTAssertEqual(NeighborhoodDirectory.shortCode(forName: "Flatiron"), "FLATIRON")
        XCTAssertNotNil(NeighborhoodDirectory.shortCode(forName: "NoLita"))
    }

    func testEveryBundledNameHasItsOwnKey() {
        // Two different neighborhoods must never collapse to one key.
        let names = NeighborhoodDirectory.all.map(\.name)
        XCTAssertEqual(Set(names.map(NeighborhoodService.key)).count, Set(names).count)
    }

    func testFlatironDistrictLooksUpTheDatabaseName() {
        XCTAssertEqual(NeighborhoodService.databaseName(for: "Flatiron District"), "Flatiron")
        XCTAssertEqual(NeighborhoodService.databaseName(for: "flatiron district"), "Flatiron")
        XCTAssertEqual(NeighborhoodService.databaseName(for: "Chelsea"), "Chelsea")
    }
}

final class FollowToastTests: XCTestCase {
    func testBellNeverClaimsAPushThatWillNotCome() {
        XCTAssertEqual(FollowToast.followed(phone: .granted, inAppPush: true),
                       "Following. We'll notify you about new replies.")
        for (phone, inApp) in [(PushPermissionState.granted, false), (.denied, true), (.denied, false),
                               (.undetermined, true), (.undetermined, false)] {
            XCTAssertFalse(FollowToast.followed(phone: phone, inAppPush: inApp).contains("notify"),
                           "\(phone) \(inApp)")
        }
    }

    func testInAppSwitchesDefaultOnAndClearAtSignOut() {
        let suite = "FollowToastTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(NotificationPrefsCache.followedPostsPush(defaults: defaults))
        defaults.set(false, forKey: "notif_manuallyFollowed")
        XCTAssertFalse(NotificationPrefsCache.followedPostsPush(defaults: defaults))
        XCTAssertTrue(NotificationPrefsCache.masterOn(defaults: defaults))
        defaults.set(false, forKey: "notif_master")
        XCTAssertFalse(NotificationPrefsCache.masterOn(defaults: defaults))
        NotificationPrefsCache.reset(defaults: defaults)
        XCTAssertTrue(NotificationPrefsCache.followedPostsPush(defaults: defaults))
    }
}

final class AddedPhotoTests: XCTestCase {
    func testAPhotoAddedThisSessionShowsOnThePostButNeverReplacesOne() {
        let store = ContentEditStore()
        var bare = TestFixtures.makePost()
        bare.imageUrl = nil
        store.recordPhoto(postId: bare.id, url: "https://example.com/new.jpg")
        XCTAssertEqual(store.apply(bare).imageUrl, "https://example.com/new.jpg")

        var withPhoto = bare
        withPhoto.imageUrl = "https://example.com/original.jpg"
        XCTAssertEqual(store.apply(withPhoto).imageUrl, "https://example.com/original.jpg")
    }
}
