import Foundation

struct NotificationPreferencesService {
    func fetch(userId: UUID) async throws -> NotificationPreferences? {
        let rows: [NotificationPreferences] = try await supabase.from("notification_preferences")
            .select()
            .eq("user_id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func upsert(_ prefs: NotificationPreferences) async throws {
        do {
            try await supabase.from("notification_preferences")
                .upsert(prefs, onConflict: "user_id")
                .execute()
        } catch {
            // Before script 00045 there is no `votes` column and the save above is
            // rejected whole. Save the rest so the other switches keep working.
            struct Legacy: Encodable {
                let user_id: UUID
                let master_enabled, replies, replied_to, manually_followed, weekly_prompt, authority: Bool
            }
            try await supabase.from("notification_preferences")
                .upsert(Legacy(user_id: prefs.userId, master_enabled: prefs.masterEnabled,
                               replies: prefs.replies, replied_to: prefs.repliedTo,
                               manually_followed: prefs.manuallyFollowed,
                               weekly_prompt: prefs.weeklyPrompt, authority: prefs.authority),
                        onConflict: "user_id")
                .execute()
        }
    }
}
