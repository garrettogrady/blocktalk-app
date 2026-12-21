import Foundation

/// What the Feed tab is showing: one neighborhood, or every neighborhood at once.
enum FeedScope: String {
    case neighborhood
    case city

    static let defaultsKey = "feedScope"
    /// The scope the user last chose, or nil if they have never chosen one.
    static var remembered: FeedScope? {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(FeedScope.init(rawValue:))
    }
}

/// Neighborhoods looked at lately, newest first, for the top of the picker.
enum RecentNeighborhoods {
    static let defaultsKey = "recentNeighborhoodNames"

    /// `list` with `name` moved to the front. Home never appears (it has its own
    /// button) and the list is capped.
    static func adding(_ name: String, to list: [String], home: String?, max: Int = 5) -> [String] {
        if let home, NeighborhoodService.sameNeighborhood(home, name) { return list }
        let rest = list.filter { !NeighborhoodService.sameNeighborhood($0, name) }
        return Array(([name] + rest).prefix(max))
    }

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
    }

    static func record(_ name: String, home: String?) {
        UserDefaults.standard.set(adding(name, to: load(), home: home), forKey: defaultsKey)
    }
}

@Observable
final class FeedViewModel {
    var posts: [Post] = []
    /// One neighborhood (`viewingNeighborhood`) or all of NYC.
    var scope: FeedScope = .neighborhood
    var isLoading = false
    var error: String?
    var sort: PostSort = .newest
    var timeFilter: TimeFilter = .day
    var viewingNeighborhood: Neighborhood?
    var dailyPrompt: DailyPrompt?
    /// Real number of responses to the active prompt (drives the card's "N
    /// answers"). Nil until loaded so the card can hide the count rather than
    /// show a fake one.
    var promptAnswerCount: Int?

    private let postService = PostService()
    private let promptService = DailyPromptService()

    /// Fetch the active daily prompt (was never wired — the card couldn't render)
    func loadDailyPrompt() async {
        do {
            dailyPrompt = try await promptService.fetchActivePrompt()
            // Real response count — a HEAD count query, no rows fetched.
            if let promptId = dailyPrompt?.id {
                let response = try await supabase.from("posts")
                    .select("id", head: true, count: .exact)
                    .eq("daily_prompt_id", value: promptId.uuidString)
                    .eq("status", value: "live")
                    .execute()
                promptAnswerCount = response.count
            }
        } catch {
            print("Failed to load daily prompt: \(error)")
        }
    }

    /// True when nothing in `posts` is from the last `days` days: the cue to open
    /// on All NYC instead of an empty or stale neighborhood.
    static func isQuiet(_ posts: [Post], now: Date = Date(), days: Double = 7) -> Bool {
        let cutoff = now.addingTimeInterval(-days * 86_400)
        return !posts.contains { ($0.createdAt ?? .distantPast) > cutoff }
    }

    private static func fetch(scope: FeedScope, neighborhood: Neighborhood?, sort: PostSort,
                              service: PostService) async throws -> [Post] {
        #if DEBUG
        if FeedDemo.isOn { return FeedDemo.posts(scope: scope, neighborhood: neighborhood, sort: sort) }
        #endif
        switch scope {
        case .city:
            return try await service.fetchCityWide(sort: sort, offset: 0, pageSize: 50)
        case .neighborhood:
            guard let neighborhood else { return [] }
            return try await service.fetchPosts(neighborhoodId: neighborhood.id, sort: sort)
        }
    }

    func loadPosts() async {
        if scope == .neighborhood, viewingNeighborhood == nil { return }
        isLoading = true
        error = nil

        do {
            posts = try await Self.fetch(scope: scope, neighborhood: viewingNeighborhood,
                                         sort: sort, service: postService)
        } catch {
            // A cancelled load (view went away mid-fetch) is not a failure and
            // must not put up the "Something went wrong" screen.
            if !Self.isCancellation(error) {
                self.error = error.localizedDescription
            }
        }

        isLoading = false
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    func createPost(text: String, imageUrl: String? = nil, userId: UUID) async {
        guard let neighborhood = viewingNeighborhood else { return }

        do {
            let newPost = NewPost(
                userId: userId,
                neighborhoodId: neighborhood.id,
                text: text,
                imageUrl: imageUrl
            )
            let post = try await postService.createPost(newPost)
            posts.insert(post, at: 0)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func vote(postId: UUID, userId: UUID, direction: Int) async {
        do {
            try await postService.vote(postId: postId, userId: userId, direction: direction)
            if let index = posts.firstIndex(where: { $0.id == postId }) {
                posts[index].score += direction
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Quiet re-fetch: no spinner, and the current list stays on screen until
    /// the new one arrives. Used by pull-to-refresh, returning from a post, and
    /// returning to the app, so counts (replies, votes) catch up.
    ///
    /// The fetch runs in its own task on purpose. SwiftUI cancels the
    /// pull-to-refresh task when the view re-renders mid-gesture; that used to
    /// cancel the request, which surfaced as "Something went wrong" over an
    /// empty feed. A failed quiet refresh keeps whatever is already showing.
    func refresh() async {
        let scope = self.scope
        let neighborhood = viewingNeighborhood
        if scope == .neighborhood, neighborhood == nil { return }
        let sort = self.sort
        let service = postService
        let fetch = Task {
            try await Self.fetch(scope: scope, neighborhood: neighborhood, sort: sort, service: service)
        }
        do {
            let fresh = try await fetch.value
            // Drop the result if the user switched scope, neighborhood or sort meanwhile.
            guard self.scope == scope, viewingNeighborhood?.id == neighborhood?.id,
                  self.sort == sort else { return }
            posts = fresh
            error = nil
        } catch {
            if posts.isEmpty && !Self.isCancellation(error) {
                self.error = error.localizedDescription
            }
        }
    }
}

#if DEBUG
/// Sample feed for looking at the app in the simulator without signing in
/// (Sign in with Apple and the database both need a real account):
///   xcrun simctl launch booted com.blocktalk.nyc -feedDemo
/// Debug builds only. Nothing here is real data.
enum FeedDemo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-feedDemo")

    private static func hood(_ n: Int, _ name: String, _ code: String, _ borough: String) -> Neighborhood {
        Neighborhood(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!,
                     name: name, shortCode: code, borough: borough)
    }
    static let home = hood(1, "Lower East Side", "LES", "Manhattan")
    static let neighborhoods = [
        home, hood(2, "Astoria", "AST", "Queens"), hood(3, "Williamsburg", "WBG", "Brooklyn"),
        hood(4, "East Village", "EV", "Manhattan"), hood(5, "Bushwick", "BUSH", "Brooklyn"),
    ]
    static let user = BlockTalkUser(id: UUID(), username: "demo_blocktalker", userNumber: 7,
                                    homeNeighborhoodId: home.id)

    static func neighborhood(id: UUID) -> Neighborhood? { neighborhoods.first { $0.id == id } }

    /// Sample notifications for the You tab and the notifications page.
    /// -feedDemoAllRead starts them read.
    static var notifications: [BTNotification] {
        let read = ProcessInfo.processInfo.arguments.contains("-feedDemoAllRead")
        let post = UUID(uuidString: "00000000-0000-0000-0001-000000000000")
        let rows: [(String, String, String, Bool, Double)] = [
            ("reply", "@quietpigeon replied to your post", "I think they're renovating, saw a permit in the window", true, 4),
            ("vote", "2 people upvoted your post", "Is the bodega on Clinton and Rivington closed for good", true, 20),
            ("reply", "@delancey_dan replied to your comment", "Same, I waited 40 minutes last Sunday", true, 60),
            ("weekly_prompt", "This week's prompt is live", "What's the most underrated block in your neighborhood?", false, 2 * 1440),
            ("vote", "Someone upvoted your comment", "The sax guy is there every Friday", false, 3 * 1440),
        ]
        return rows.map { r in
            BTNotification(id: UUID(), userId: user.id, kind: r.0, title: r.1, preview: r.2,
                           unread: r.3 && !read, relatedPostId: r.0 == "weekly_prompt" ? nil : post,
                           createdAt: Date().addingTimeInterval(-r.4 * 60))
        }
    }

    /// (neighborhood index, author, author's home code, hours ago, score, replies, text)
    private static let rows: [(Int, String, String, Double, Int, Int, String)] = [
        (0, "horsin_around", "MURRAY", 2, 6, 1, "Bar on Essex serves drinks in mugs. Ancient pics on the walls, a nice touch."),
        (1, "steinway_sal", "AST", 3, 11, 4, "Ditmars has had the same pothole since spring. It has a name now."),
        (2, "bedford_ave", "WBG", 5, 4, 2, "Line for the bagel place is around the corner again."),
        (0, "perpetual_seagull", "KIPS", 7, 2, 0, "Toilets clogged at Essex.. on to the next"),
        (3, "tompkins_sq", "EV", 9, 15, 6, "Whoever plays sax by the dog run at 8am: respect, but also why."),
        (0, "thekingofqueens", "LIC", 26, 3, 1, "Essex screws you with the wait time"),
        (4, "jefferson_l", "BUSH", 30, 8, 3, "New mural on Troutman went up overnight. Best one on the block."),
        (1, "astoria_park_run", "AST", 50, 5, 0, "Track at the park is finally dry."),
    ]

    static func posts(scope: FeedScope, neighborhood: Neighborhood?, sort: PostSort) -> [Post] {
        let now = Date()
        var all: [Post] = rows.enumerated().map { i, r in
            Post(id: UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", i))!,
                 userId: UUID(uuidString: String(format: "00000000-0000-0000-0002-%012d", i))!,
                 neighborhoodId: neighborhoods[r.0].id, text: r.6, isDailyPrompt: false,
                 score: r.4, upvoteCount: r.4, downvoteCount: 0, replyCount: r.5, reportCount: 0,
                 status: .live, createdAt: now.addingTimeInterval(-r.3 * 3600),
                 author: PostAuthor(username: r.1, userNumber: 140 + i,
                                    home: .init(shortCode: r.2), aura: 40 + i * 30, earlyMember: true))
        }
        if scope == .neighborhood {
            guard let neighborhood else { return [] }
            let ids = Set(neighborhoods.filter { NeighborhoodService.sameNeighborhood($0.name, neighborhood.name) }.map(\.id))
            all = all.filter { ids.contains($0.neighborhoodId) }
        }
        switch sort {
        case .newest: break
        case .oldest: all.reverse()
        case .mostLiked: all.sort { $0.score > $1.score }
        case .mostDisliked: all.sort { $0.score < $1.score }
        }
        return all
    }

    /// Stand-in for the "active now" lists in the picker and on Discover.
    static var active: [ActiveNeighborhood] {
        let now = Date()
        return [(3, 1.0), (1, 3.0), (2, 5.0), (4, 30.0)].map { i, h in
            ActiveNeighborhood(id: neighborhoods[i].id, name: neighborhoods[i].name,
                               borough: neighborhoods[i].borough,
                               latestText: rows.first { $0.0 == i }?.6 ?? "",
                               latestAt: now.addingTimeInterval(-h * 3600), latestAuthorId: UUID())
        }
    }

    /// Stand-in for Discover's top post per borough.
    static var boroughCards: [BoroughCardData] {
        let all = posts(scope: .city, neighborhood: nil, sort: .mostLiked)
        return ["Manhattan", "Brooklyn", "Queens"].compactMap { borough in
            let ids = Set(neighborhoods.filter { $0.borough == borough }.map(\.id))
            guard let top = all.first(where: { ids.contains($0.neighborhoodId) }) else { return nil }
            return BoroughCardData(borough: borough.uppercased(), posts: [top])
        }
    }
}
#endif
