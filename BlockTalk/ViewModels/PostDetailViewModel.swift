import Foundation

@Observable
final class PostDetailViewModel {
    var post: Post?
    var replies: [Reply] = []
    var isLoading = false
    var error: String?
    /// Surfaced when a reply fails to persist (the optimistic node is rolled back).
    var replyError: String?
    /// True once a load of the replies has finished, so the screen can tell
    /// "still loading" from "there are none".
    var hasLoadedReplies = false
    /// The reply just sent from this phone, so the screen can scroll to it.
    var justPostedId: UUID?
    var replyText = ""
    var replyingTo: (id: UUID, username: String)?

    /// The wording of the comment being answered, quoted above the reply box so
    /// a wrong target is obvious before sending. Nil when replying to the post.
    var replyingToText: String? {
        guard let id = replyingTo?.id else { return nil }
        return Self.findReply(id: id, in: replies)?.text
    }

    static func findReply(id: UUID, in nodes: [Reply]) -> Reply? {
        for node in nodes {
            if node.id == id { return node }
            if let kids = node.children, let hit = findReply(id: id, in: kids) { return hit }
        }
        return nil
    }

    /// The top-level comment that `id` sits under (itself, if it is top-level).
    static func rootAncestor(of id: UUID, in nodes: [Reply]) -> UUID? {
        nodes.first { $0.id == id || findReply(id: id, in: $0.children ?? []) != nil }?.id
    }
    var onReplyCreated: ((UUID, UUID) -> Void)?

    var replyHasHate: Bool {
        !replyText.isEmpty && LanguageCheck.containsHateSpeech(replyText)
    }

    func loadPost(id: UUID) async {
        isLoading = true
        // Post is typically passed in from the feed
        isLoading = false
    }

    private let replyService = ReplyService()

    func loadReplies(for post: Post) async {
        isLoading = true
        do {
            replies = try await replyService.fetchReplies(postId: post.id)
            self.error = nil
            hasLoadedReplies = true
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    /// Create a reply via Supabase, then optimistically insert it into the
    /// local reply tree so it appears immediately.
    func sendReply(post: Post, userId: UUID, author: ReplyAuthor) {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !LanguageCheck.containsHateSpeech(trimmed) else { return }

        let parentId = replyingTo?.id
        let depth: Int = {
            guard let parentId else { return 0 }
            func findDepth(in nodes: [Reply]) -> Int? {
                for node in nodes {
                    if node.id == parentId { return min(node.depth + 1, Reply.maxDepth) }
                    if let kids = node.children, let d = findDepth(in: kids) { return d }
                }
                return nil
            }
            return findDepth(in: replies) ?? 0
        }()

        // Optimistic UI: insert immediately
        let optimistic = Reply(
            id: UUID(), postId: post.id, parentReplyId: parentId, userId: userId,
            text: trimmed, score: 0, upvoteCount: 0, downvoteCount: 0, depth: depth, createdAt: Date(),
            children: nil, author: author
        )
        insert(optimistic, under: parentId, into: &replies)
        let target = replyingTo
        replyText = ""
        replyingTo = nil
        justPostedId = optimistic.id

        // Persist to Supabase
        let tempId = optimistic.id
        Task {
            do {
                let saved = try await replyService.createReply(
                    postId: post.id,
                    userId: userId,
                    text: trimmed,
                    parentReplyId: parentId,
                    depth: depth
                )
                // Swap the optimistic node's client-generated id for the real DB id, so
                // voting on / replying to this reply before the next reload targets a row
                // that actually exists (otherwise it hits an FK violation that gets
                // silently swallowed and the action is lost).
                reconcileId(from: tempId, to: saved.id, in: &replies)
                Analytics.replyCreated()
                self.onReplyCreated?(userId, post.id)
            } catch {
                // Persist failed — remove the optimistic node so the UI doesn't show a
                // reply that isn't really there (and can't be interacted with).
                removeReply(id: tempId, from: &replies)
                // Give the words back: nothing typed should be lost to a dead
                // spot. Left alone if the person has already started a new reply.
                let restored = replyText.isEmpty
                if restored {
                    replyText = trimmed
                    replyingTo = target
                }
                replyError = RateLimit.message(for: error)
                    ?? (restored ? "Your reply didn't send. It's back in the box, so you can try again."
                                 : "Your reply didn't send. Check your connection and try again.")
                print("Failed to persist reply: \(error)")
            }
        }
    }

    /// Walk the tree and replace a node's id (used to reconcile an optimistic reply
    /// with its real DB id after the insert succeeds).
    private func reconcileId(from oldId: UUID, to newId: UUID, in nodes: inout [Reply]) {
        for i in nodes.indices {
            if nodes[i].id == oldId {
                nodes[i].id = newId
                return
            }
            if var kids = nodes[i].children {
                reconcileId(from: oldId, to: newId, in: &kids)
                nodes[i].children = kids
            }
        }
    }

    /// Remove a node by id anywhere in the tree (used to roll back a failed reply).
    private func removeReply(id: UUID, from nodes: inout [Reply]) {
        nodes.removeAll { $0.id == id }
        for i in nodes.indices {
            if var kids = nodes[i].children {
                removeReply(id: id, from: &kids)
                nodes[i].children = kids
            }
        }
    }

    /// Insert a reply into the tree: appended at the root when `parentId` is nil,
    /// otherwise nested in the matching parent's children with depth one deeper
    /// (capped). Depth is recomputed here so it always matches nesting. Falls
    /// back to the root if the parent can't be found.
    func insert(_ reply: Reply, under parentId: UUID?, into nodes: inout [Reply]) {
        guard let parentId else {
            var r = reply
            r.depth = 0
            r.parentReplyId = nil
            nodes.append(r)
            return
        }
        if graft(reply, under: parentId, into: &nodes) { return }
        // Parent not found — don't silently drop it; show it at the root.
        var r = reply
        r.depth = 0
        r.parentReplyId = nil
        nodes.append(r)
    }

    @discardableResult
    func graft(_ reply: Reply, under parentId: UUID, into nodes: inout [Reply]) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == parentId {
                var r = reply
                r.parentReplyId = parentId
                r.depth = min(nodes[i].depth + 1, Reply.maxDepth)
                nodes[i].children = (nodes[i].children ?? []) + [r]
                return true
            }
            if var kids = nodes[i].children {
                if graft(reply, under: parentId, into: &kids) {
                    nodes[i].children = kids
                    return true
                }
            }
        }
        return false
    }

    /// direction 1 / -1 casts or switches; 0 clears the vote.
    func voteOnReply(replyId: UUID, userId: UUID, direction: Int) {
        Task {
            do {
                if direction == 0 {
                    try await replyService.removeVote(replyId: replyId, userId: userId)
                } else {
                    try await replyService.vote(replyId: replyId, userId: userId, direction: direction)
                }
            } catch {
                // Only a rate limit is worth interrupting for; other failures stay quiet.
                if let message = RateLimit.message(for: error) { replyError = message }
            }
        }
    }
}
