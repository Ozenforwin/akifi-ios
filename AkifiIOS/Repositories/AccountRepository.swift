import Foundation
import Supabase

final class AccountRepository: Sendable {
    private var supabase: PostgrestClient { SupabaseManager.shared.finances }

    private struct MembershipRow: Decodable {
        let accountId: String
        let role: String
        let isPrimary: Bool
        /// The account's place in this user's own list; nil = never placed.
        let sortOrder: Int?

        enum CodingKeys: String, CodingKey {
            case accountId = "account_id"
            case role
            case isPrimary = "is_primary"
            case sortOrder = "sort_order"
        }
    }

    func fetchAll() async throws -> [Account] {
        var accounts: [Account] = try await SupabasePaging.all("accounts") { count in
            supabase
                .from("accounts")
                .select(count: count)
                .order("created_at")
        }

        // Per-user is_primary and order from account_members (is_primary
        // same as the Telegram app)
        let userId = try await SupabaseManager.shared.currentUserId()
        let memberships: [MembershipRow] = try await SupabasePaging.all("account_members") { count in
            supabase
                .from("account_members")
                .select("account_id, role, is_primary, sort_order", count: count)
                .eq("user_id", value: userId)
        }

        let memberMap = Dictionary(uniqueKeysWithValues: memberships.map { ($0.accountId, $0) })

        for i in accounts.indices {
            if let membership = memberMap[accounts[i].id] {
                accounts[i].isPrimary = membership.isPrimary
            }
        }

        // The user's own order; unplaced accounts after it.
        return AccountOrder.sorted(accounts, positions: memberMap.compactMapValues(\.sortOrder))
    }

    /// `currency` has no default on purpose (M3): a silent "rub" turned the
    /// onboarding's first account into roubles for a USD user.
    func create(name: String, icon: String, color: String, initialBalance: Int64, currency: String, accountType: AccountType = .checking, cardTint: Int? = nil, cardTexture: String? = nil) async throws -> Account {
        struct CreateInput: Encodable {
            let user_id: String
            let name: String
            let icon: String
            let color: String
            let initial_balance: Int64
            let currency: String
            let account_type: String
            // Omitted when nil (the default look) — synthesized encoding
            // skips nil optionals.
            let card_tint: Int?
            let card_texture: String?
        }

        // RLS policy requires user_id = auth.uid().
        // Migration 60 also sets DEFAULT auth.uid() server-side, so this is
        // belt-and-suspenders.
        let userId = try await SupabaseManager.shared.currentUserId()

        // iOS stores kopecks, DB stores whole rubles
        let balanceRubles = initialBalance / 100
        return try await supabase
            .from("accounts")
            .insert(CreateInput(
                user_id: userId,
                name: name,
                icon: icon,
                color: color,
                initial_balance: balanceRubles,
                currency: currency,
                account_type: accountType.rawValue,
                card_tint: cardTint,
                card_texture: cardTexture
            ))
            .select()
            .single()
            .execute()
            .value
    }

    /// The card's strength and texture, written together. `texture` nil is
    /// sent as an explicit null («Без текстуры»).
    struct CardAppearance: Equatable, Sendable {
        var tint: Int?
        var texture: String?
    }

    /// `appearance` nil leaves `card_tint` / `card_texture` untouched.
    func update(id: String, name: String, icon: String, color: String, currency: String, initialBalance: Int64? = nil, appearance: CardAppearance? = nil) async throws {
        try await supabase
            .from("accounts")
            .update(Self.updateInput(name: name, icon: icon, color: color, currency: currency, initialBalance: initialBalance, appearance: appearance))
            .eq("id", value: id)
            .execute()
    }

    struct UpdateInput: Encodable {
        let name: String
        let icon: String
        let color: String
        let currency: String
        /// Whole units; omitted when nil (the balance wasn't touched).
        let initialBalance: Int64?
        let appearance: CardAppearance?

        enum CodingKeys: String, CodingKey {
            case name, icon, color, currency
            case initialBalance = "initial_balance"
            case cardTint = "card_tint"
            case cardTexture = "card_texture"
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encode(icon, forKey: .icon)
            try c.encode(color, forKey: .color)
            try c.encode(currency, forKey: .currency)
            try c.encodeIfPresent(initialBalance, forKey: .initialBalance)
            if let appearance {
                if let tint = appearance.tint { try c.encode(tint, forKey: .cardTint) } else { try c.encodeNil(forKey: .cardTint) }
                if let texture = appearance.texture { try c.encode(texture, forKey: .cardTexture) } else { try c.encodeNil(forKey: .cardTexture) }
            }
        }
    }

    /// iOS keeps kopecks, the column whole units.
    static func updateInput(name: String, icon: String, color: String, currency: String, initialBalance: Int64?, appearance: CardAppearance?) -> UpdateInput {
        UpdateInput(name: name, icon: icon, color: color, currency: currency,
                    initialBalance: initialBalance.map { $0 / 100 }, appearance: appearance)
    }

    func delete(id: String) async throws {
        try await supabase
            .from("accounts")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    /// Saves the user's own order of accounts (theirs only — a shared
    /// account keeps its place in the partner's list).
    func saveOrder(_ ids: [String]) async throws {
        try await supabase.rpc("set_my_account_order", params: ["p_account_ids": ids]).execute()
    }

    func setPrimary(id: String) async throws {
        try await supabase.rpc("set_my_primary_account", params: ["p_account_id": id]).execute()
    }
}
