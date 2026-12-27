import Combine
import SwiftUI

struct FeedView: View {
    @Environment(AppState.self) private var appState
    @Environment(LocationService.self) private var locationService
    @Environment(OfflineStore.self) private var offline
    @Environment(LocalContentStore.self) private var localContent
    @Environment(PinStore.self) private var pinStore
    @Environment(BlockStore.self) private var blockStore
    @Environment(NeighborhoodCache.self) private var neighborhoodCache
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = FeedViewModel()
    /// Set when the app opened on All NYC because this neighborhood had nothing
    /// recent; holds that neighborhood's name for the one-line explanation.
    @State private var quietNote: String?
    @State private var checkedQuiet = false
    @State private var showCompose = false
    @State private var showNeighborhoodPicker = false
    @State private var showPreFrame = false
    @State private var showSearch = false
    @State private var showSort = false
    /// The header in the list has scrolled off the top.
    @State private var inlineHeaderHidden = false
    /// The last scroll movement was upward (toward newer posts).
    @State private var scrollingUp = false
    /// Dismiss state for the "you can only post in X" browsing note. Once waved
    /// off it's gone for good (persisted) — the bottom "browsing only" bar still
    /// carries the state + the way back. Matches the one-time map tip.
    /// One-time nudge toward the map — the sexiest feature, otherwise buried in
    /// tab 2. Dismissible so it never becomes permanent chrome.
    @AppStorage("hasSeenMapTip") private var hasSeenMapTip = false

    /// What renders above the sample feed: your moderation warnings (removed /
    /// under review) always show — they're personal notices, not tied to a
    /// neighborhood — pinned above your live posts, which ARE filtered to the
    /// neighborhood you're viewing.
    private var myPosts: [Post] {
        let warnings = localContent.posts.filter { $0.status != .live }
        let live: [Post] = {
            if appState.feedScope == .city { return localContent.posts.filter { $0.status == .live } }
            guard let viewingId = appState.viewingNeighborhood?.id else { return [] }
            return localContent.posts(in: viewingId).filter { $0.status == .live }
        }()
        return warnings + live
    }

    private var isViewingHome: Bool {
        guard let homeId = appState.currentUser?.homeNeighborhoodId,
              let viewingId = appState.viewingNeighborhood?.id else { return false }
        return homeId == viewingId
    }

    /// DB posts minus any already shown from local session content — so a
    /// just-created post doesn't appear twice (once local, once from the reload).
    private var dbPosts: [Post] {
        // Flushed offline posts are rendered in their own section too, so they
        // must be excluded here or they show twice after the next reload.
        let localIds = Set(localContent.posts.map(\.id) + offline.flushed.map(\.id))
        return viewModel.posts.filter { !localIds.contains($0.id) && !blockStore.isBlocked($0.userId) }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(spacing: 0) {
                        // Location gate banner at top when location not granted
                        LocationGateBanner(showPreFrame: $showPreFrame)

                        // Offline banner
                        if offline.isOffline {
                            OfflineBanner(pendingPostCount: offline.pending.count)
                        }

                        // Daily prompt card — full-width strip
                        if let prompt = viewModel.dailyPrompt {
                            DailyPromptCard(prompt: prompt, answerCount: viewModel.promptAnswerCount)
                        }

                        // One row: neighborhood and All NYC as text tabs, sort
                        // and search as icons. The active tab's underline sits on
                        // the line that ends the header.
                        headerTabs
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.top, BTSpacing.xs)
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .scrollView).maxY < 0
                            } action: { hidden in
                                inlineHeaderHidden = hidden
                            }
                        Divider().background(Color.btLine)

                        // Opened on All NYC because the neighborhood had nothing recent.
                        if appState.feedScope == .city, let quiet = quietNote {
                            Text("\(quiet) is quiet right now. Here's the rest of the city.")
                                .font(BTFont.body(size: 12.5))
                                .foregroundStyle(Color.btText2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, BTSpacing.lg)
                                .padding(.top, BTSpacing.md)
                        }

                        // One-time map nudge
                        if !hasSeenMapTip {
                            mapTip
                                .padding(.horizontal, BTSpacing.lg)
                                .padding(.top, BTSpacing.md)
                        }

                        // Offline: discarded (top) → pending → flushed, above the feed
                        if !offline.discarded.isEmpty {
                            VStack(spacing: BTSpacing.md) {
                                ForEach(offline.discarded) { q in
                                    DiscardedPostRow(post: q.post) { offline.dismissDiscarded(q.id) }
                                }
                            }
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.top, BTSpacing.md)
                        }

                        if !offline.pending.isEmpty || !offline.flushed.isEmpty {
                            LazyVStack(spacing: 0) {
                                ForEach(offline.pending) { q in
                                    PostCard(post: q.post, pending: true,
                                             username: appState.currentUser?.username ?? "BlockTalker",
                                             userNumber: appState.currentUser?.userNumber ?? 0,
                                             homeShortCode: appState.viewingNeighborhood?.shortCode)
                                    Divider().background(Color.btLine)
                                }
                                ForEach(offline.flushed) { post in
                                    NavigationLink(value: post) {
                                        PostCard(post: post,
                                                 username: appState.currentUser?.username ?? "BlockTalker",
                                                 userNumber: appState.currentUser?.userNumber ?? 0,
                                                 homeShortCode: appState.viewingNeighborhood?.shortCode,
                                                 photoOpensPost: true)
                                    }
                                    .buttonStyle(.plain)
                                    Divider().background(Color.btLine)
                                }
                            }
                            .padding(.top, BTSpacing.sm)
                        }

                        // Posts you created this session (bundled-mock, no
                        // backend) — shown on top of the sample feed.
                        if !myPosts.isEmpty {
                            LazyVStack(spacing: 0) {
                                ForEach(myPosts) { post in
                                    // A moderated post (removed / under review) is a
                                    // notice, not a navigable post — render the
                                    // tombstone inline, no tap-through to a detail.
                                    if post.status == .live {
                                        NavigationLink(value: post) {
                                            PostCard(post: post, photoOpensPost: true)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        PostCard(post: post)
                                    }
                                    Divider().background(Color.btLine)
                                }
                            }
                            .padding(.top, BTSpacing.sm)
                        }

                        // Posts
                        if viewModel.isLoading {
                            ProgressView()
                                .tint(Color.btText3)
                                .padding(.top, BTSpacing.xxxl)
                        } else if viewModel.error != nil {
                            // A failed load must NOT read as an empty neighborhood.
                            LoadErrorView { Task { await viewModel.loadPosts() } }
                        } else if viewModel.posts.isEmpty && myPosts.isEmpty {
                            // Only truly empty when there are no DB posts AND no
                            // session posts — otherwise "No posts yet" contradicts the
                            // post the user just made, rendered right above.
                            VStack(spacing: BTSpacing.md) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 32))
                                    .foregroundStyle(Color.btText3)
                                Text("No posts yet")
                                    .font(BTFont.body(size: 15))
                                    .foregroundStyle(Color.btText3)
                                Text(appState.feedScope == .city
                                     ? "Be the first to post anywhere in the city."
                                     : "Be the first to post in this neighborhood.")
                                    .font(BTFont.body(size: 13))
                                    .foregroundStyle(Color.btText3)
                            }
                            .padding(.top, BTSpacing.xxxl)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(dbPosts) { post in
                                    // In All NYC every post says where it is from.
                                    // Tapping the name opens that neighborhood's feed.
                                    if appState.feedScope == .city, let place = placeNeighborhood(for: post) {
                                        placeLabel(place)
                                    }
                                    NavigationLink(value: post) {
                                        PostCard(post: post, photoOpensPost: true)
                                    }
                                    .buttonStyle(.plain)

                                    Divider()
                                        .background(Color.btLine)
                                }
                            }
                            .padding(.top, BTSpacing.sm)
                        }

                        // Bottom spacer for compose bar
                        Spacer(minLength: 80)
                    }
                }
                .refreshable {
                    await viewModel.refresh()
                }
                // Which way the list last moved, in 8pt steps so a resting
                // finger does not flicker the header.
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    (geo.contentOffset.y / 8).rounded()
                } action: { old, new in
                    if new < old { scrollingUp = true } else if new > old { scrollingUp = false }
                }
                // The header slides away as you read down and comes back as soon
                // as you scroll up, without going all the way to the top.
                .overlay(alignment: .top) {
                    if inlineHeaderHidden && scrollingUp {
                        VStack(spacing: 0) {
                            headerTabs
                                .padding(.horizontal, BTSpacing.lg)
                                .padding(.top, BTSpacing.xs)
                            Divider().background(Color.btLine)
                        }
                        .background(Color.btBg.ignoresSafeArea(edges: .top))
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: inlineHeaderHidden && scrollingUp)
                .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                    // Age pending posts past the grace window into discarded
                    offline.expireStale()
                }

                // Bottom bar: location gate if not granted; compose if you're
                // viewing the block you're physically in; otherwise a browse-only
                // notice (you can read here but only post where you actually are).
                if locationService.permissionState != .granted {
                    LocationGateBar(showPreFrame: $showPreFrame)
                } else if appState.physicalNeighborhood == nil {
                    // Granted but not resolved yet: a locating state, NOT the
                    // browse-only bar (whose button would be a dead click while
                    // physicalNeighborhood is nil). If the fix landed outside every
                    // covered neighborhood, say so instead of spinning forever.
                    if locationService.neighborhoodResolved && locationService.currentNeighborhood == nil {
                        outsideCoverageBar
                    } else {
                        locatingBar
                    }
                } else if appState.canPostInViewing || appState.feedScope == .city {
                    // All NYC: you still post to the neighborhood you're standing in.
                    ComposeBarView {
                        showCompose = true
                    }
                } else {
                    browseOnlyBar
                }
            }
            .background(Color.btBg)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Post.self) { post in
                PostDetailView(post: post)
            }
            .fullScreenCover(isPresented: $showCompose) {
                // Post to where you physically are, NOT the neighborhood you're browsing.
                ComposeView(postingNeighborhood: appState.physicalNeighborhood)
            }
            .task {
                if !appState.hasResolvedInitialNeighborhood {
                    await resolveInitialNeighborhood()
                }
                #if DEBUG
                // With -feedDemo, also pass -feedDemoPicker to open the list straight away.
                if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoPicker") {
                    showNeighborhoodPicker = true
                }
                // Likewise -feedDemoSort for the sort sheet and -feedDemoSearch for search.
                if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoSort") { showSort = true }
                if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoSearch") { showSearch = true }
                if FeedDemo.isOn, ProcessInfo.processInfo.arguments.contains("-feedDemoCompose") { showCompose = true }
                #endif
                // Sync viewModel with appState on appear
                viewModel.viewingNeighborhood = appState.viewingNeighborhood
                viewModel.scope = appState.feedScope
                await viewModel.loadDailyPrompt()
                if viewModel.posts.isEmpty {
                    await viewModel.loadPosts()
                    openOnCityIfQuiet()
                } else {
                    // Coming back (from a post, another tab): quietly catch up so
                    // reply counts and scores aren't frozen at the first load.
                    await viewModel.refresh()
                }
                await pinStore.ensureLoaded(for: viewModel.posts)
            }
            // Back from the background: same quiet catch-up.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !viewModel.posts.isEmpty {
                    Task { await viewModel.refresh() }
                }
            }
            // Posts you made this session render from a local copy; keep that
            // copy's counts in step with what the server just returned.
            .onChange(of: viewModel.posts) { _, fresh in
                localContent.sync(with: fresh)
            }
            .onChange(of: locationService.currentNeighborhood) { _, newNeighborhood in
                // GPS resolved — override home fallback if we haven't set by location yet
                if let neighborhood = newNeighborhood, !appState.hasResolvedInitialNeighborhood {
                    appState.viewingNeighborhood = neighborhood
                    appState.hasResolvedInitialNeighborhood = true
                    viewModel.viewingNeighborhood = neighborhood
                    Task { await viewModel.loadPosts() }
                }
            }
            .onChange(of: appState.viewingNeighborhood) { _, newNeighborhood in
                // Keep viewModel in sync when neighborhood changes (e.g. from picker or map)
                if viewModel.viewingNeighborhood?.id != newNeighborhood?.id {
                    viewModel.viewingNeighborhood = newNeighborhood
                    Task { await viewModel.loadPosts() }
                }
                if let name = newNeighborhood?.name, appState.hasResolvedInitialNeighborhood {
                    RecentNeighborhoods.record(name, home: homeHood?.name)
                }
            }
            // Home / All NYC switch (also set by Discover and Map when they open a
            // neighborhood's feed).
            .onChange(of: appState.feedScope) { _, scope in
                guard viewModel.scope != scope else { return }
                viewModel.scope = scope
                Task { await viewModel.loadPosts() }
            }
            // Sort change must re-query — the fetch reads the sort, but nothing
            // else triggers a reload when only the sort changes.
            .onChange(of: viewModel.sort) { _, _ in
                Task { await viewModel.loadPosts() }
            }
            // Whenever the loaded posts change, resolve the pins behind any
            // street comments so their corner + map snippet render (this catches
            // every reload path above in one place).
            .onChange(of: viewModel.posts.map(\.id)) { _, _ in
                Task { await pinStore.ensureLoaded(for: viewModel.posts) }
            }
            // Show a just-created post: reload the feed when Compose dismisses.
            .onChange(of: showCompose) { _, isShowing in
                if !isShowing { Task { await viewModel.loadPosts() } }
            }
            .sheet(isPresented: $showSort) { SortSheet(sort: $viewModel.sort) }
            .fullScreenCover(isPresented: $showNeighborhoodPicker) {
                NeighborhoodPickerView(
                    currentValue: appState.feedScope == .city ? nil : appState.viewingNeighborhood,
                    title: "Viewing Neighborhood",
                    confirmCta: { "View \($0)" },
                    shortcuts: .init(homeName: homeHood?.name, hereName: appState.physicalNeighborhood?.name, recentNames: RecentNeighborhoods.load(),
                                     onPickCity: { setScope(.city) })
                ) { neighborhood in
                    show(neighborhood)
                }
            }
            .sheet(isPresented: $showPreFrame) {
                LocationPreFrameSheet()
            }
            .fullScreenCover(isPresented: $showSearch) {
                if appState.feedScope == .city {
                    SearchView(scope: .global, neighborhood: appState.viewingNeighborhood ?? homeHood,
                               initialSort: viewModel.sort)
                } else {
                    SearchView(scope: .neighborhood, neighborhood: appState.viewingNeighborhood,
                               initialSort: viewModel.sort)
                }
            }
        }
    }

    // MARK: - Map nudge

    /// Slim, one-time teaser pointing at the map — where street comments live on
    /// the real corner. Tapping opens the Map tab; the × just dismisses it.
    private var mapTip: some View {
        Button {
            hasSeenMapTip = true
            appState.selectedTab = 1
        } label: {
            HStack(spacing: BTSpacing.sm) {
                Image(systemName: "map.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.btHouse)
                (Text("Some posts are pinned to the map. ")
                    .font(BTFont.bodySemibold(size: 12)).foregroundColor(.btText)
                 + Text("See them →")
                    .font(BTFont.body(size: 12)).foregroundColor(.btText2))
                    .lineLimit(2)
                Spacer(minLength: BTSpacing.sm)
                Button {
                    hasSeenMapTip = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.btText3)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BTSpacing.md)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.btHouse.opacity(0.08))
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btHouse.opacity(0.28), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Location locking

    /// Shown while location is granted but the neighborhood hasn't resolved yet —
    /// a passive indicator (no tappable action that could dead-click).
    private var outsideCoverageBar: some View {
        HStack(spacing: BTSpacing.sm) {
            Image(systemName: "location.slash")
                .font(.system(size: 12))
                .foregroundStyle(Color.btText3)
            Text("You're outside a BlockTalk neighborhood. Browse anywhere; post from inside one.")
                .font(BTFont.bodySemibold(size: 12))
                .foregroundStyle(Color.btText2)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 38)
        .padding(.horizontal, BTSpacing.md)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        .padding(.horizontal, BTSpacing.lg)
        .padding(.vertical, BTSpacing.sm)
    }

    private var locatingBar: some View {
        HStack(spacing: BTSpacing.sm) {
            ProgressView().tint(Color.btText2).scaleEffect(0.8)
            Text("Finding your neighborhood…")
                .font(BTFont.bodySemibold(size: 12))
                .foregroundStyle(Color.btText2)
            Spacer(minLength: 0)
        }
        .frame(height: 38)
        .padding(.horizontal, BTSpacing.md)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        .padding(.horizontal, BTSpacing.lg)
        .padding(.vertical, BTSpacing.sm)
    }

    /// Replaces the compose bar when you're viewing a block you're not in —
    /// you can read, but posting is locked to where you actually are.
    private var browseOnlyBar: some View {
        Button {
            if let home = appState.physicalNeighborhood { appState.viewingNeighborhood = home }
        } label: {
            HStack(spacing: BTSpacing.sm) {
                HStack(spacing: BTSpacing.sm) {
                    Image(systemName: "eye").font(.system(size: 14)).foregroundStyle(Color.btHouse)
                    Text("browsing only · post in \(appState.physicalNeighborhood?.name ?? "your block")")
                        .font(BTFont.bodySemibold(size: 12))
                        .foregroundStyle(Color.btText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 38)
                .padding(.horizontal, BTSpacing.md)
                .background(Color.btSurface)
                .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btHouse.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))

                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.btOnAccent)
                    .frame(width: 38, height: 38)
                    .background(Color.btHouse)
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
            }
            .padding(.horizontal, BTSpacing.md)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background {
                Color.btBg.overlay(Color.btHouse.opacity(0.06))
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .overlay(alignment: .top) {
                Rectangle().fill(Color.btHouse.opacity(0.35)).frame(height: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Header: text tabs, sort and search

    /// The user's home neighborhood, from app state or (if that hasn't been
    /// resolved yet) looked up from their profile.
    private var homeHood: Neighborhood? {
        if let home = appState.homeNeighborhood { return home }
        guard let id = appState.currentUser?.homeNeighborhoodId else { return nil }
        return neighborhoodCache.neighborhood(id: id)
    }

    private func same(_ a: Neighborhood?, _ b: Neighborhood?) -> Bool {
        guard let a, let b else { return false }
        return NeighborhoodService.sameNeighborhood(a.name, b.name)
    }

    /// The neighborhood the first tab stands for: the one being viewed, or home
    /// before anything has been chosen.
    private var tabNeighborhood: Neighborhood? { appState.viewingNeighborhood ?? homeHood }

    /// True when the first tab shows somewhere other than home, which is when
    /// the back arrow appears.
    private var tabIsAwayFromHome: Bool {
        guard let tab = tabNeighborhood, let home = homeHood else { return false }
        return !same(tab, home)
    }

    private var headerTabs: some View {
        let inHood = appState.feedScope == .neighborhood
        return HStack(spacing: 0) {
            // Back home, only while the first tab is another neighborhood.
            if tabIsAwayFromHome, let home = homeHood {
                Button {
                    show(home)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.btLime)
                        .frame(width: 26, height: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to \(home.name)")
            }

            // The neighborhood. Tapping it while it is showing opens the list;
            // tapping it from All NYC switches back to it.
            Button {
                if inHood { showNeighborhoodPicker = true } else { setScope(.neighborhood) }
            } label: {
                tabLabel(tabNeighborhood?.name ?? "Locating...", isOn: inHood)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(inHood ? .isSelected : [])

            // The list of every neighborhood, always one tap away.
            Button {
                showNeighborhoodPicker = true
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(inHood ? Color.btText2 : Color.btText3)
                    .frame(width: 26, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose another neighborhood")

            Button {
                setScope(.city)
            } label: {
                tabLabel("All NYC", isOn: !inHood)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .padding(.leading, BTSpacing.sm)
            .accessibilityAddTraits(inHood ? [] : .isSelected)

            Spacer(minLength: BTSpacing.md)

            // Sort: a short sheet with the four orders, one tap to change.
            Button {
                showSort = true
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 15, weight: .medium))
                    // Lime when the order is anything but the default.
                    .foregroundStyle(viewModel.sort == .newest ? Color.btText2 : Color.btLime)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(2)
            .accessibilityLabel("Sort posts. Now \(viewModel.sort.shortLabel)")

            Button {
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.btText2)
                    .frame(width: 36, height: 40, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(2)
            .accessibilityLabel("Search")
        }
    }

    /// One text tab: white with a lime underline when it is the one showing.
    private func tabLabel(_ title: String, isOn: Bool) -> some View {
        Text(title)
            .font(BTFont.bodySemibold(size: 16))
            .foregroundStyle(isOn ? Color.btText : Color.btText3)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: 40)
            .overlay(alignment: .bottom) {
                Rectangle().fill(isOn ? Color.btLime : Color.clear).frame(height: 2)
            }
            .contentShape(Rectangle())
    }

    /// Switch to one neighborhood's feed.
    private func show(_ neighborhood: Neighborhood) {
        appState.viewingNeighborhood = neighborhood
        setScope(.neighborhood)
    }

    /// A choice the user made: remember it for next launch.
    private func setScope(_ scope: FeedScope) {
        quietNote = nil
        UserDefaults.standard.set(scope.rawValue, forKey: FeedScope.defaultsKey)
        appState.feedScope = scope
    }

    /// First load only, and only for someone who has never picked a scope: if the
    /// neighborhood has nothing from the last week, open on All NYC and say why.
    private func openOnCityIfQuiet() {
        guard !checkedQuiet else { return }
        checkedQuiet = true
        guard FeedScope.remembered == nil, appState.feedScope == .neighborhood,
              viewModel.error == nil, let name = appState.viewingNeighborhood?.name,
              FeedViewModel.isQuiet(viewModel.posts) else { return }
        quietNote = name
        appState.feedScope = .city
    }

    private func placeNeighborhood(for post: Post) -> Neighborhood? {
        if let n = neighborhoodCache.neighborhood(id: post.neighborhoodId) { return n }
        #if DEBUG
        if FeedDemo.isOn { return FeedDemo.neighborhood(id: post.neighborhoodId) }
        #endif
        return nil
    }

    /// The neighborhood a post in All NYC is from. A button: it switches the
    /// feed to that neighborhood (the header switches back to All NYC).
    private func placeLabel(_ neighborhood: Neighborhood) -> some View {
        Button {
            show(neighborhood)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "mappin").font(.system(size: 9, weight: .semibold))
                Text(neighborhood.name.uppercased()).font(BTFont.monoBold(size: 10)).tracking(0.6)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(Color.btLime)
            // Taller than it looks, so it is easy to hit without moving the layout.
            .padding(.vertical, 10)
            .padding(.trailing, BTSpacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BTSpacing.lg)
        .padding(.top, BTSpacing.md)
        .accessibilityLabel("\(neighborhood.name). Open this neighborhood's feed")
    }

    // MARK: - Helpers

    private func resolveInitialNeighborhood() async {
        // GPS-resolved neighborhood first
        if let locationNeighborhood = locationService.currentNeighborhood {
            appState.viewingNeighborhood = locationNeighborhood
            appState.physicalNeighborhood = locationNeighborhood
            appState.hasResolvedInitialNeighborhood = true
            return
        }

        // Fall back to user's home neighborhood
        if let homeId = appState.currentUser?.homeNeighborhoodId {
            do {
                let neighborhoods: [Neighborhood] = try await supabase.from("neighborhoods")
                    .select("id, name, short_code, borough")
                    .eq("id", value: homeId.uuidString)
                    .execute()
                    .value

                if let home = neighborhoods.first {
                    appState.viewingNeighborhood = home
                    // Home drives what you BROWSE, not where you can post. physicalNeighborhood
                    // is GPS-only so posting stays tied to real-time physical location.
                }
            } catch {
                print("Failed to fetch home neighborhood: \(error)")
            }
        }

        // If still nil (stale ID in DB), wait briefly for GPS to resolve
        if appState.viewingNeighborhood == nil {
            for _ in 1...10 {
                try? await Task.sleep(for: .milliseconds(300))
                if let gps = locationService.currentNeighborhood {
                    appState.viewingNeighborhood = gps
                    appState.physicalNeighborhood = gps
                    break
                }
            }
        }

        appState.hasResolvedInitialNeighborhood = true
    }
}

#Preview {
    FeedView()
        .environment(AppState())
        .environment(LocationService())
        .environment(EnrollmentStore())
        .environment(NeighborhoodCache())
        .preferredColorScheme(.dark)
}
