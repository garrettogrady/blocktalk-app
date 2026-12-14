import XCTest
@testable import BlockTalk

final class PostDetailViewModelTests: XCTestCase {

    // MARK: - insert at root

    func testInsertAtRoot() {
        let vm = PostDetailViewModel()
        var nodes: [Reply] = []
        let reply = TestFixtures.makeReply(depth: 5) // depth should be reset to 0

        vm.insert(reply, under: nil, into: &nodes)

        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes[0].depth, 0)
        XCTAssertNil(nodes[0].parentReplyId)
    }

    // MARK: - insert under parent

    func testInsertUnderParent() {
        let vm = PostDetailViewModel()
        let parentId = UUID()
        let parent = TestFixtures.makeReply(id: parentId, depth: 0)
        var nodes: [Reply] = [parent]

        let child = TestFixtures.makeReply(text: "child reply")
        vm.insert(child, under: parentId, into: &nodes)

        XCTAssertEqual(nodes.count, 1) // child nested, not appended
        XCTAssertEqual(nodes[0].children?.count, 1)
        XCTAssertEqual(nodes[0].children?[0].depth, 1)
        XCTAssertEqual(nodes[0].children?[0].parentReplyId, parentId)
    }

    // MARK: - depth capped at maxDepth

    func testDepthCappedAtMaxDepth() {
        let vm = PostDetailViewModel()
        let parentId = UUID()
        let parent = TestFixtures.makeReply(id: parentId, depth: Reply.maxDepth)
        var nodes: [Reply] = [parent]

        let child = TestFixtures.makeReply(text: "deep reply")
        vm.insert(child, under: parentId, into: &nodes)

        let insertedDepth = nodes[0].children?[0].depth ?? -1
        XCTAssertEqual(insertedDepth, Reply.maxDepth, "Depth should not exceed maxDepth (\(Reply.maxDepth))")
    }

    // MARK: - non-existent parent falls back to root

    func testNonExistentParentFallsBackToRoot() {
        let vm = PostDetailViewModel()
        var nodes: [Reply] = [TestFixtures.makeReply()]

        let orphan = TestFixtures.makeReply(text: "orphan")
        vm.insert(orphan, under: UUID(), into: &nodes) // bogus parent ID

        XCTAssertEqual(nodes.count, 2, "Orphan should be appended at root")
        XCTAssertEqual(nodes[1].depth, 0)
        XCTAssertNil(nodes[1].parentReplyId)
    }

    // MARK: - graft

    func testGraftFindsNestedParent() {
        let vm = PostDetailViewModel()
        let grandparentId = UUID()
        let parentId = UUID()
        let grandparent = TestFixtures.makeReply(
            id: grandparentId,
            depth: 0,
            children: [TestFixtures.makeReply(id: parentId, depth: 1)]
        )
        var nodes: [Reply] = [grandparent]

        let child = TestFixtures.makeReply(text: "deep child")
        let found = vm.graft(child, under: parentId, into: &nodes)

        XCTAssertTrue(found)
        XCTAssertEqual(nodes[0].children?[0].children?.count, 1)
    }

    func testGraftReturnsFalseWhenParentNotFound() {
        let vm = PostDetailViewModel()
        var nodes: [Reply] = [TestFixtures.makeReply()]

        let found = vm.graft(TestFixtures.makeReply(), under: UUID(), into: &nodes)
        XCTAssertFalse(found)
    }

    // MARK: - replyHasHate

    func testReplyHasHateCleanText() {
        let vm = PostDetailViewModel()
        vm.replyText = "Great post!"
        XCTAssertFalse(vm.replyHasHate)
    }

    func testReplyHasHateWithSlur() {
        let vm = PostDetailViewModel()
        vm.replyText = "shut up faggot"
        XCTAssertTrue(vm.replyHasHate)
    }

    func testReplyHasHateEmptyText() {
        let vm = PostDetailViewModel()
        vm.replyText = ""
        XCTAssertFalse(vm.replyHasHate)
    }

    // MARK: - reply target quote

    func testReplyingToTextFindsNestedComment() {
        let vm = PostDetailViewModel()
        let childId = UUID()
        let child = TestFixtures.makeReply(id: childId, text: "Tell me more Mr Tofu", depth: 1)
        vm.replies = [TestFixtures.makeReply(text: "It's a front", children: [child])]

        XCTAssertNil(vm.replyingToText, "No comment picked: replying to the post")

        vm.replyingTo = (id: childId, username: "astoriamerchant")
        XCTAssertEqual(vm.replyingToText, "Tell me more Mr Tofu")

        vm.replyingTo = (id: UUID(), username: "ghost")
        XCTAssertNil(vm.replyingToText, "Unknown comment: name only, no quote")
    }
}

// MARK: - Discover randomizer

final class DiscoverRandomizerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func place(_ name: String, daysAgo: Double) -> ActiveNeighborhood {
        ActiveNeighborhood(
            id: UUID(), name: name, borough: "Queens", latestText: "hi",
            latestAt: now.addingTimeInterval(-daysAgo * 86_400), latestAuthorId: UUID())
    }

    func testKeepsOnlyTheLastTwoWeeksWhenEnoughAreActive() {
        let all = [place("A", daysAgo: 1), place("B", daysAgo: 5), place("C", daysAgo: 13),
                   place("D", daysAgo: 20), place("E", daysAgo: 90)]
        let pool = DiscoverViewModel.recentlyActive(all, now: now)
        XCTAssertEqual(pool.map(\.name), ["A", "B", "C"])
    }

    func testWidensToThirtyDaysWhenTwoWeeksIsTooThin() {
        let all = [place("A", daysAgo: 1), place("B", daysAgo: 20), place("C", daysAgo: 29),
                   place("D", daysAgo: 90)]
        let pool = DiscoverViewModel.recentlyActive(all, now: now)
        XCTAssertEqual(pool.map(\.name), ["A", "B", "C"])
    }

    func testFallsBackToEveryNeighborhoodWithPostsWhenTheCityIsQuiet() {
        let all = [place("A", daysAgo: 1), place("B", daysAgo: 60), place("C", daysAgo: 200)]
        XCTAssertEqual(DiscoverViewModel.recentlyActive(all, now: now).count, 3)
        XCTAssertTrue(DiscoverViewModel.recentlyActive([], now: now).isEmpty)
    }

    func testRollNeverRepeatsTheCurrentPickWhenThereIsAChoice() {
        let a = place("A", daysAgo: 1), b = place("B", daysAgo: 2)
        for _ in 0..<20 {
            XCTAssertEqual(DiscoverViewModel.nextPick(from: [a, b], excluding: a), b)
        }
        XCTAssertEqual(DiscoverViewModel.nextPick(from: [a], excluding: a), a)
        XCTAssertNil(DiscoverViewModel.nextPick(from: [], excluding: nil))
    }
}

// MARK: - Notifications and the in-app banner

@MainActor
final class NotificationBannerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ title: String = "x", unread: Bool = true, minutesAgo: Double = 0,
                     postId: UUID? = nil) -> BTNotification {
        BTNotification(id: UUID(), userId: UUID(), kind: "reply", title: title, preview: "p",
                       unread: unread, relatedPostId: postId,
                       createdAt: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testOnlyUnseenUnreadRecentRowsBecomeBanners() {
        let seen = row("seen"), read = row("read", unread: false)
        let old = row("old", minutesAgo: 30), fresh = row("fresh", minutesAgo: 1)
        let out = NotificationStore.freshRows(in: [fresh, seen, read, old], known: [seen.id], now: now)
        XCTAssertEqual(out.map(\.title), ["fresh"])
    }

    func testARowThatCountsUpInPlaceDoesNotBannerAgain() {
        var grouped = row("Someone upvoted your post")
        let known: Set<UUID> = [grouped.id]
        grouped.unread = true
        XCTAssertTrue(NotificationStore.freshRows(in: [grouped], known: known, now: now).isEmpty)
    }

    func testBannersShowOneAtATimeThenFoldIntoASummary() {
        let a = BannerItem(row("a")), b = BannerItem(row("b")), c = BannerItem(row("c"))
        XCTAssertNil(BannerCenter.next(from: []))

        let two = BannerCenter.next(from: [a, b])
        XCTAssertEqual(two?.show.line1, "a")
        XCTAssertEqual(two?.rest.map(\.line1), ["b"])

        let three = BannerCenter.next(from: [a, b, c])
        XCTAssertEqual(three?.show.line1, "3 new notifications")
        XCTAssertTrue(three?.show.isSummary ?? false)
        XCTAssertEqual(three?.rest.count, 0)
    }

    func testPushAndListRowForTheSamePostShareADedupeKey() {
        let postId = UUID(), replyId = UUID()
        let fromPush = BannerItem(pushTitle: "@a replied to your post", pushBody: "hello",
                                  userInfo: ["post_id": postId.uuidString, "reply_id": replyId.uuidString,
                                             "kind": "reply"])
        let fromRow = BannerItem(row("Someone replied to your post", postId: postId))
        XCTAssertEqual(fromPush?.dedupeKey, fromRow.dedupeKey)
        XCTAssertEqual(fromPush?.replyId, replyId)
        XCTAssertEqual(fromPush?.line2, "hello")
        XCTAssertNil(BannerItem(pushTitle: "", pushBody: "", userInfo: [:]))
    }

    func testModerationBannerIsTheWarningOne() {
        let item = BannerItem(line1: "Your post is under review", line2: nil, kind: "moderation",
                              postId: nil, replyId: nil, notificationId: nil)
        XCTAssertTrue(item.isWarning)
        XCTAssertFalse(BannerItem(row()).isWarning)
    }

    func testPreferencesDecodeBeforeTheVotesColumnExists() throws {
        let json = """
        {"user_id":"\(UUID().uuidString)","master_enabled":true,"replies":false,"replied_to":true,
         "manually_followed":true,"weekly_prompt":true,"authority":true}
        """
        let prefs = try JSONDecoder().decode(NotificationPreferences.self, from: Data(json.utf8))
        XCTAssertTrue(prefs.votes)
        XCTAssertFalse(prefs.replies)
    }

    func testNotificationDecodesWithAndWithoutACommentId() throws {
        let replyId = UUID()
        let base = "\"id\":\"\(UUID().uuidString)\",\"user_id\":\"\(UUID().uuidString)\",\"kind\":\"reply\",\"title\":\"t\",\"unread\":true"
        let with = try JSONDecoder().decode(
            BTNotification.self, from: Data("{\(base),\"related_reply_id\":\"\(replyId.uuidString)\"}".utf8))
        let without = try JSONDecoder().decode(BTNotification.self, from: Data("{\(base)}".utf8))
        XCTAssertEqual(with.relatedReplyId, replyId)
        XCTAssertNil(without.relatedReplyId)
    }
}

// MARK: - Feed scope (home / All NYC)

final class FeedScopeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func post(daysAgo: Double) -> Post {
        Post(id: UUID(), userId: UUID(), neighborhoodId: UUID(), text: "x", isDailyPrompt: false,
             score: 0, upvoteCount: 0, downvoteCount: 0, replyCount: 0, reportCount: 0,
             status: .live, createdAt: now.addingTimeInterval(-daysAgo * 86_400))
    }

    func testANeighborhoodIsQuietWhenNothingIsFromTheLastWeek() {
        XCTAssertTrue(FeedViewModel.isQuiet([], now: now))
        XCTAssertTrue(FeedViewModel.isQuiet([post(daysAgo: 8), post(daysAgo: 40)], now: now))
        XCTAssertFalse(FeedViewModel.isQuiet([post(daysAgo: 40), post(daysAgo: 2)], now: now))
    }

    func testRecentNeighborhoodsMoveToTheFrontWithoutDuplicates() {
        var list = RecentNeighborhoods.adding("Astoria", to: [], home: "Lower East Side")
        list = RecentNeighborhoods.adding("Williamsburg", to: list, home: "Lower East Side")
        list = RecentNeighborhoods.adding("Astoria", to: list, home: "Lower East Side")
        XCTAssertEqual(list, ["Astoria", "Williamsburg"])
    }

    func testHomeIsNeverListedAsRecentAndTheListIsCapped() {
        XCTAssertEqual(RecentNeighborhoods.adding("Lower East Side", to: ["Astoria"], home: "Lower East Side"),
                       ["Astoria"])
        var list: [String] = []
        for name in ["A", "B", "C", "D", "E", "F", "G"] {
            list = RecentNeighborhoods.adding(name, to: list, home: nil)
        }
        XCTAssertEqual(list, ["G", "F", "E", "D", "C"])
    }
}

final class DiscoverActiveListTests: XCTestCase {
    private func hood(_ name: String, hoursAgo: Double?, now: Date) -> ActiveNeighborhood {
        ActiveNeighborhood(id: UUID(), name: name, borough: "Queens", latestText: "",
                           latestAt: hoursAgo.map { now.addingTimeInterval(-$0 * 3600) }, latestAuthorId: UUID())
    }

    func testActiveListIsNewestFirstAndCapped() {
        let now = Date()
        let pool = [hood("C", hoursAgo: 9, now: now), hood("A", hoursAgo: 1, now: now),
                    hood("None", hoursAgo: nil, now: now), hood("B", hoursAgo: 3, now: now)]
        XCTAssertEqual(DiscoverViewModel.activeList(pool).map(\.name), ["A", "B", "C", "None"])
        XCTAssertEqual(DiscoverViewModel.activeList(pool, limit: 2).map(\.name), ["A", "B"])
    }
}
