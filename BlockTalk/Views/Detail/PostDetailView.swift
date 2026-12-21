import SwiftUI

struct PostDetailView: View {
    let post: Post
    @Environment(AppState.self) private var appState
    @Environment(LocalContentStore.self) private var localContent
    @Environment(PinStore.self) private var pinStore
    @Environment(EnrollmentStore.self) private var enrollments
    @Environment(ContentEditStore.self) private var edits
    @Environment(BlockStore.self) private var blockStore
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = PostDetailViewModel()
    @State private var showPushAsk = false
    /// The post refetched on open, so its author badge is from the same moment as
    /// the replies below it. The list's copy can carry a stale aura for the author.
    @State private var freshPost: Post?
    /// The comment a notification pointed at: scrolled to and tinted for a moment.
    @State private var focusReplyId: UUID?

    /// The post's status as it stands now: refetched row plus this session's edits.
    private var currentStatus: PostStatus { edits.apply(freshPost ?? post).status }
    /// Live, or deleted-with-replies (a tombstone still anchors its thread).
    private var showsThread: Bool {
        currentStatus == .live || currentStatus == .deleted
    }

    /// The current user's identity, embedded on replies they send.
    private var replyAuthor: ReplyAuthor {
        ReplyAuthor(
            username: appState.currentUser?.username ?? "BlockTalker",
            userNumber: appState.currentUser?.userNumber ?? 0,
            // Your identity badge = the neighborhood you're FROM (home), matching how
            // post author badges render — not where you happen to be standing right now.
            homeShortCode: appState.homeNeighborhood?.shortCode
                ?? appState.physicalNeighborhood?.shortCode ?? "NYC",
            aura: appState.currentUser?.aura,
            earlyMember: appState.currentUser?.earlyMember
        )
    }
    @FocusState private var replyFocused: Bool

    private let replyLimit = 500
    private let replyWarnAt = 350


    /// The pin this post is attached to (street comment), if any — session pin
    /// first, then the fetched cache. Drives the "View on map" button.
    private var detailPin: Pin? {
        guard let id = post.pinId else { return nil }
        return localContent.pin(id: id) ?? pinStore.pin(id: id)
    }

    /// Jump to the Map tab centered on this pin (extracted so the main body stays
    /// simple enough for the SwiftUI type-checker).
    private func viewOnMapButton(_ pin: Pin) -> some View {
        let accent = pin.placeName != nil ? Color.btHouse : Color.btLime
        return Button {
            appState.focusPin = pin
            appState.selectedTab = 1
        } label: {
            HStack(spacing: BTSpacing.sm) {
                Image(systemName: "map.fill").font(.system(size: 13))
                Text("View on map").font(BTFont.bodySemibold(size: 14))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(accent)
            .padding(.horizontal, BTSpacing.md)
            .padding(.vertical, BTSpacing.md)
            .frame(maxWidth: .infinity)
            .background(Color.btSurface)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.md).stroke(Color.btLine, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BTRadius.md))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, BTSpacing.lg)
        .padding(.bottom, BTSpacing.md)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Full post display at top — expanded (full text, standard
                    // layout, not the feed's clamped place-split).
                    PostCard(post: freshPost ?? post, expandedText: true)
                        .padding(.bottom, BTSpacing.md)

                    // Street comment → jump to the Map tab, centered on this pin,
                    // for the full interactive map (read cross-streets, pan/zoom).
                    if let pin = detailPin {
                        viewOnMapButton(pin)
                    }

                    // A removed / under-review post is a notice, not a post: the
                    // tombstone (shown by PostCard above) is the whole screen —
                    // no reply count, no thread, no reply box. A post deleted by
                    // its author keeps its thread (other people wrote those).
                    if showsThread {
                        Divider().background(Color.btLine)

                        // Threaded replies
                        LazyVStack(spacing: 0) {
                            ForEach(viewModel.replies.filter { !blockStore.isBlocked($0.userId) }) { reply in
                                ReplyNode(
                                    reply: reply,
                                    onReplyTap: { replyId, username in
                                        // Replies are NOT presence-gated: you can join any
                                        // conversation you can read (e.g. from Discover, in a
                                        // neighborhood you're not in). Only posts + pins require
                                        // presence — that's what guarantees they're authentic.
                                        viewModel.replyingTo = (id: replyId, username: username)
                                        replyFocused = true
                                    },
                                    onVote: { replyId, direction in
                                        guard let userId = appState.currentUser?.id else { return }
                                        viewModel.voteOnReply(replyId: replyId, userId: userId, direction: direction)
                                    },
                                    highlightedReplyId: viewModel.replyingTo?.id ?? focusReplyId
                                )
                            }
                        }

                        // Loading, failed and empty: never a blank area under a
                        // post that says it has replies.
                        if viewModel.replies.isEmpty {
                            if viewModel.isLoading {
                                ProgressView().tint(Color.btText3)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, BTSpacing.xxl)
                            } else if viewModel.error != nil {
                                LoadErrorView(message: "Couldn't load replies. Check your connection and try again.") {
                                    Task { await viewModel.loadReplies(for: post) }
                                }
                                .padding(.top, BTSpacing.xl)
                            } else if viewModel.hasLoadedReplies {
                                Text("No replies yet. Be the first.")
                                    .font(BTFont.body(size: 14))
                                    .foregroundStyle(Color.btText3)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, BTSpacing.xxl)
                            }
                        }

                        // Bottom spacer for reply bar
                        Spacer(minLength: 100)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await viewModel.loadReplies(for: post)
            }
            .onChange(of: focusReplyId) { _, id in scrollToFocus(id, proxy) }
            // A reply you just sent can land far down a long thread: go to it.
            .onChange(of: viewModel.justPostedId) { _, id in scrollToFocus(id, proxy) }
            }

            // Reply compose bar — only for a live post; a moderated post has
            // nothing to reply to.
            if currentStatus == .live {
                // Replies aren't presence-gated — reading is global, so replying is
                // too. (Posts + pins still require you to be physically present.)
                replyBar
            }
        }
        .background(Color.btBg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ShareHelper.sharePost(post)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .accessibilityLabel("Share")
                        .foregroundStyle(Color.btText2)
                }
            }
        }
        .task {
            viewModel.post = post
            viewModel.onReplyCreated = { userId, postId in
                enrollments.enroll(userId: userId, postId: postId)
                // The reply is saved: re-read the post so the count on this
                // screen (and on your own post in the feed) moves right away.
                Task {
                    if let latest = try? await PostService().fetchPost(id: postId) {
                        freshPost = latest
                        localContent.sync(with: [latest])
                    }
                }
            }
            // Resolve this post's pin (corner + map) in case we arrived here
            // directly (deep link / share) without a list preloading it.
            await pinStore.ensureLoaded(for: [post])
            // Refresh the post row so its author data (aura, username) is as current
            // as the replies fetched below. Keep the list's copy if this fails.
            if let latest = try? await PostService().fetchPost(id: post.id) {
                freshPost = latest
            }
            // Moderated posts are notices, not posts — no replies to load.
            if showsThread {
                await viewModel.loadReplies(for: post)
            }
            // Opened from a notification about one comment: go to it.
            if appState.openedPost?.id == post.id, let target = appState.openedPostFocusReplyId {
                appState.openedPostFocusReplyId = nil
                if PostDetailViewModel.findReply(id: target, in: viewModel.replies) != nil {
                    focusReplyId = target
                }
            }
        }
        // While this thread is on screen, a notification about it reloads the
        // comments instead of dropping a banner over them.
        .onAppear { bannerCenter.visiblePostId = post.id }
        .onDisappear {
            if bannerCenter.visiblePostId == post.id { bannerCenter.visiblePostId = nil }
        }
        .onChange(of: bannerCenter.threadRefreshTick) { _, _ in
            guard bannerCenter.visiblePostId == post.id, showsThread else { return }
            Task { await viewModel.loadReplies(for: post) }
        }
        // You deleted this post outright from its own screen: nothing left to show.
        .onChange(of: edits.isHardDeleted(postId: post.id)) { _, gone in
            if gone { dismiss() }
        }
        .sheet(isPresented: $showPushAsk) { PushPermissionSheet() }
        .alert("Couldn't post reply", isPresented: Binding(
            get: { viewModel.replyError != nil },
            set: { if !$0 { viewModel.replyError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.replyError ?? "")
        }
    }

    /// Scroll to the comment a notification was about. Nested comments sit inside
    /// their top-level comment's row, which may not be built yet, so bring that
    /// row in first and then settle on the comment itself.
    private func scrollToFocus(_ id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        let rootId = PostDetailViewModel.rootAncestor(of: id, in: viewModel.replies) ?? id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation { proxy.scrollTo(rootId, anchor: rootId == id ? .center : .top) }
            if rootId != id {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            try? await Task.sleep(for: .seconds(3))
            if focusReplyId == id { focusReplyId = nil }
        }
    }

    // MARK: - Reply Bar

    private var replyBar: some View {
        VStack(spacing: BTSpacing.xs) {
            Divider().background(Color.btLine)

            // The comment being answered, quoted, so a wrong target is obvious
            // before sending. The X drops back to replying to the post.
            if let replyingTo = viewModel.replyingTo {
                ReplyTargetQuote(username: replyingTo.username, text: viewModel.replyingToText) {
                    viewModel.replyingTo = nil
                }
            }

            // Hate-speech warning
            if viewModel.replyHasHate {
                HStack(spacing: BTSpacing.xs) {
                    Image(systemName: "exclamationmark.octagon")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.btPink)
                    Text("Watch your language. BlockTalk doesn't allow hate speech.")
                        .font(BTFont.bodySemibold(size: 12))
                        .foregroundStyle(Color.btPink)
                    Spacer()
                }
                .padding(.horizontal, BTSpacing.lg)
                .padding(.top, BTSpacing.sm)
            }

            // Char counter — above the pill, only near the limit
            if viewModel.replyText.count >= replyWarnAt {
                HStack {
                    Spacer()
                    Text("\(viewModel.replyText.count)/\(replyLimit)")
                        .font(BTFont.mono(size: 10))
                        .foregroundStyle(replyCounterColor)
                }
                .padding(.horizontal, BTSpacing.lg)
            }

            // Input pill — mirrors the feed compose bar (surface + border + lime
            // send arrow), but stays inline-editable (a reply is quick, not a post).
            HStack(spacing: BTSpacing.md) {
                TextField(replyPlaceholder, text: $viewModel.replyText, axis: .vertical)
                    .font(BTFont.body(size: 15))
                    .foregroundStyle(viewModel.replyHasHate ? Color.btPink : Color.btText)
                    .lineLimit(1...5)
                    .focused($replyFocused)
                    .onChange(of: viewModel.replyText) { _, v in
                        if v.count > replyLimit { viewModel.replyText = String(v.prefix(replyLimit)) }
                    }

                Button {
                    guard let userId = appState.currentUser?.id else { return }
                    replyFocused = false
                    viewModel.sendReply(post: post, userId: userId, author: replyAuthor)
                    // Replying is the other moment people want to hear back.
                    if PushAskThrottle.shouldAskAfterReply(state: pushManager.permissionState) {
                        PushAskThrottle.markAsked()
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            showPushAsk = true
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .accessibilityLabel("Send reply")
                        .font(.system(size: 28))
                        .foregroundStyle(canSendReply ? Color.btLime : Color.btMuted)
                }
                .disabled(!canSendReply)
            }
            .padding(.horizontal, BTSpacing.lg)
            .padding(.vertical, BTSpacing.sm)
            .background(Color.btSurface)
            .cornerRadius(BTRadius.full)
            .overlay(RoundedRectangle(cornerRadius: BTRadius.full).stroke(Color.btLine, lineWidth: 1))
            .padding(.horizontal, BTSpacing.lg)
            .padding(.bottom, BTSpacing.sm)
        }
        .background {
            Color.btBg.ignoresSafeArea(.container, edges: .bottom)
        }
    }

    /// Says who the reply goes to: the comment picked with Reply, otherwise the
    /// post itself (not the last comment in the thread).
    private var replyPlaceholder: String {
        if let target = viewModel.replyingTo { return "Reply to @\(target.username)…" }
        if let author = (freshPost ?? post).author?.username { return "Reply to @\(author)'s post…" }
        return "Reply…"
    }

    private var canSendReply: Bool {
        let trimmed = viewModel.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && viewModel.replyText.count <= replyLimit && !viewModel.replyHasHate
    }

    private var replyCounterColor: Color {
        let n = viewModel.replyText.count
        if n >= replyLimit { return .btPink }
        if n >= 450 { return .btWarn }
        return .btText3
    }
}

#Preview {
    NavigationStack {
        PostDetailView(
            post: Post(
                id: UUID(),
                userId: UUID(),
                neighborhoodId: UUID(),
                text: "the bodega cat on 7th just stole someone's breakfast sandwich right off the counter.",
                isDailyPrompt: false,
                score: 42,
                upvoteCount: 45,
                downvoteCount: 3,
                replyCount: 7,
                reportCount: 0,
                status: .live
            )
        )
        .environment(AppState())
        .environment(EnrollmentStore())
        .environment(ContentEditStore())
    }
    .preferredColorScheme(.dark)
}

// MARK: - Shared post (deep-link landing)

/// The read-first screen a recipient sees when they open a shared blocktalk
/// link. The post leads — the pitch and the join come after they've read it.
struct SharedPostView: View {
    let post: Post
    @Environment(AppState.self) private var appState
    @Environment(PinStore.self) private var pinStore

    private var isOnboarded: Bool { appState.stage == .app }

    var body: some View {
        VStack(spacing: 0) {
            // Wordmark + close
            HStack {
                HStack(spacing: 0) {
                    Text("block").foregroundStyle(Color.btText)
                    Text(".").foregroundStyle(Color.btLime)
                    Text("talk").foregroundStyle(Color.btText)
                }
                .font(BTFont.display(size: 22))
                .tracking(-1)

                Spacer()

                Button { appState.deepLinkedPost = nil } label: {
                    Image(systemName: "xmark")
                        .accessibilityLabel("Close")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.btText2)
                        .frame(width: 34, height: 34)
                        .background(Color.btSurface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, BTSpacing.lg)
            .padding(.vertical, BTSpacing.md)

            ScrollView {
                VStack(alignment: .leading, spacing: BTSpacing.md) {
                    Text("SHARED WITH YOU")
                        .font(BTFont.monoBold(size: 10)).tracking(2)
                        .foregroundStyle(Color.btText3)
                        .padding(.horizontal, BTSpacing.lg)
                        .padding(.top, BTSpacing.xs)

                    PostCard(post: post)

                    if post.replyCount > 0 {
                        (Text("\(post.replyCount) ").font(BTFont.monoBold(size: 13)).foregroundColor(.btText)
                         + Text(post.replyCount == 1 ? "person replied on this block." : "people replied on this block.").font(BTFont.body(size: 13)).foregroundColor(.btText2))
                            .padding(.horizontal, BTSpacing.lg)
                    }
                }
                .padding(.bottom, BTSpacing.xl)
            }

            // Join / open
            VStack(spacing: BTSpacing.sm) {
                Button {
                    appState.deepLinkedPost = nil
                    // An onboarded recipient goes straight into the thread; a new one
                    // goes to onboarding, which is where the splash already leads.
                    if isOnboarded { appState.openedPost = post }
                } label: {
                    Text(isOnboarded ? "Open in BlockTalk" : "Join BlockTalk to reply")
                        .font(BTFont.bodyBold(size: 14)).tracking(0.4)
                        .foregroundStyle(Color.btOnAccent)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(Color.btLime)
                        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
                }
                .buttonStyle(.plain)

                Text("post where you stand · read anywhere · anonymous")
                    .font(BTFont.body(size: 11))
                    .foregroundStyle(Color.btText3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, BTSpacing.lg)
            .padding(.top, BTSpacing.md)
            .padding(.bottom, BTSpacing.lg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.btBg.ignoresSafeArea())
        .task { await pinStore.ensureLoaded(for: [post]) }
    }
}
