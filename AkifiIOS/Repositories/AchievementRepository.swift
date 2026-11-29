import Foundation
import Supabase

final class AchievementRepository: Sendable {
    private let supabase = SupabaseManager.shared.client

    func fetchAll() async throws -> [Achievement] {
        try await SupabasePaging.all("achievements") { count in
            supabase
                .from("achievements")
                .select(count: count)
                .order("sort_order")
        }
    }

    func fetchUserAchievements() async throws -> [UserAchievement] {
        try await SupabasePaging.all("user_achievements") { count in
            supabase
                .from("user_achievements")
                .select(count: count)
        }
    }

    func markNotified(id: String) async throws {
        try await supabase
            .from("user_achievements")
            .update(["notified": true])
            .eq("id", value: id)
            .execute()
    }

    /// Several unlocks seen elsewhere (another device), shown here now.
    func markNotified(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await supabase
            .from("user_achievements")
            .update(["notified": true])
            .in("id", values: ids)
            .execute()
    }

    /// Writes unlocks the phone decided (`AchievementEvaluator`). One row
    /// per (user, achievement) — the unique key — so a repeat is a no-op
    /// update. `notified` is true: the app shows them right away.
    func unlock(userId: String, achievementIds: [String], at date: Date = Date()) async throws {
        guard !achievementIds.isEmpty else { return }
        let unlockedAt = AppDateFormatters.utcTimestamp.string(from: date)
        let rows = achievementIds.map {
            UnlockRow(user_id: userId, achievement_id: $0, unlocked_at: unlockedAt, progress: 1, notified: true)
        }
        try await supabase
            .from("user_achievements")
            .upsert(rows, onConflict: "user_id,achievement_id")
            .execute()
    }

    private struct UnlockRow: Encodable, Sendable {
        let user_id: String
        let achievement_id: String
        let unlocked_at: String
        let progress: Double
        let notified: Bool
    }
}
