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
    /// Dismiss state for the "you can only post in X" browsing note. Once waved
    /// off it's gone for good (persisted) — the bottom "browsing only" bar still
    /// carries the state + the way back. Matches the one-time map tip.
    @AppStorage("hasDismissedBrowseNote") private var browsingNoteDismissed = false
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

                        // Home / All NYC switch, picker and search
                        locationRow
                            .padding(.horizontal, BTSpacing.lg)
                            // Symmetric top/bottom so the header band sits evenly
                            // under the notch (was 12/8, which read lopsided).
                            .padding(.vertical, BTSpacing.md)

                        // Separator under the neighborhood/search header row
                        // (matches the Expo mock's locRow bottom border).
                        Divider().background(Color.btLine)

                        // Sort filter (single control)
                        SortFilter(sort: $viewModel.sort)
                            // Search sits at the right end of the sort row.
                            .overlay(alignment: .topTrailing) { searchButton }
                            .padding(.horizontal, BTSpacing.lg)
                            .padding(.top, BTSpacing.sm)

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
                                                 homeShortCode: appState.viewingNeighborhood?.shortCode)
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
                                            PostCard(post: post)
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
                                    if appState.feedScope == .city, let place = placeName(for: post) {
                                        placeLabel(place)
                                    }
                                    NavigationLink(value: post) {
                                        PostCard(post: post)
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
                    SearchView(scope: .global)
                } else {
                    SearchView(scope: .neighborhood, neighborhood: appState.viewingNeighborhood)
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
                (Text("Street comments live on the map. ")
                    .font(BTFont.bodySemibold(size: 12)).foregroundColor(.btText)
                 + Text("See the actual corners →")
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

    /// True when you're reading a neighborhood you're not physically in — the
    /// note lives under the VIEWING dropdown (see locationRow).
    private var isBrowsingElsewhere: Bool {
        locationService.permissionState == .granted
            && appState.feedScope == .neighborhood
            && appState.physicalNeighborhood != nil
            && appState.viewingNeighborhood != nil
            && !appState.canPostInViewing
    }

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

    // MARK: - Location Row

    private var locationRow: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            scopeSwitch

            // Viewing a neighborhood that is not home: say where. Tapping the
            // line opens the list; the home button above is the way back.
            if let other = browsedNeighborhood {
                Button {
                    showNeighborhoodPicker = true
                } label: {
                    HStack(spacing: 5) {
                        (Text("Viewing ").foregroundStyle(Color.btText2)
                         + Text(other.name).font(BTFont.bodySemibold(size: 13)))
                            .font(BTFont.body(size: 13))
                            .foregroundStyle(Color.btText)
                            .lineLimit(1)
                        Spacer(minLength: BTSpacing.sm)
                    }
                    .padding(.leading, BTSpacing.md + 3)
                    .padding(.trailing, BTSpacing.md)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(Color.btSurface)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.btLime).frame(width: 3) }
                    .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Viewing \(other.name). Choose another neighborhood")
            }

            // Opened on All NYC because the neighborhood had nothing recent.
            if appState.feedScope == .city, let quiet = quietNote {
                Text("\(quiet) is quiet right now. Here's the rest of the city.")
                    .font(BTFont.body(size: 12.5))
                    .foregroundStyle(Color.btText2)
                    .padding(.horizontal, BTSpacing.md)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.btSurface)
                    .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
            }

            // Browsing a block you're not in — a distinct, tappable control that
            // sends you back to where you can actually post.
            if isBrowsingElsewhere, !browsingNoteDismissed, let here = appState.physicalNeighborhood {
                Button {
                    withAnimation { appState.viewingNeighborhood = here }
                } label: {
                    HStack(spacing: BTSpacing.sm) {
                        (Text("You can only post in ")
                         + Text(here.name).font(BTFont.bodyBold(size: 12.5))
                         + Text(", where you actually are"))
                            .font(BTFont.body(size: 12.5))
                            .foregroundStyle(Color.btHouse)
                        Spacer(minLength: BTSpacing.sm)
                        // Open-arrow affordance, tinted to match the rest of the bar
                        Text("Go there →")
                            .font(BTFont.bodySemibold(size: 12))
                            .foregroundStyle(Color.btHouse)
                        // Dismiss — the bottom "browsing only" bar still carries the
                        // state + the way back, so this nudge can be waved off.
                        Button {
                            withAnimation { browsingNoteDismissed = true }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.btHouse.opacity(0.7))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, BTSpacing.md)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(Color.btHouse.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btHouse.opacity(0.4), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Home / All NYC switch

    private struct ScopeSegment: Identifiable {
        let id: String
        let title: String
        var icon: String?
        let isOn: Bool
        let action: () -> Void
    }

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

    /// Home and All NYC only. Any other neighborhood being viewed shows on the
    /// "Viewing" line under the bar, so the bar never changes shape.
    private var scopeSegments: [ScopeSegment] {
        let inHood = appState.feedScope == .neighborhood
        let viewing = appState.viewingNeighborhood
        var out: [ScopeSegment] = []
        if let home = homeHood {
            out.append(.init(id: "home", title: home.name, icon: nil,
                             isOn: inHood && same(viewing, home)) { show(home) })
        }
        if homeHood == nil, viewing == nil {
            out.append(.init(id: "locating", title: "Locating...", icon: nil, isOn: false) {})
        }
        out.append(.init(id: "city", title: "All NYC", icon: nil,
                         isOn: appState.feedScope == .city) { setScope(.city) })
        return out
    }

    /// The neighborhood on screen when it is neither home nor All NYC.
    private var browsedNeighborhood: Neighborhood? {
        guard appState.feedScope == .neighborhood, homeHood != nil,
              let viewing = appState.viewingNeighborhood, !same(viewing, homeHood) else { return nil }
        return viewing
    }

    /// Search for whatever is on screen, on the sort row.
    private var searchButton: some View {
        Button {
            showSearch = true
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.btText2)
                .frame(width: 40, height: 32)
                .background(Color.btSurface)
                .overlay(Capsule().stroke(Color.btLine, lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search")
    }

    private var scopeSwitch: some View {
        HStack(spacing: 3) {
            ForEach(scopeSegments) { seg in
                Button(action: seg.action) {
                    HStack(spacing: 4) {
                        if let icon = seg.icon {
                            Image(systemName: icon).font(.system(size: 10))
                        }
                        Text(seg.title)
                            .font(BTFont.bodySemibold(size: 13))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(seg.isOn ? Color.btOnAccent : Color.btText2)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(seg.isOn ? Color.btLime : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(seg.isOn ? .isSelected : [])
            }
            // Everywhere else: the full list.
            Button {
                showNeighborhoodPicker = true
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.btText2)
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose another neighborhood")
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.md + 2).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.md + 2))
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

    private func placeName(for post: Post) -> String? {
        if let n = neighborhoodCache.neighborhood(id: post.neighborhoodId) { return n.name }
        #if DEBUG
        if FeedDemo.isOn { return FeedDemo.neighborhood(id: post.neighborhoodId)?.name }
        #endif
        return nil
    }

    private func placeLabel(_ name: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "mappin").font(.system(size: 9, weight: .semibold))
            Text(name.uppercased()).font(BTFont.monoBold(size: 10)).tracking(0.6)
        }
        .foregroundStyle(Color.btLime)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BTSpacing.lg)
        .padding(.top, BTSpacing.md)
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
