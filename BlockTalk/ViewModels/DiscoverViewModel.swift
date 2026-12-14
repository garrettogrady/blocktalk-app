import Foundation

struct BoroughCardData: Identifiable {
    let id = UUID()
    let borough: String
    let posts: [Post]   // real posts, so each row can open its detail
}

/// A neighborhood with live posts, as the Discover randomizer shows it.
struct ActiveNeighborhood: Identifiable, Equatable {
    /// The REAL Supabase neighborhood id, used to open the correct feed. Never
    /// fabricate this; a synthetic id lands the user on an empty feed.
    let id: UUID
    let name: String
    let borough: String
    /// Its newest live post: the one line quoted on the card.
    let latestText: String
    let latestAt: Date?
    let latestAuthorId: UUID
}

@Observable
final class DiscoverViewModel {
    var boroughCards: [BoroughCardData] = []
    /// Neighborhoods the randomizer may land on: ones with recent activity, so
    /// a roll never opens a dead feed.
    var activePool: [ActiveNeighborhood] = []
    /// The neighborhood on the "Somewhere else" card right now.
    var featured: ActiveNeighborhood?
    /// How many people are talking in `featured`. Nil while unknown, in which
    /// case the card shows no count (never a false "0 talking").
    var featuredTalking: Int?
    var isLoading = false
    var error: String?

    private let postService = PostService()

    /// Every post in the city now lives on the Feed tab's "All NYC" button, so
    /// Discover is about places: one to try, the ones talking now, and the top
    /// post per borough.
    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        #if DEBUG
        if FeedDemo.isOn {
            activePool = FeedDemo.active
            boroughCards = FeedDemo.boroughCards
            if featured == nil { featured = Self.nextPick(from: activePool, excluding: nil) }
            return
        }
        #endif
        await loadBoroughCards()
        await loadRandomNeighborhoods()
    }

    /// The "Active now" list: most recently posted-in first.
    static func activeList(_ pool: [ActiveNeighborhood], limit: Int = 4) -> [ActiveNeighborhood] {
        Array(pool.sorted { ($0.latestAt ?? .distantPast) > ($1.latestAt ?? .distantPast) }.prefix(limit))
    }

    // MARK: - Top by Borough

    private func loadBoroughCards() async {
        let boroughNames = ["Manhattan", "Brooklyn", "Queens", "Bronx", "Staten Island"]
        var cards: [BoroughCardData] = []
        for borough in boroughNames {
            do {
                let posts: [Post] = try await supabase.from("posts")
                    .select(PostService.postSelect + ", neighborhood:neighborhoods!inner(borough)")
                    .eq("status", value: "live")
                    .eq("neighborhood.borough", value: borough)
                    .order("score", ascending: false)
                    .order("created_at", ascending: false)
                    .limit(1)   // one top post per borough keeps the section short
                    .execute()
                    .value
                if !posts.isEmpty {
                    cards.append(BoroughCardData(borough: borough.uppercased(), posts: posts))
                }
            } catch {
                // Skip boroughs with no posts
            }
        }
        boroughCards = cards
    }

    // MARK: - Somewhere else (one recently active neighborhood, re-rollable)

    private func loadRandomNeighborhoods() async {
        do {
            let all = try await postService.neighborhoodActivity()
            activePool = Self.recentlyActive(all)
        } catch {
            print("Discover: failed to load active neighborhoods: \(error)")
            activePool = []
            self.error = error.localizedDescription
        }
        roll()
    }

    /// Show a different neighborhood from the pool. The dice button.
    func roll() {
        featured = Self.nextPick(from: activePool, excluding: featured)
        featuredTalking = nil
        guard let picked = featured else { return }
        #if DEBUG
        if FeedDemo.isOn { return }
        #endif
        Task {
            do {
                let count: Int = try await supabase
                    .rpc("neighborhood_talking", params: ["nid": picked.id.uuidString])
                    .execute()
                    .value
                // Ignore the answer if the dice were rolled again meanwhile.
                if featured?.id == picked.id { featuredTalking = count }
            } catch {
                print("Discover: talking count unavailable for \(picked.name): \(error)")
            }
        }
    }

    /// The neighborhoods worth sending someone to: those that posted in the last
    /// 14 days. If that leaves too few to shuffle between, widen to 30 days, then
    /// to every neighborhood with a live post. Early on most of the city is
    /// quiet, so a truly random pick would usually land somewhere dead.
    static func recentlyActive(
        _ all: [ActiveNeighborhood], now: Date = Date(), minimum: Int = 3
    ) -> [ActiveNeighborhood] {
        for days in [14, 30] {
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            let recent = all.filter { ($0.latestAt ?? .distantPast) >= cutoff }
            if recent.count >= minimum { return recent }
        }
        return all
    }

    /// A random neighborhood from the pool that isn't the one already showing
    /// (so the dice always visibly change something when there is a choice).
    static func nextPick(
        from pool: [ActiveNeighborhood], excluding current: ActiveNeighborhood?
    ) -> ActiveNeighborhood? {
        let others = pool.filter { $0.id != current?.id }
        return others.randomElement() ?? pool.first
    }
}
