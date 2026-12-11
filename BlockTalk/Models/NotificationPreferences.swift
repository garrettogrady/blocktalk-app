import Foundation

struct NotificationPreferences: Codable {
    var userId: UUID
    var masterEnabled: Bool
    var replies: Bool
    var repliedTo: Bool
    var manuallyFollowed: Bool
    var weeklyPrompt: Bool
    var authority: Bool
    /// Upvotes on your posts and comments (column added by script 00045).
    var votes: Bool = true

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case masterEnabled = "master_enabled"
        case replies
        case repliedTo = "replied_to"
        case manuallyFollowed = "manually_followed"
        case weeklyPrompt = "weekly_prompt"
        case authority
        case votes
    }

    static let defaults = NotificationPreferences(
        userId: UUID(),
        masterEnabled: true,
        replies: true,
        repliedTo: true,
        manuallyFollowed: true,
        weeklyPrompt: true,
        authority: true
    )
}

extension NotificationPreferences {
    /// `votes` is missing from the row until script 00045 has been run, so it
    /// decodes as on rather than failing the whole fetch.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(UUID.self, forKey: .userId)
        masterEnabled = try c.decode(Bool.self, forKey: .masterEnabled)
        replies = try c.decode(Bool.self, forKey: .replies)
        repliedTo = try c.decode(Bool.self, forKey: .repliedTo)
        manuallyFollowed = try c.decode(Bool.self, forKey: .manuallyFollowed)
        weeklyPrompt = try c.decode(Bool.self, forKey: .weeklyPrompt)
        authority = try c.decodeIfPresent(Bool.self, forKey: .authority) ?? true
        votes = try c.decodeIfPresent(Bool.self, forKey: .votes) ?? true
    }
}
