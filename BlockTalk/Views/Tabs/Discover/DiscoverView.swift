import SwiftUI

struct DiscoverView: View {
    @Environment(AppState.self) private var appState
    @Environment(NeighborhoodCache.self) private var neighborhoodCache
    @Environment(PinStore.self) private var pinStore
    @Environment(BlockStore.self) private var blockStore
    @State private var viewModel = DiscoverViewModel()
    @State private var showSearch = false

    private let boroughs = ["Manhattan", "Brooklyn", "Queens", "Bronx", "Staten Island"]

    private var filteredTrending: [Post] {
        viewModel.trendingPosts.filter { !blockStore.isBlocked($0.userId) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BTSpacing.xxl) {
                    // Title + search (grouped tight)
                    VStack(alignment: .leading, spacing: BTSpacing.md) {
                        Text("Discover")
                            .font(BTFont.display(size: 30))
                            .foregroundStyle(Color.btText)
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.top, BTSpacing.sm)

                    // Search bar
                    Button {
                        showSearch = true
                    } label: {
                        HStack(spacing: BTSpacing.md) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 15))
                                .foregroundStyle(Color.btText3)
                            Text("Search across NYC")
                                .font(BTFont.body(size: 15))
                                .foregroundStyle(Color.btText3)
                            Spacer()
                        }
                        .padding(BTSpacing.md)
                        .background(Color.btSurface)
                        .cornerRadius(BTRadius.md)
                        .overlay(
                            RoundedRectangle(cornerRadius: BTRadius.md)
                                .stroke(Color.btLine, lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, BTSpacing.lg)
                    }

                    // Content — loading / error / sections (a failed load must
                    // not read as an empty Discover).
                    if viewModel.isLoading && viewModel.trendingPosts.isEmpty {
                        ProgressView()
                            .tint(Color.btText3)
                            .frame(maxWidth: .infinity)
                            .padding(.top, BTSpacing.xxxl)
                    } else if viewModel.error != nil && viewModel.trendingPosts.isEmpty {
                        LoadErrorView { Task { await viewModel.load() } }
                    } else if viewModel.trendingPosts.isEmpty && viewModel.boroughCards.isEmpty && viewModel.activePool.isEmpty {
                        // Nothing anywhere yet — a proper empty state beats three bare
                        // section headers with nothing under them.
                        VStack(spacing: BTSpacing.md) {
                            Image(systemName: "map")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.btText3)
                            Text("Nothing to discover yet")
                                .font(BTFont.body(size: 15))
                                .foregroundStyle(Color.btText3)
                            Text("Be the first to post in your neighborhood.")
                                .font(BTFont.body(size: 13))
                                .foregroundStyle(Color.btText3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, BTSpacing.xxxl)
                    } else {
                    // Top by Borough — above the feed so it's always reachable
                    // (the paginated feed below grows downward and would otherwise
                    // bury these). [Reorder: git revert this commit for the old order.]
                    VStack(alignment: .leading, spacing: BTSpacing.md) {
                        BTIconLabel(icon: .map, title: "Top by Borough", iconSize: 17, spacing: 7, iconColor: .btLime)
                            .font(BTFont.bodyBold(size: 16))
                            .foregroundStyle(Color.btText)
                            .padding(.horizontal, BTSpacing.lg)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: BTSpacing.md) {
                                ForEach(viewModel.boroughCards) { card in
                                    BoroughCard(borough: card.borough, posts: card.posts)
                                }
                            }
                            .padding(.horizontal, BTSpacing.lg)
                        }
                    }

                    // One recently active neighborhood, with a dice button that
                    // rolls another. Hidden when nowhere has posts yet.
                    if let featured = viewModel.featured {
                        VStack(alignment: .leading, spacing: BTSpacing.md) {
                            BTIconLabel(icon: .dice, title: "Somewhere else", iconSize: 17, spacing: 7, iconColor: .btLime)
                                .font(BTFont.bodyBold(size: 16))
                                .foregroundStyle(Color.btText)
                                .padding(.horizontal, BTSpacing.lg)

                            somewhereElseCard(featured)
                                .padding(.horizontal, BTSpacing.lg)
                        }
                    }

                    // City-wide feed — LAST, so its "Load more" growth extends the
                    // bottom of the page instead of pushing the sections above away.
                    VStack(alignment: .leading, spacing: BTSpacing.md) {
                        HStack {
                            BTIconLabel(icon: .flame, title: "All of NYC", iconSize: 17, spacing: 7, iconColor: .btLime)
                                .font(BTFont.bodyBold(size: 16))
                                .foregroundStyle(Color.btText)
                            Spacer()
                        }
                        .padding(.horizontal, BTSpacing.lg)

                        // Sort control (Most Liked / Newest / …) — reloads the feed.
                        SortFilter(sort: $viewModel.sort)
                            .padding(.horizontal, BTSpacing.lg)

                        // The top post gets the featured treatment only when sorted
                        // by "top" (Most Liked); other sorts read as a flat list.
                        if viewModel.sort == .mostLiked, let topPost = filteredTrending.first {
                            NavigationLink(value: topPost) {
                                TrendingCard(post: topPost)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, BTSpacing.lg)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredTrending.dropFirst())) { post in
                                    postRow(post)
                                }
                            }
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(filteredTrending) { post in
                                    postRow(post)
                                }
                            }
                        }

                        // Load more — appends the next page at the very bottom.
                        if viewModel.canLoadMore {
                            Button {
                                Task {
                                    await viewModel.loadMore()
                                    await pinStore.ensureLoaded(for: viewModel.trendingPosts)
                                }
                            } label: {
                                HStack(spacing: BTSpacing.sm) {
                                    if viewModel.isLoadingMore {
                                        ProgressView().tint(Color.btText3)
                                    } else {
                                        Text("Load more")
                                            .font(BTFont.bodySemibold(size: 14))
                                        Image(systemName: "arrow.down")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                }
                                .foregroundStyle(Color.btText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, BTSpacing.md)
                                .background(Color.btSurface)
                                .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isLoadingMore)
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.top, BTSpacing.sm)
                        }
                    }
                    }

                    Spacer(minLength: BTSpacing.xxxl)
                }
            }
            .background(Color.btBg)
            .refreshable {
                // Own task: SwiftUI cancels the refresh task on re-render, which
                // would cancel the requests and show a load error.
                await Task {
                    await viewModel.load()
                    await pinStore.ensureLoaded(for: viewModel.trendingPosts)
                }.value
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSearch) {
                SearchView(scope: .global)
            }
            .navigationDestination(for: Post.self) { post in
                PostDetailView(post: post)
            }
            .task {
                await viewModel.load()
                await pinStore.ensureLoaded(for: viewModel.trendingPosts)
            }
            // Changing the sort re-fetches just the city-wide feed.
            .onChange(of: viewModel.sort) {
                Task {
                    await viewModel.reloadTrending()
                    await pinStore.ensureLoaded(for: viewModel.trendingPosts)
                }
            }
        }
    }

    /// One post in the city-wide feed — tappable into its detail.
    private func postRow(_ post: Post) -> some View {
        Group {
            NavigationLink(value: post) {
                PostCard(post: post)
            }
            .buttonStyle(.plain)
            Divider().background(Color.btLine)
        }
    }

    /// The randomizer card: where it is, how many are talking, one line from
    /// there. Tapping the card opens that feed; the dice rolls another.
    private func somewhereElseCard(_ n: ActiveNeighborhood) -> some View {
        HStack(spacing: BTSpacing.md) {
            Button {
                openNeighborhoodFeed(n)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(cardEyebrow(n))
                        .font(BTFont.monoBold(size: 9))
                        .tracking(0.5)
                        .foregroundStyle(Color.btText3)
                    Text(n.name)
                        .font(BTFont.bodySemibold(size: 15))
                        .foregroundStyle(Color.btText)
                        .lineLimit(1)
                    // Don't quote someone the reader has blocked.
                    if !blockStore.isBlocked(n.latestAuthorId) {
                        Text("\u{201C}\(n.latestText)\u{201D}")
                            .font(BTFont.body(size: 12))
                            .foregroundStyle(Color.btText2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this neighborhood's feed")

            Button {
                withAnimation(.easeInOut(duration: 0.15)) { viewModel.roll() }
            } label: {
                BTIconView(icon: .dice, size: 20)
                    .foregroundStyle(Color.btLime)
                    .frame(width: 44, height: 44)
                    .background(Color.btLime.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                    .overlay(
                        RoundedRectangle(cornerRadius: BTRadius.md)
                            .stroke(Color.btLime.opacity(0.45), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show another neighborhood")
        }
        .padding(BTSpacing.md)
        .background(Color.btSurface)
        .cornerRadius(BTRadius.md)
        .overlay(
            RoundedRectangle(cornerRadius: BTRadius.md)
                .stroke(Color.btLine, lineWidth: 1)
        )
    }

    /// "MANHATTAN · 3 TALKING", or just the borough while the count is unknown
    /// or zero (a "0 talking" label would undersell a place that has posts).
    private func cardEyebrow(_ n: ActiveNeighborhood) -> String {
        let borough = n.borough.uppercased()
        if let talking = viewModel.featuredTalking, talking > 0 {
            return "\(borough) · \(talking) TALKING"
        }
        return borough
    }

    /// Open this neighborhood's feed on the Feed tab.
    private func openNeighborhoodFeed(_ n: ActiveNeighborhood) {
        if let cached = neighborhoodCache.neighborhood(named: n.name) {
            appState.viewingNeighborhood = cached
        } else {
            // Use the REAL Supabase id carried on the card (this neighborhood was
            // chosen precisely because it has posts) — never fabricate an id, which
            // would query a non-existent neighborhood and show an empty feed.
            let entry = NeighborhoodDirectory.all.first { NeighborhoodService.sameNeighborhood($0.name, n.name) }
            let shortCode = entry?.shortCode ?? String(n.name.prefix(4)).uppercased()
            appState.viewingNeighborhood = Neighborhood(
                id: n.id, name: n.name, shortCode: shortCode,
                borough: entry?.borough ?? n.borough.capitalized
            )
        }
        appState.selectedTab = 0
    }
}

#Preview {
    DiscoverView()
        .environment(AppState())
        .environment(NeighborhoodCache())
        .environment(EnrollmentStore())
        .preferredColorScheme(.dark)
}
