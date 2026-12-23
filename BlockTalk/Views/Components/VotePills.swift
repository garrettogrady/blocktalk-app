import SwiftUI

// Vote logic identical on every vote surface (§8): score hidden until you vote;
// after the first tap on either arrow BOTH counts appear and stay visible even
// if you un-vote; counts are independent, never netted. Down-count derivation:
// max(0, round(score × 0.06)). Users can vote on their own posts.
struct VotePills: View {
    var score: Int
    var upvoteCount: Int
    var downvoteCount: Int
    /// The post or reply these arrows belong to. With it, the pills remember
    /// how you voted (see VoteMemory); without it (previews, the sign-up
    /// sample card) they only keep the vote while the view is alive.
    var targetId: UUID? = nil
    var onUpvote: () -> Void
    var onDownvote: () -> Void
    /// Tapping your active arrow again clears the vote — delete the row.
    var onClear: () -> Void = {}

    /// Used only when there is no targetId.
    @State private var localVote: Int = 0
    /// Changes made here that the counts handed in do not include yet. Reset
    /// when fresh counts arrive, since those already contain your vote.
    @State private var upDelta = 0
    @State private var downDelta = 0
    @State private var hasEverVoted = false
    @State private var showPushAsk = false

    /// How you voted: -1, 0 or 1.
    private var vote: Int {
        if let targetId { return voteMemory.votes[targetId] ?? 0 }
        return localVote
    }

    private func setVote(_ direction: Int) {
        if let targetId { voteMemory.set(targetId, direction) } else { localVote = direction }
    }

    private var upCount: Int { max(0, upvoteCount + upDelta) }
    private var downCount: Int { max(0, downvoteCount + downDelta) }
    /// Counts stay hidden until you have voted, now or on an earlier visit.
    private var showCounts: Bool { hasEverVoted || vote != 0 }

    var body: some View {
        HStack(spacing: BTSpacing.xs) {
            pill(glyph: "▲", color: .btLime, active: vote == 1,
                 count: showCounts ? upCount : nil, action: tapUp)
            pill(glyph: "▽", color: .btPink, active: vote == -1,
                 count: showCounts ? downCount : nil, action: tapDown)
        }
        .animation(.easeOut(duration: 0.16), value: showCounts)
        .animation(.easeOut(duration: 0.16), value: vote)
        // When a reload delivers fresh server counts (which already include this
        // user's persisted vote), drop the local adjustment so it isn't counted
        // twice. The highlight stays: it comes from the remembered vote.
        .onChange(of: upvoteCount) { _, _ in upDelta = 0 }
        .onChange(of: downvoteCount) { _, _ in downDelta = 0 }
        .sheet(isPresented: $showPushAsk) { PushPermissionSheet(general: true) }
    }

    /// Voting is one of the moments the app may offer push (see PushAskThrottle).
    private func offerPushAfterVote() {
        guard PushAskThrottle.shouldAsk(after: .vote, state: pushManager.permissionState) else { return }
        PushAskThrottle.markAsked()
        Task {
            try? await Task.sleep(for: .seconds(1))
            showPushAsk = true
        }
    }

    private func tapUp() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let was = vote
        if was == 1 {
            upDelta -= 1; setVote(0); onClear()
        } else {
            if was == -1 { downDelta -= 1 }
            upDelta += 1; setVote(1); onUpvote(); offerPushAfterVote()
        }
        hasEverVoted = true
    }

    private func tapDown() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let was = vote
        if was == -1 {
            downDelta -= 1; setVote(0); onClear()
        } else {
            if was == 1 { upDelta -= 1 }
            downDelta += 1; setVote(-1); onDownvote(); offerPushAfterVote()
        }
        hasEverVoted = true
    }

    private func pill(glyph: String, color: Color, active: Bool, count: Int?, action: @escaping () -> Void) -> some View {
        let name = glyph == "▲" ? "Upvote" : "Downvote"
        return Button(action: action) {
            HStack(spacing: 5) {
                Text(glyph)
                    .font(BTFont.bodyBold(size: 11))
                    .foregroundStyle(color)
                if let count {
                    Text("\(count)")
                        .font(BTFont.monoBold(size: 11))
                        .foregroundStyle(color)
                        .contentTransition(.numericText())
                }
            }
            .frame(height: 30)
            .padding(.horizontal, 11)
            .background(active ? color.opacity(0.10) : Color.btSurface)
            .overlay(Capsule().stroke(active ? color.opacity(0.45) : Color.btLine, lineWidth: 1))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(count.map { "\($0)" } ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: - Remembering votes

/// How this person has voted on posts and replies, keyed by the post or reply
/// id. Loaded once per sign-in from the votes table (people can read their own
/// rows) and kept current as they vote, so an arrow stays lit after a reload,
/// on another screen, and on the next launch. Before this the vote lived only
/// in each pill's own state and was forgotten the moment the view was rebuilt.
@MainActor
@Observable
final class VoteMemory {
    private(set) var votes: [UUID: Int] = [:]
    private var loadedFor: UUID?

    func set(_ id: UUID, _ direction: Int) {
        if direction == 0 { votes[id] = nil } else { votes[id] = direction }
    }

    /// Load this person's votes if they are not loaded yet. A failure leaves
    /// things as they were (arrows just start unlit) and is retried next time.
    func ensureLoaded(userId: UUID) async {
        guard loadedFor != userId else { return }
        #if DEBUG
        if FeedDemo.isOn { loadedFor = userId; return }
        #endif
        struct Row: Decodable {
            let postId: UUID?
            let replyId: UUID?
            let direction: Int
            enum CodingKeys: String, CodingKey {
                case postId = "post_id"
                case replyId = "reply_id"
                case direction
            }
        }
        do {
            let rows: [Row] = try await supabase.from("votes")
                .select("post_id, reply_id, direction")
                .eq("user_id", value: userId.uuidString)
                .order("created_at", ascending: false)
                .limit(5000)
                .execute()
                .value
            var loaded: [UUID: Int] = [:]
            for row in rows {
                if let id = row.postId ?? row.replyId { loaded[id] = row.direction }
            }
            // Keep anything voted on while the load was in flight.
            votes = loaded.merging(votes) { _, current in current }
            loadedFor = userId
        } catch {
            print("VoteMemory: failed to load votes: \(error)")
        }
    }

    func reset() {
        votes = [:]
        loadedFor = nil
    }
}

@MainActor let voteMemory = VoteMemory()

#Preview {
    ZStack {
        Color.btBg.ignoresSafeArea()
        VStack(spacing: BTSpacing.xl) {
            VotePills(score: 42, upvoteCount: 45, downvoteCount: 3, onUpvote: {}, onDownvote: {})
            VotePills(score: 0, upvoteCount: 0, downvoteCount: 0, onUpvote: {}, onDownvote: {})
        }
    }
}
