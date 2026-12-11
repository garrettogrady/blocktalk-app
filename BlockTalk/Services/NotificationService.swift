import Foundation

struct NotificationService {
    func fetch(userId: UUID, limit: Int = 50) async throws -> [BTNotification] {
        try await supabase.from("notifications")
            .select()
            .eq("user_id", value: userId.uuidString)
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    func markAllRead(userId: UUID) async throws {
        try await supabase.from("notifications")
            .update(["unread": false])
            .eq("user_id", value: userId.uuidString)
            .eq("unread", value: true)
            .execute()
    }

    /// Persist a single notification as read (used when the user taps it to open
    /// the related post).
    func markRead(id: UUID) async throws {
        try await supabase.from("notifications")
            .update(["unread": false])
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Everything unread about one post (used when a banner for it is tapped, or
    /// its thread is already open when the notification arrives).
    func markRead(userId: UUID, postId: UUID) async throws {
        try await supabase.from("notifications")
            .update(["unread": false])
            .eq("user_id", value: userId.uuidString)
            .eq("related_post_id", value: postId.uuidString)
            .eq("unread", value: true)
            .execute()
    }

    func unreadCount(userId: UUID) async throws -> Int {
        let result: [BTNotification] = try await supabase.from("notifications")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("unread", value: true)
            .execute()
            .value
        return result.count
    }
}
