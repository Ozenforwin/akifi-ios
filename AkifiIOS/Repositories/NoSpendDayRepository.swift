import Foundation
import Supabase

/// `public.no_spend_days` (1.6.5): the days the user marked «без трат».
/// Owner-only by RLS; a mark is accepted for today and the last few days.
final class NoSpendDayRepository: Sendable {
    private var supabase: PostgrestClient { SupabaseManager.shared.finances }

    private struct Row: Codable, Sendable {
        let day: String
    }

    /// Every marked day, «yyyy-MM-dd».
    func fetchAll() async throws -> [String] {
        let rows: [Row] = try await SupabasePaging.all(
            "no_spend_days", tiebreak: ["day"], key: { AnyHashable($0.day) }
        ) { count in
            supabase
                .from("no_spend_days")
                .select("day", count: count)
        }
        return rows.map(\.day)
    }

    /// Marks `day`; marking it twice is fine.
    func add(_ day: String) async throws {
        try await supabase
            .from("no_spend_days")
            .upsert(Row(day: day), onConflict: "user_id,day", ignoreDuplicates: true)
            .execute()
    }

    func remove(_ day: String) async throws {
        try await supabase
            .from("no_spend_days")
            .delete()
            .eq("day", value: day)
            .execute()
    }
}
