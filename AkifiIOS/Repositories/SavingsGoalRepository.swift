import Foundation
import Supabase

final class SavingsGoalRepository: Sendable {
    private var supabase: PostgrestClient { SupabaseManager.shared.finances }

    func currentUserId() async throws -> String {
        try await SupabaseManager.shared.currentUserId()
    }

    func fetchAll() async throws -> [SavingsGoal] {
        try await SupabasePaging.all("savings_goals") { count in
            supabase
                .from("savings_goals")
                .select(count: count)
                .order("priority", ascending: true)
                .order("created_at", ascending: false)
        }
    }

    func create(_ input: CreateSavingsGoalInput) async throws -> SavingsGoal {
        try await supabase
            .from("savings_goals")
            .insert(input)
            .select()
            .single()
            .execute()
            .value
    }

    func update(id: String, _ input: UpdateSavingsGoalInput) async throws {
        try await supabase
            .from("savings_goals")
            .update(input)
            .eq("id", value: id)
            .execute()
    }

    /// The goal form's edit (see `EditSavingsGoalInput`).
    func update(id: String, edit input: EditSavingsGoalInput) async throws {
        try await supabase
            .from("savings_goals")
            .update(input)
            .eq("id", value: id)
            .execute()
    }

    func delete(id: String) async throws {
        try await supabase
            .from("savings_goals")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    func fetchContributions(goalId: String) async throws -> [SavingsContribution] {
        try await SupabasePaging.all("savings_contributions") { count in
            supabase
                .from("savings_contributions")
                .select(count: count)
                .eq("goal_id", value: goalId)
                .order("created_at", ascending: false)
        }
    }

    /// Rollback path of `SavingsViewModel.addContribution` when the linked
    /// account transfer was rejected.
    func deleteContribution(id: String) async throws {
        try await supabase
            .from("savings_contributions")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    func addContribution(_ input: CreateContributionInput) async throws -> SavingsContribution {
        try await supabase
            .from("savings_contributions")
            .insert(input)
            .select()
            .single()
            .execute()
            .value
    }
}

struct CreateSavingsGoalInput: Encodable, Sendable {
    let user_id: String
    let name: String
    let icon: String
    let color: String
    let target_amount: Int64
    let deadline: String?
    let account_id: String?
    let reminder_enabled: Bool
    let priority: Int
    /// Percent, 0…100 (DB CHECK); 0 = no interest. NOT NULL columns with
    /// defaults — the form collected them and dropped them (V7).
    let interest_rate: Decimal
    /// "annual" | "monthly".
    let interest_type: String
    let interest_compound: Bool
}

/// Everything the goal form edits (UX audit 2026-11-29: a goal could not be
/// edited at all). `deadline` and `account_id` are written as JSON `null`
/// when cleared — a nil left out of the body would keep the old value.
/// `completed_at` follows the status the edit leads to (a new target can
/// complete a goal or reopen it).
struct EditSavingsGoalInput: Encodable, Sendable, Equatable {
    enum CompletedAt: Equatable, Sendable {
        case keep
        case set(String)
        case clear
    }

    let name: String
    let icon: String
    let color: String
    let targetAmount: Int64
    let deadline: String?
    let accountId: String?
    /// Percent, 0…100 (DB CHECK).
    let interestRate: Decimal
    let interestType: String
    let interestCompound: Bool
    let status: SavingsGoalStatus
    let completedAt: CompletedAt

    private enum CodingKeys: String, CodingKey {
        case name, icon, color, deadline, status
        case targetAmount = "target_amount"
        case accountId = "account_id"
        case interestRate = "interest_rate"
        case interestType = "interest_type"
        case interestCompound = "interest_compound"
        case completedAt = "completed_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(icon, forKey: .icon)
        try c.encode(color, forKey: .color)
        try c.encode(targetAmount, forKey: .targetAmount)
        try c.encode(deadline, forKey: .deadline)
        try c.encode(accountId, forKey: .accountId)
        try c.encode(interestRate, forKey: .interestRate)
        try c.encode(interestType, forKey: .interestType)
        try c.encode(interestCompound, forKey: .interestCompound)
        try c.encode(status.rawValue, forKey: .status)
        switch completedAt {
        case .keep: break
        case .set(let value): try c.encode(value, forKey: .completedAt)
        case .clear: try c.encodeNil(forKey: .completedAt)
        }
    }
}

struct UpdateSavingsGoalInput: Encodable, Sendable {
    let name: String?
    let target_amount: Int64?
    let current_amount: Int64?
    let status: String?
    let deadline: String?
}

struct CreateContributionInput: Encodable, Sendable {
    let user_id: String
    let goal_id: String
    let amount: Int64
    let type: String
    let note: String?
}
