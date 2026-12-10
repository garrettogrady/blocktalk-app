import SwiftUI

struct BoroughCard: View {
    let borough: String
    let posts: [Post]

    var body: some View {
        VStack(alignment: .leading, spacing: BTSpacing.md) {
            Text(borough.uppercased())
                .font(BTFont.monoBold(size: 12))
                .tracking(1)
                .foregroundStyle(Color.btLime)

            VStack(spacing: 0) {
                ForEach(Array(posts.enumerated()), id: \.element.id) { i, post in
                    // Each mini-post opens its full detail (relies on the
                    // navigationDestination(for: Post.self) on the Discover stack).
                    NavigationLink(value: post) {
                        miniPostRow(post)
                    }
                    .buttonStyle(.plain)
                    if i < posts.count - 1 {
                        Divider().background(Color.btLine)
                    }
                }
            }
        }
        .padding(BTSpacing.lg)
        // Narrower now that a card holds one post: more boroughs fit on screen.
        .frame(width: 200, alignment: .leading)
        .background(Color.btSurface)
        .cornerRadius(BTRadius.lg)
        .overlay(
            RoundedRectangle(cornerRadius: BTRadius.lg)
                .stroke(Color.btLine, lineWidth: 1)
        )
    }

    private func miniPostRow(_ post: Post) -> some View {
        VStack(alignment: .leading, spacing: BTSpacing.xs) {
            Text(post.text)
                .font(BTFont.body(size: 12))
                .foregroundStyle(Color.btText)
                .lineLimit(2, reservesSpace: true)   // equal card heights
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("▲ \(post.score) · \(post.replyCount) replies")
                .font(BTFont.monoBold(size: 9))
                .foregroundStyle(Color.btText3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, BTSpacing.sm)
        .contentShape(Rectangle())   // whole row is tappable, not just the text
    }
}
