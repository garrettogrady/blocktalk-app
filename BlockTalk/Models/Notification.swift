import Foundation

struct BTNotification: Codable, Identifiable, Sendable {
    let id: UUID
    let userId: UUID
    let kind: String
    let title: String
    var preview: String?
    var meta: String?
    var unread: Bool
    var relatedPostId: UUID?
    /// The comment this is about, so a tap can scroll to it. Nil for older rows
    /// and until script 00045 has been run.
    var relatedReplyId: UUID?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case kind, title, preview, meta, unread
        case relatedPostId = "related_post_id"
        case relatedReplyId = "related_reply_id"
        case createdAt = "created_at"
    }

    /// The level reached, for kind == "authority" (meta is "level:N").
    var authorityLevel: AuthorityLevel? {
        guard kind == "authority", let meta, meta.hasPrefix("level:"),
              let index = Int(meta.dropFirst("level:".count)),
              (1...Authority.levelCount).contains(index) else { return nil }
        return AuthorityLevel(index: index)
    }
}

