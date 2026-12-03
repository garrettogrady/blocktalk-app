import SwiftUI

struct IdentityStrip: View {
    let user: BlockTalkUser
    var postCount: Int = 0
    var replyCount: Int = 0
    var totalScore: Int = 0
    var downvoteCount: Int = 0
    var homeShortCode: String?   // nil until the real home resolves — no fake "LES"

    private var level: AuthorityLevel? { user.aura.map(Authority.level(for:)) }
    /// Transplant (or unknown) keeps today's grey; higher tiers take the tier colour.
    private var usernameColor: Color {
        guard let level, level.tier != .transplant else { return .btText2 }
        return level.tier.color
    }

    var body: some View {
        HStack(alignment: .top, spacing: BTSpacing.lg) {
            // Lime squircle avatar with initial
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.btLime)
                .frame(width: 56, height: 56)
                .overlay(
                    Text(String(user.username.prefix(1)).uppercased())
                        .font(BTFont.display(size: 26))
                        .foregroundStyle(Color.btOnAccent)
                )

            VStack(alignment: .leading, spacing: 4) {
                // User number is the headline (lime)
                Text("#\(user.userNumber.formatted(.number))")
                    .font(BTFont.monoBold(size: 22))
                    .foregroundStyle(Color.btLime)

                // @username · home badge
                HStack(spacing: BTSpacing.xs) {
                    Text("@\(user.username)")
                        .font(BTFont.bodySemibold(size: 13))
                        .foregroundStyle(usernameColor)
                    if let homeShortCode {
                        HomeBadge(shortCode: homeShortCode)
                    }
                    // Same gold chip the member's posts carry. Display only.
                    if user.earlyMember == true {
                        DayOneBadge()
                    }
                }

                // Stats — one text run so it lays out on a single baseline and
                // scales to fit instead of the pieces wrapping independently.
                statsText
                    .font(BTFont.monoBold(size: 12))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(BTSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.btSurface)
        .overlay(RoundedRectangle(cornerRadius: BTRadius.lg).stroke(Color.btLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BTRadius.lg))
    }

    /// Single concatenated run: value (bright) · label (dim) · separator (dimmest).
    private var statsText: Text {
        Text("\(postCount)").foregroundStyle(Color.btText)
        + Text(" posts").foregroundStyle(Color.btText2)
        + Text("  ·  ").foregroundStyle(Color.btText3)
        + Text("\(replyCount)").foregroundStyle(Color.btText)
        + Text(" replies").foregroundStyle(Color.btText2)
        + Text("  ·  ").foregroundStyle(Color.btText3)
        + Text("▲ \(totalScore.formatted())").foregroundStyle(Color.btLime)
        + Text("  ").foregroundStyle(Color.btText3)
        + Text("▽ \(downvoteCount.formatted())").foregroundStyle(Color.btPink)
    }
}

#Preview {
    ZStack {
        Color.btBg.ignoresSafeArea()
        IdentityStrip(
            user: BlockTalkUser(
                id: UUID(),
                username: "nyclocal",
                userNumber: 42,
                homeNeighborhoodId: UUID()
            ),
            postCount: 12,
            replyCount: 34,
            totalScore: 89
        )
        .padding()
    }
}
