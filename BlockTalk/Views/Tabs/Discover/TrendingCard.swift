import SwiftUI

struct TrendingCard: View {
    let post: Post

    @Environment(AppState.self) private var appState
    @Environment(ModerationStore.self) private var moderation
    @Environment(LocalContentStore.self) private var localContent
    @Environment(NotificationStore.self) private var notifications
    @Environment(EnrollmentStore.self) private var enrollments
    @State private var showReport = false
    @State private var showPushAsk = false
    @State private var showSettingsAlert = false

    /// Match PostCard: a post is "yours" by author id OR anything you made this
    /// session (local store) — so you never get a report/flag on your own post.
    private var isOwnPost: Bool {
        if let uid = appState.currentUser?.id, uid == post.userId { return true }
        return localContent.posts.contains { $0.id == post.id }
    }

    private func castVote(_ direction: Int) {
        guard let userId = appState.currentUser?.id else { return }
        Task { try? await PostService().vote(postId: post.id, userId: userId, direction: direction) }
    }

    private func clearVote() {
        guard let userId = appState.currentUser?.id else { return }
        Task { try? await PostService().removeVote(postId: post.id, userId: userId) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BTSpacing.sm) {
            // TOP TRENDING chip
            HStack(spacing: BTSpacing.xs) {
                Image(systemName: "trophy.fill").font(.system(size: 10))
                Text("TOP TRENDING").font(BTFont.monoBold(size: 10)).tracking(1)
            }
            .foregroundStyle(Color.btLime)

            // Meta row
            HStack(spacing: 6) {
                if let a = post.author {
                    Text("@\(a.username ?? "user")")
                        .font(BTFont.bodySemibold(size: 11))
                        .foregroundStyle(Color.btText)
                    Text("#\((a.userNumber ?? 0).formatted(.number))")
                        .font(BTFont.monoBold(size: 11))
                        .foregroundStyle(Color.btLime)
                    if let home = a.home?.shortCode {
                        HomeBadge(shortCode: home)
                    }
                }
                Spacer(minLength: 0)
            }

            // Body
            Text(post.text)
                .font(BTFont.body(size: 13))
                .foregroundStyle(Color.btText)
                .lineSpacing(4)
                .lineLimit(4)
                .multilineTextAlignment(.leading)

            // Action row — matches every other post card
            HStack(spacing: 6) {
                VotePills(score: post.score, upvoteCount: post.upvoteCount, downvoteCount: post.downvoteCount, targetId: post.id, onUpvote: { castVote(1) }, onDownvote: { castVote(-1) }, onClear: { clearVote() })

                actionButton(systemName: enrollments.isEnrolled(post.id) ? "bell.fill" : "bell",
                             active: enrollments.isEnrolled(post.id), activeColor: .btLime) {
                    guard let userId = appState.currentUser?.id else { return }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    if enrollments.isEnrolled(post.id) {
                        enrollments.unenroll(userId: userId, postId: post.id)
                    } else {
                        switch pushManager.permissionState {
                        case .undetermined: showPushAsk = true
                        case .denied: showSettingsAlert = true
                        case .granted: break
                        }
                        enrollments.enroll(userId: userId, postId: post.id)
                    }
                }
                actionButton(systemName: "square.and.arrow.up") {
                    ShareHelper.sharePost(post)
                }
                if !isOwnPost {
                    if moderation.isReported(post.id) {
                        actionButton(systemName: "flag.fill", active: true, activeColor: .btPink) {}
                    } else {
                        actionButton(systemName: "flag") { showReport = true }
                    }
                }

                Spacer(minLength: 0)

                (Text("\(post.replyCount)").foregroundStyle(Color.btText)
                 + Text(" replies").foregroundStyle(Color.btText2))
                    .font(BTFont.monoBold(size: 11))
            }
        }
        .padding(BTSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.btLime.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLime.opacity(0.3), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
        .sheet(isPresented: $showPushAsk) {
            PushPermissionSheet()
        }
        .alert("Push notifications are off", isPresented: $showSettingsAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn on notifications in Settings to get replies on this post.")
        }
        .sheet(isPresented: $showReport) {
            ReportModalView(postId: post.id) { short in
                moderation.report(postId: post.id, reasonShort: short)
                notifications.add(kind: "moderation", title: "Report received",
                                  preview: "Thanks. We're reviewing this post.",
                                  relatedPostId: post.id)
            }
        }
    }

    private func actionButton(systemName: String, active: Bool = false, activeColor: Color = .btText2, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13))
                .foregroundStyle(active ? activeColor : Color.btText2)
                .frame(width: 30, height: 30)
                .background(active ? activeColor.opacity(0.12) : Color.btSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: BTRadius.sm)
                        .stroke(active ? activeColor.opacity(0.45) : Color.btLine, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: BTRadius.sm))
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ZStack {
        Color.btBg.ignoresSafeArea()
        TrendingCard(
            post: Post(
                id: UUID(), userId: UUID(), neighborhoodId: UUID(),
                text: "the bodega cat on 7th just stole someone's breakfast sandwich right off the counter. no regrets.",
                isDailyPrompt: false, score: 142, upvoteCount: 150, downvoteCount: 8, replyCount: 38, reportCount: 0, status: .live,
                author: PostAuthor(username: "streetrat", userNumber: 4827, home: .init(shortCode: "LES"), aura: 12000)
            )
        )
        .environment(AppState())
        .environment(ModerationStore())
        .environment(LocalContentStore())
        .environment(NotificationStore())
        .environment(EnrollmentStore())
        .padding()
    }
}
