import Foundation

struct PostService {
    /// Embeds the author (username / number / home short code) so cards render
    /// real identity instead of the placeholder default.
    static let postSelect = "*, author:users!posts_user_id_fkey(username, user_number, aura, early_member, home:neighborhoods(short_code))"

    /// City-wide feed for Discover — live posts from EVERY neighborhood, ordered
    /// by the same sort options as a single-neighborhood feed. No neighborhood
    /// filter. This is the cross-NYC reading surface + a cold-start density hedge:
    /// even when any one neighborhood is quiet, Discover pools all of them.
    func fetchCityWide(sort: PostSort = .mostLiked, offset: Int = 0, pageSize: Int = 15) async throws -> [Post] {
        let orderColumn: String
        let ascending: Bool
        switch sort {
        case .newest:       orderColumn = "created_at"; ascending = false
        case .oldest:       orderColumn = "created_at"; ascending = true
        case .mostLiked:    orderColumn = "score";      ascending = false
        case .mostDisliked: orderColumn = "score";      ascending = true
        }
        let ordered = supabase.from("posts")
            .select(PostService.postSelect)
            .eq("status", value: "live")
            .order(orderColumn, ascending: ascending)
        // Break score-sort ties by recency so paging is stable (a stable secondary
        // key prevents rows from reshuffling between pages).
        let query = (sort == .mostLiked || sort == .mostDisliked)
            ? ordered.order("created_at", ascending: false)
            : ordered
        // Page via range so the feed can load forever, a page at a time.
        return try await query.range(from: offset, to: offset + pageSize - 1).execute().value
    }

    /// Neighborhoods with live posts, newest activity first: the pool the
    /// Discover randomizer draws from, each with its latest post (shown as the
    /// one line on the card). Deduped client-side from a capped recent-posts
    /// fetch, so a neighborhood only appears if it posted within the newest
    /// `sampleCap` posts city-wide. At scale this should become an RPC.
    func neighborhoodActivity(sampleCap: Int = 400) async throws -> [ActiveNeighborhood] {
        struct Row: Decodable {
            let text: String
            let createdAt: Date?
            let userId: UUID
            let neighborhood: Nb?
            struct Nb: Decodable { let id: UUID; let name: String; let borough: String }
            enum CodingKeys: String, CodingKey {
                case text, neighborhood
                case createdAt = "created_at"
                case userId = "user_id"
            }
        }
        let rows: [Row] = try await supabase.from("posts")
            .select("text, created_at, user_id, neighborhood:neighborhoods!inner(id, name, borough)")
            .eq("status", value: "live")
            .order("created_at", ascending: false)
            .limit(sampleCap)
            .execute()
            .value
        // Rows arrive newest first, so the first one seen per neighborhood is
        // its latest post.
        var seen = Set<UUID>()
        var out: [ActiveNeighborhood] = []
        for r in rows {
            guard let nb = r.neighborhood, seen.insert(nb.id).inserted else { continue }
            out.append(ActiveNeighborhood(
                id: nb.id, name: nb.name, borough: nb.borough,
                latestText: r.text, latestAt: r.createdAt, latestAuthorId: r.userId))
        }
        return out
    }

    func fetchPosts(neighborhoodId: UUID, sort: PostSort = .newest, limit: Int = 50) async throws -> [Post] {
        let orderColumn: String
        let ascending: Bool
        switch sort {
        case .newest:       orderColumn = "created_at"; ascending = false
        case .oldest:       orderColumn = "created_at"; ascending = true
        case .mostLiked:    orderColumn = "score";      ascending = false
        case .mostDisliked: orderColumn = "score";      ascending = true
        }
        let ordered = supabase.from("posts")
            .select(PostService.postSelect)
            .eq("neighborhood_id", value: neighborhoodId.uuidString)
            .eq("status", value: "live")
            .order(orderColumn, ascending: ascending)
        // Score sorts tie constantly (lots of 0/1-score posts) — break ties by
        // recency so the list is stable instead of reshuffling each fetch.
        // NOTE: "Most Disliked" ranks by *lowest net score*, which is only a
        // rough proxy. A true most-downvoted ordering needs a real downvote
        // tally on the payload — that's the backend voting item (handoff §1).
        let query = (sort == .mostLiked || sort == .mostDisliked)
            ? ordered.order("created_at", ascending: false)
            : ordered
        return try await query
            .limit(limit)
            .execute()
            .value
    }

    func fetchPost(id: UUID) async throws -> Post? {
        let posts: [Post] = try await supabase.from("posts")
            .select(PostService.postSelect)
            .eq("id", value: id.uuidString)
            .limit(1)
            .execute()
            .value
        return posts.first
    }

    /// Fills in `author` for posts that came back without the users join (the
    /// Personal Board RPCs return bare post rows). One lookup per page, keyed by
    /// the distinct authors on it, so it stays well under URL-length limits.
    func attachingAuthors(to posts: [Post]) async throws -> [Post] {
        let authorIds = Set(posts.filter { $0.author == nil }.map(\.userId))
        guard !authorIds.isEmpty else { return posts }

        struct AuthorRow: Decodable {
            let id: UUID
            let username: String?
            let userNumber: Int?
            let home: PostAuthor.HomeRef?
            let aura: Int?
            let earlyMember: Bool?
            enum CodingKeys: String, CodingKey {
                case id, username, home, aura
                case userNumber = "user_number"
                case earlyMember = "early_member"
            }
        }
        let rows: [AuthorRow] = try await supabase.from("users")
            .select("id, username, user_number, aura, early_member, home:neighborhoods(short_code)")
            .in("id", values: authorIds.map(\.uuidString))
            .execute()
            .value
        let authors = Dictionary(uniqueKeysWithValues: rows.map {
            ($0.id, PostAuthor(username: $0.username, userNumber: $0.userNumber, home: $0.home, aura: $0.aura, earlyMember: $0.earlyMember))
        })

        return posts.map { post in
            guard post.author == nil, let author = authors[post.userId] else { return post }
            var post = post
            post.author = author
            return post
        }
    }

    func fetchPostForPin(_ pinId: UUID) async throws -> Post? {
        let posts: [Post] = try await supabase.from("posts")
            .select(PostService.postSelect)
            .eq("pin_id", value: pinId.uuidString)
            .eq("status", value: "live")
            .order("created_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return posts.first
    }

    /// Every live post attached to any of these pins, newest first. Used when
    /// several street comments are tagged to the same business.
    func fetchPosts(forPinIds pinIds: [UUID]) async throws -> [Post] {
        guard !pinIds.isEmpty else { return [] }
        return try await supabase.from("posts")
            .select(PostService.postSelect)
            .in("pin_id", values: pinIds.map(\.uuidString))
            .eq("status", value: "live")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Activity per pin for the map's live pulse. Weighs a reply 2× a vote and
    /// sums across the pin's live posts. Returns pinId → raw score.
    func fetchPinActivity(pinIds: [UUID]) async throws -> [UUID: Int] {
        guard !pinIds.isEmpty else { return [:] }
        struct Row: Decodable {
            let pinId: UUID
            let replyCount: Int
            let upvoteCount: Int
            let downvoteCount: Int
            enum CodingKeys: String, CodingKey {
                case pinId = "pin_id"
                case replyCount = "reply_count"
                case upvoteCount = "upvote_count"
                case downvoteCount = "downvote_count"
            }
        }
        let rows: [Row] = try await supabase.from("posts")
            .select("pin_id, reply_count, upvote_count, downvote_count")
            .in("pin_id", values: pinIds.map(\.uuidString))
            .eq("status", value: "live")
            .execute()
            .value
        var out: [UUID: Int] = [:]
        for r in rows {
            out[r.pinId, default: 0] += r.replyCount * 2 + r.upvoteCount + r.downvoteCount
        }
        return out
    }

    func createPost(_ post: NewPost) async throws -> Post {
        return try await supabase.from("posts")
            .insert(post)
            .select(PostService.postSelect)
            .single()
            .execute()
            .value
    }

    func vote(postId: UUID, userId: UUID, direction: Int) async throws {
        // onConflict on (user_id, post_id) so switching up↔down UPDATES the
        // existing row instead of hitting the UNIQUE constraint and throwing.
        try await supabase.from("votes")
            .upsert([
                "user_id": userId.uuidString,
                "post_id": postId.uuidString,
                "direction": "\(direction)",
            ], onConflict: "user_id,post_id")
            .execute()
    }

    func removeVote(postId: UUID, userId: UUID) async throws {
        try await supabase.from("votes")
            .delete()
            .eq("user_id", value: userId.uuidString)
            .eq("post_id", value: postId.uuidString)
            .execute()
    }

    /// Report a post, or a reply when `isReply` is true (needs script 00049:
    /// before it, reports could only point at a post).
    func report(postId: UUID, reporterId: UUID, reason: String, freeText: String?,
                isReply: Bool = false) async throws {
        let target = isReply ? "reply_id" : "post_id"
        var data: [String: String] = [
            "reporter_id": reporterId.uuidString,
            target: postId.uuidString,
            "reason": reason,
        ]
        if let freeText { data["free_text"] = freeText }

        try await supabase.from("reports")
            .upsert(data, onConflict: "reporter_id,\(target)", ignoreDuplicates: true)
            .execute()
    }
}

struct NewPost: Encodable {
    let userId: UUID
    let neighborhoodId: UUID
    let text: String
    var imageUrl: String?
    var pinId: UUID?
    var isDailyPrompt: Bool = false
    var dailyPromptId: UUID?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case neighborhoodId = "neighborhood_id"
        case text
        case imageUrl = "image_url"
        case pinId = "pin_id"
        case isDailyPrompt = "is_daily_prompt"
        case dailyPromptId = "daily_prompt_id"
    }
}

enum PostSort: String, CaseIterable {
    case newest = "Newest Posts"
    case oldest = "Oldest Posts"
    case mostLiked = "Most Upvoted"
    case mostDisliked = "Most Downvoted"
}

struct DailyPromptService {
    /// The currently-active prompt (now within [active_from, active_until]).
    func fetchActivePrompt() async throws -> DailyPrompt? {
        let now = ISO8601DateFormatter().string(from: Date())
        let prompts: [DailyPrompt] = try await supabase.from("daily_prompts")
            .select()
            .lte("active_from", value: now)
            .gte("active_until", value: now)
            .order("active_from", ascending: false)
            .limit(1)
            .execute()
            .value
        return prompts.first
    }
}

enum TimeFilter: String, CaseIterable {
    case day = "Last 24 hours"
    case week = "Last week"
    case month = "Last month"
    case all = "All time"

    var date: Date? {
        let calendar = Calendar.current
        switch self {
        case .day: return calendar.date(byAdding: .day, value: -1, to: Date())
        case .week: return calendar.date(byAdding: .weekOfYear, value: -1, to: Date())
        case .month: return calendar.date(byAdding: .month, value: -1, to: Date())
        case .all: return nil
        }
    }
}
