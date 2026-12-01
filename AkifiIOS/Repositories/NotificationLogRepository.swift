import Foundation
import Supabase

/// The user's own `notification_log` rows — the pushes the server sent.
final class NotificationLogRepository: Sendable {
    private let supabase = SupabaseManager.shared.client

    /// Delivered pushes sent at or after `since`. RLS limits the rows to
    /// the signed-in user.
    func fetch(since: Date) async throws -> [NotificationLogRow] {
        let since = AppDateFormatters.nowTimestamp(since)
        return try await SupabasePaging.all("notification_log") { count in
            supabase
                .from("notification_log")
                .select("id, notification_type, payload, sent_at", count: count)
                .eq("delivered", value: true)
                .gte("sent_at", value: since)
        }
    }
}
