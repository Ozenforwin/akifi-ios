import Foundation
import Supabase

final class TransactionRepository: Sendable {
    private var supabase: PostgrestClient { SupabaseManager.shared.finances }

    /// Every visible transaction — the COMPLETE set, always.
    ///
    /// Account balances are `initial_balance + Σincome − Σexpense` over the
    /// whole history, so a missing tail does not hide old rows, it corrupts
    /// the balance on the home screen. `SupabasePaging` guarantees
    /// completeness regardless of PostgREST's `max-rows`; see its doc
    /// comment for the 2026-09-10 shared-account incident this prevents.
    func fetchAll(accountId: String? = nil, from: String? = nil, to: String? = nil) async throws -> [Transaction] {
        try await SupabasePaging.all("transactions") { count in
            var query = supabase
                .from("transactions")
                .select(count: count)

            if let accountId {
                query = query.eq("account_id", value: accountId)
            }
            if let from {
                query = query.gte("date", value: from)
            }
            if let to {
                query = query.lte("date", value: to)
            }

            return query
                .order("date", ascending: false)
                .order("created_at", ascending: false)
        }
    }

    func currentUserId() async throws -> String {
        try await SupabaseManager.shared.currentUserId()
    }

    /// One row by id (as RLS shows it), nil when there is none.
    func fetch(id: String) async throws -> Transaction? {
        let rows: [Transaction] = try await supabase
            .from("transactions")
            .select()
            .eq("id", value: id)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    /// `create`, idempotent on the input's client-generated `id`: when a
    /// previous attempt already wrote that id (23505), the stored row is
    /// returned instead of an error. For batches that must be safe to
    /// retry after a partial failure — deterministic ids
    /// (`DeterministicUUID`) make the second run skip what the first one
    /// wrote (V1 deposit payouts, V3 bank import).
    func createOnce(_ input: CreateTransactionInput) async throws -> (row: Transaction, inserted: Bool) {
        do {
            return (try await create(input), true)
        } catch let error as PostgrestError where error.code == "23505" {
            guard let id = input.id, let existing = try await fetch(id: id) else { throw error }
            return (existing, false)
        }
    }

    /// Creates a transaction. If this is an expense with a different
    /// `payment_source_account_id` than `account_id`, routes through the
    /// `create_expense_with_auto_transfer` RPC — atomic creation of the
    /// expense + matching transfer pair. Income/transfer/simple-expense
    /// flows fall back to a plain INSERT.
    func create(_ input: CreateTransactionInput) async throws -> Transaction {
        let shouldUseRPC = input.type == TransactionType.expense.rawValue
            && input.payment_source_account_id != nil
            && input.payment_source_account_id != input.account_id
            && input.transfer_group_id == nil

        if shouldUseRPC {
            return try await createExpenseWithAutoTransfer(input)
        }

        return try await supabase
            .from("transactions")
            .insert(input)
            .select()
            .single()
            .execute()
            .value
    }

    private func createExpenseWithAutoTransfer(_ input: CreateTransactionInput) async throws -> Transaction {
        // See `CreateExpenseWithAutoTransferParams`. PostgREST matches RPC
        // overloads by the exact set of argument *names* present in the JSON
        // body. Swift's default Encodable DROPS keys whose
        // value is nil, which would make the 8-arg signature no longer match
        // the 10-arg overload (or vice versa), returning "Could not find the
        // function". Force all keys into the payload by using a custom
        // encode(to:) that emits JSON null for missing fields.
        //
        // Routing between the two overloads: when `source_amount` +
        // `source_currency` are both non-nil we include them in the payload
        // → Postgres routes to the 10-arg cross-currency overload. When
        // they're nil we DROP those keys from the payload → Postgres routes
        // to the 8-arg same-currency version.
        let params = try CreateExpenseWithAutoTransferParams(input: input)

        // RPC returns the expense id (= `p_id` when sent) as a JSON string →
        // decode and re-fetch the row.
        let newId: String = try await supabase
            .rpc("create_expense_with_auto_transfer", params: params)
            .execute()
            .value

        return try await supabase
            .from("transactions")
            .select()
            .eq("id", value: newId)
            .single()
            .execute()
            .value
    }

    /// Updates a transaction. Expense-with-auto-transfer routes through the
    /// `update_expense_with_auto_transfer` RPC so the transfer pair stays
    /// synchronised. Plain transactions hit the table directly.
    func update(id: String, _ input: UpdateTransactionInput) async throws {
        if input.useAutoTransferUpdate {
            try await updateExpenseWithAutoTransfer(id: id, input)
            // `update_expense_with_auto_transfer` never touches the personal
            // mark (contract §B3): it is its own PATCH on the main expense.
            if input.updatesPersonalDebt {
                try await updatePersonalDebt(id: id, userId: input.personal_debt_user_id)
            }
            return
        }

        // Y5: return the touched ids and fail on none. A zero-row UPDATE is
        // what PostgREST answers when RLS hides the row — including a
        // request that went out with the anon key after a failed refresh.
        // It used to count as success: the edit vanished on the next fetch.
        let touched: [RowId] = try await supabase
            .from("transactions")
            .update(input)
            .eq("id", value: id)
            .select("id")
            .execute()
            .value
        guard !touched.isEmpty else { throw TransactionWriteError.noRowsAffected }
    }

    private struct RowId: Decodable { let id: String }

    /// `{"personal_debt_user_id": <uuid|null>}` on one row (contract §B3).
    private func updatePersonalDebt(id: String, userId: String?) async throws {
        let touched: [RowId] = try await supabase
            .from("transactions")
            .update(PersonalDebtPatch(personal_debt_user_id: userId))
            .eq("id", value: id)
            .select("id")
            .execute()
            .value
        guard !touched.isEmpty else { throw TransactionWriteError.noRowsAffected }
    }

    private func updateExpenseWithAutoTransfer(id: String, _ input: UpdateTransactionInput) async throws {
        // See note in createExpenseWithAutoTransfer — must emit null keys,
        // not omit them, so PostgREST matches the 6-arg signature.
        struct Params: Encodable {
            let p_expense_id: String
            let p_amount: Decimal?
            let p_category_id: String?
            let p_date: String?
            let p_description: String?
            let p_merchant_name: String?
            let p_foreign_amount: Decimal?
            let p_foreign_currency: String?
            let p_fx_rate: Decimal?
            let p_source_amount: Decimal?
            let p_source_currency: String?
            /// When true we emit the foreign-keys (even as null) so PostgREST
            /// picks the ADR-001 9-arg overload. Otherwise we drop them and
            /// the original 6-arg function handles the call.
            let includeForeignKeys: Bool
            /// When true we emit `p_source_amount` + `p_source_currency` so
            /// PostgREST picks the 11-arg cross-currency overload (Phase 3.1)
            /// — without it the transfer-out leg is updated in target
            /// currency instead of source currency (the 92.5× edit bug).
            /// Implies `includeForeignKeys`.
            let includeSourceKeys: Bool

            enum CodingKeys: String, CodingKey {
                case p_expense_id, p_amount, p_category_id
                case p_date, p_description, p_merchant_name
                case p_foreign_amount, p_foreign_currency, p_fx_rate
                case p_source_amount, p_source_currency
            }

            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_expense_id, forKey: .p_expense_id)
                try c.encode(p_amount, forKey: .p_amount)
                try c.encode(p_category_id, forKey: .p_category_id)
                try c.encode(p_date, forKey: .p_date)
                try c.encode(p_description, forKey: .p_description)
                try c.encode(p_merchant_name, forKey: .p_merchant_name)
                if includeForeignKeys || includeSourceKeys {
                    try c.encode(p_foreign_amount, forKey: .p_foreign_amount)
                    try c.encode(p_foreign_currency, forKey: .p_foreign_currency)
                    try c.encode(p_fx_rate, forKey: .p_fx_rate)
                }
                if includeSourceKeys {
                    try c.encode(p_source_amount, forKey: .p_source_amount)
                    try c.encode(p_source_currency, forKey: .p_source_currency)
                }
            }
        }
        // Always emit BOTH foreign-* and source-* keys (as JSON null when
        // unset) so PostgREST routes unambiguously to the 11-arg overload.
        // The 9-arg overload still exists for legacy clients but with both
        // visible we'd hit "Could not choose the best candidate function"
        // since DEFAULTs make either signature applicable. The 11-arg fn
        // handles the same-currency case (p_source_currency=NULL → falls
        // back to writing p_amount on the transfer-out leg).
        let hasForeign = input.foreign_amount != nil && input.foreign_currency != nil
        let includeForeign = hasForeign || input.replaceCurrencyFields
        let params = Params(
            p_expense_id: id,
            p_amount: input.amount,
            p_category_id: input.category_id,
            p_date: input.date,
            p_description: input.description,
            p_merchant_name: input.merchant_name,
            p_foreign_amount: input.foreign_amount,
            p_foreign_currency: input.foreign_currency,
            p_fx_rate: input.fx_rate,
            p_source_amount: input.source_amount,
            p_source_currency: input.source_currency,
            includeForeignKeys: includeForeign,
            includeSourceKeys: true
        )
        try await supabase
            .rpc("update_expense_with_auto_transfer", params: params)
            .execute()
    }

    /// Deletes a transaction. If it's an expense with an auto-transfer
    /// group, routes through `delete_expense_with_auto_transfer` to remove
    /// all three rows atomically.
    func delete(id: String) async throws {
        // Inspect the row first so we know whether it's part of an auto-transfer triple.
        let row = try await supabase
            .from("transactions")
            .select("id, auto_transfer_group_id, type")
            .eq("id", value: id)
            .single()
            .execute()
            .data

        struct Meta: Decodable {
            let id: String
            let auto_transfer_group_id: String?
            let type: String
        }
        let meta = try JSONDecoder().decode(Meta.self, from: row)

        // Auto-transfer triplet — always delete via RPC, which removes all
        // three rows (expense + pair).
        if meta.auto_transfer_group_id != nil {
            struct Params: Encodable { let p_expense_id: String }
            try await supabase
                .rpc("delete_expense_with_auto_transfer", params: Params(p_expense_id: id))
                .execute()
            return
        }

        // The lookup above saw the row; a delete that removes nothing was
        // refused by RLS (viewer role) — not a success (Y5).
        let removed: [RowId] = try await supabase
            .from("transactions")
            .delete()
            .eq("id", value: id)
            .select("id")
            .execute()
            .value
        guard !removed.isEmpty else { throw TransactionWriteError.noRowsAffected }
    }

    /// Deletes both legs of a manual transfer in one request (Y8): every
    /// row of the `transfer_group_id` that is not part of an auto-transfer
    /// triplet (those go through `delete_expense_with_auto_transfer`).
    /// Deleting one leg used to leave the other on its account, shifting
    /// that balance by the transfer amount. Zero rows = already deleted
    /// (the caller validated the session first).
    func deleteTransferGroup(groupId: String) async throws {
        try await supabase
            .from("transactions")
            .delete()
            .eq("transfer_group_id", value: groupId)
            .is("auto_transfer_group_id", value: nil)
            .execute()
    }
}

/// Write outcomes PostgREST reports as success.
enum TransactionWriteError: LocalizedError, Equatable {
    /// The UPDATE / DELETE matched no row this session may change.
    case noRowsAffected

    var errorDescription: String? {
        switch self {
        case .noRowsAffected: return String(localized: "sync.error.noRowsAffected")
        }
    }
}

/// Body of `create_expense_with_auto_transfer`.
struct CreateExpenseWithAutoTransferParams: Encodable, Sendable {
    /// Client-generated id of the expense row (`CreateTransactionInput.id`).
    /// Makes the RPC idempotent: a replay after a lost response fails
    /// with 23505 on this id instead of writing a second triplet, and
    /// the local placeholder and the server row share identity.
    /// Always emitted (JSON null when absent) — the key set selects
    /// the 14-arg overload.
    let p_id: String?
    let p_account_id: String
    let p_category_id: String?
    let p_amount: Decimal
    let p_currency: String
    let p_date: String
    let p_description: String?
    let p_merchant_name: String?
    let p_payment_source_account_id: String?
    let p_source_amount: Decimal?
    let p_source_currency: String?
    let p_foreign_amount: Decimal?
    let p_foreign_currency: String?
    let p_fx_rate: Decimal?
    /// Personal spending on a shared account (contract §B3). Emitted only
    /// when set: the 15-key body routes to the 15-arg overload
    /// (20261128090002), the 14-key body keeps routing to the 14-arg one —
    /// a plain expense never depends on the 1.6 migration.
    var p_personal_debt_user_id: String? = nil
    /// When true we emit `p_source_amount` + `p_source_currency`
    /// keys (even if null) so Postgres picks the 10-arg overload.
    /// When false we drop them entirely — 8-arg matches.
    let includeSourceKeys: Bool
    /// When true we emit `p_foreign_amount` + `p_foreign_currency` +
    /// `p_fx_rate` keys so Postgres picks the 13-arg multi-currency
    /// overload (ADR-001 Phase 3). Implies `includeSourceKeys`.
    let includeForeignKeys: Bool

    enum CodingKeys: String, CodingKey {
        case p_id
        case p_account_id, p_category_id, p_amount, p_currency
        case p_date, p_description, p_merchant_name
        case p_payment_source_account_id
        case p_source_amount, p_source_currency
        case p_foreign_amount, p_foreign_currency, p_fx_rate
        case p_personal_debt_user_id
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(p_id, forKey: .p_id)
        try c.encode(p_account_id, forKey: .p_account_id)
        try c.encode(p_category_id, forKey: .p_category_id)
        try c.encode(p_amount, forKey: .p_amount)
        try c.encode(p_currency, forKey: .p_currency)
        try c.encode(p_date, forKey: .p_date)
        try c.encode(p_description, forKey: .p_description)
        try c.encode(p_merchant_name, forKey: .p_merchant_name)
        try c.encode(p_payment_source_account_id, forKey: .p_payment_source_account_id)
        if includeSourceKeys || includeForeignKeys {
            try c.encode(p_source_amount, forKey: .p_source_amount)
            try c.encode(p_source_currency, forKey: .p_source_currency)
        }
        if includeForeignKeys {
            try c.encode(p_foreign_amount, forKey: .p_foreign_amount)
            try c.encode(p_foreign_currency, forKey: .p_foreign_currency)
            try c.encode(p_fx_rate, forKey: .p_fx_rate)
        }
        if let p_personal_debt_user_id {
            try c.encode(p_personal_debt_user_id, forKey: .p_personal_debt_user_id)
        }
    }
}

extension CreateExpenseWithAutoTransferParams {
    /// The DB has 8/10/13/14-arg overloads of create_expense_with_auto_transfer
    /// (older ones kept "for older clients"). PostgREST cannot disambiguate
    /// when the request is a subset of any of them — a 10-key call matches
    /// both the 10-arg AND the 13-arg overload (the extra params default to
    /// NULL) and we get "Could not choose the best candidate function".
    /// Always emit ALL 14 keys; only the 14-arg overload (13 + `p_id`,
    /// migration 2026111712…) has those names so routing is unambiguous.
    init(input: CreateTransactionInput) throws {
        let accountId = input.account_id
        guard !accountId.isEmpty else {
            throw NSError(
                domain: "TransactionRepository", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "account_id is required for expense with auto-transfer"]
            )
        }
        self.init(
            p_id: input.id,
            p_account_id: accountId,
            p_category_id: input.category_id,
            p_amount: input.amount,
            p_currency: input.currency ?? "RUB",
            p_date: input.date,
            p_description: input.description,
            p_merchant_name: input.merchant_name,
            p_payment_source_account_id: input.payment_source_account_id,
            p_source_amount: input.source_amount,
            p_source_currency: input.source_currency,
            p_foreign_amount: input.foreign_amount,
            p_foreign_currency: input.foreign_currency,
            p_fx_rate: input.fx_rate,
            p_personal_debt_user_id: input.personal_debt_user_id,
            includeSourceKeys: true,
            includeForeignKeys: true
        )
    }
}

struct CreateTransactionInput: Codable, Sendable {
    /// Client-generated UUID. When set, the INSERT carries an explicit `id`
    /// so the local placeholder and the server row share identity — offline
    /// edit/delete chains replay against the same id, and a duplicate replay
    /// fails with 23505 which the queue treats as "already synced".
    /// Nil → key dropped from the payload → server generates the id.
    let id: String?
    let user_id: String
    /// Never nil: a row without an account is in no balance (the user sees
    /// more money than they have — prod, 2026-12-09). The server refuses one
    /// too (`trg_transactions_account_required`).
    let account_id: String
    /// ADR-001: amount in the account's own currency (main units, not kopecks).
    /// Legacy field, kept equal to `amount_native` on every new write.
    let amount: Decimal
    /// ADR-001 canonical amount. Client sends it explicitly so the server
    /// doesn't have to fall back to the Phase 1 compat trigger.
    let amount_native: Decimal
    /// The account's own currency (legacy label, matches `accounts.currency`).
    /// Not the user's entry currency — that lives in `foreign_currency`.
    let currency: String?
    /// Set when the user entered the amount in a currency different from the
    /// account's. `amount_native = foreign_amount × fx_rate`. Both NULL when
    /// the user typed in the account's own currency.
    let foreign_amount: Decimal?
    let foreign_currency: String?
    let fx_rate: Decimal?
    let type: String
    let date: String
    let description: String?
    let category_id: String?
    let merchant_name: String?
    let transfer_group_id: String?
    /// When non-nil and different from `account_id`, routes through the
    /// auto-transfer RPC on the server.
    let payment_source_account_id: String?
    /// Cross-currency source amount — expressed in `source_currency`. Only
    /// present when source account's currency differs from target. Routes
    /// the RPC call to the 10-arg overload.
    let source_amount: Decimal?
    let source_currency: String?
    /// Personal spending / repayment mark on a shared account (contract
    /// §B1). Encoded only when set, so every other write is unchanged.
    let personal_debt_user_id: String?

    init(
        id: String? = nil,
        user_id: String,
        account_id: String,
        amount: Decimal,
        amount_native: Decimal? = nil,
        currency: String?,
        foreign_amount: Decimal? = nil,
        foreign_currency: String? = nil,
        fx_rate: Decimal? = nil,
        type: String,
        date: String,
        description: String?,
        category_id: String?,
        merchant_name: String?,
        transfer_group_id: String? = nil,
        payment_source_account_id: String? = nil,
        source_amount: Decimal? = nil,
        source_currency: String? = nil,
        personal_debt_user_id: String? = nil
    ) {
        self.id = id
        self.user_id = user_id; self.account_id = account_id; self.amount = amount
        self.amount_native = amount_native ?? amount
        self.currency = currency
        self.foreign_amount = foreign_amount
        self.foreign_currency = foreign_currency?.uppercased()
        self.fx_rate = fx_rate
        self.type = type; self.date = date
        self.description = description; self.category_id = category_id
        self.merchant_name = merchant_name; self.transfer_group_id = transfer_group_id
        self.payment_source_account_id = payment_source_account_id
        self.source_amount = source_amount
        self.source_currency = source_currency
        self.personal_debt_user_id = personal_debt_user_id?.lowercased()
    }

    // `source_amount` / `source_currency` are client-only — they only exist
    // to route the RPC overload. Drop them from the direct-INSERT payload
    // so the `transactions` table doesn't reject unknown columns. They DO
    // round-trip through the offline queue on disk (gated by
    // `PersistenceManager.queuePersistenceKey`), otherwise a queued
    // cross-currency payment-source expense would replay through the wrong
    // RPC overload after an app restart.
    enum CodingKeys: String, CodingKey {
        case id, user_id, account_id, amount, currency, type, date, description
        case category_id, merchant_name, transfer_group_id
        case payment_source_account_id
        case amount_native, foreign_amount, foreign_currency, fx_rate
        case source_amount, source_currency
        case personal_debt_user_id
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(user_id, forKey: .user_id)
        try c.encode(account_id, forKey: .account_id)
        try c.encode(amount, forKey: .amount)
        try c.encode(amount_native, forKey: .amount_native)
        try c.encodeIfPresent(currency, forKey: .currency)
        try c.encodeIfPresent(foreign_amount, forKey: .foreign_amount)
        try c.encodeIfPresent(foreign_currency, forKey: .foreign_currency)
        try c.encodeIfPresent(fx_rate, forKey: .fx_rate)
        try c.encode(type, forKey: .type)
        try c.encode(date, forKey: .date)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(category_id, forKey: .category_id)
        try c.encodeIfPresent(merchant_name, forKey: .merchant_name)
        try c.encodeIfPresent(transfer_group_id, forKey: .transfer_group_id)
        try c.encodeIfPresent(payment_source_account_id, forKey: .payment_source_account_id)
        try c.encodeIfPresent(personal_debt_user_id, forKey: .personal_debt_user_id)
        if encoder.userInfo[PersistenceManager.queuePersistenceKey] as? Bool == true {
            try c.encodeIfPresent(source_amount, forKey: .source_amount)
            try c.encodeIfPresent(source_currency, forKey: .source_currency)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        user_id = try c.decode(String.self, forKey: .user_id)
        // A create queued by a build before 1.6.5 may have none: decode it
        // empty rather than fail the whole queue file — the server refuses
        // the row and the queue dead-letters it.
        account_id = try c.decodeIfPresent(String.self, forKey: .account_id) ?? ""
        amount = try c.decode(Decimal.self, forKey: .amount)
        amount_native = try c.decodeIfPresent(Decimal.self, forKey: .amount_native) ?? amount
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        foreign_amount = try c.decodeIfPresent(Decimal.self, forKey: .foreign_amount)
        foreign_currency = try c.decodeIfPresent(String.self, forKey: .foreign_currency)
        fx_rate = try c.decodeIfPresent(Decimal.self, forKey: .fx_rate)
        type = try c.decode(String.self, forKey: .type)
        date = try c.decode(String.self, forKey: .date)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        category_id = try c.decodeIfPresent(String.self, forKey: .category_id)
        merchant_name = try c.decodeIfPresent(String.self, forKey: .merchant_name)
        transfer_group_id = try c.decodeIfPresent(String.self, forKey: .transfer_group_id)
        payment_source_account_id = try c.decodeIfPresent(String.self, forKey: .payment_source_account_id)
        source_amount = try c.decodeIfPresent(Decimal.self, forKey: .source_amount)
        source_currency = try c.decodeIfPresent(String.self, forKey: .source_currency)
        personal_debt_user_id = try c.decodeIfPresent(String.self, forKey: .personal_debt_user_id)
    }

    /// Copy with a client-generated id when none is set yet.
    func withClientId(_ newId: String = UUID().uuidString.lowercased()) -> CreateTransactionInput {
        guard id == nil else { return self }
        return CreateTransactionInput(
            id: newId,
            user_id: user_id, account_id: account_id,
            amount: amount, amount_native: amount_native,
            currency: currency,
            foreign_amount: foreign_amount, foreign_currency: foreign_currency,
            fx_rate: fx_rate,
            type: type, date: date,
            description: description, category_id: category_id,
            merchant_name: merchant_name, transfer_group_id: transfer_group_id,
            payment_source_account_id: payment_source_account_id,
            source_amount: source_amount, source_currency: source_currency,
            personal_debt_user_id: personal_debt_user_id
        )
    }

    /// Coalescing merge: fold a queued update into this queued create so a
    /// single INSERT replays with the final field values. Mirrors the server
    /// semantics of `UpdateTransactionInput` — patch non-nil fields, except
    /// `replaceCurrencyFields` which overwrites the whole currency block
    /// verbatim (nil clears).
    func applying(_ u: UpdateTransactionInput) -> CreateTransactionInput {
        CreateTransactionInput(
            id: id,
            user_id: user_id,
            account_id: u.account_id ?? account_id,
            amount: u.amount ?? amount,
            amount_native: u.amount_native ?? (u.replaceCurrencyFields ? (u.amount ?? amount) : amount_native),
            currency: u.currency ?? currency,
            foreign_amount: u.replaceCurrencyFields ? u.foreign_amount : (u.foreign_amount ?? foreign_amount),
            foreign_currency: u.replaceCurrencyFields ? u.foreign_currency : (u.foreign_currency ?? foreign_currency),
            fx_rate: u.replaceCurrencyFields ? u.fx_rate : (u.fx_rate ?? fx_rate),
            type: u.type ?? type,
            date: u.date ?? date,
            description: u.description ?? description,
            category_id: u.category_id ?? category_id,
            merchant_name: u.merchant_name ?? merchant_name,
            transfer_group_id: transfer_group_id,
            payment_source_account_id: payment_source_account_id,
            source_amount: u.source_amount ?? source_amount,
            source_currency: u.source_currency ?? source_currency,
            personal_debt_user_id: u.updatesPersonalDebt ? u.personal_debt_user_id : personal_debt_user_id
        )
    }
}

struct UpdateTransactionInput: Codable, Sendable {
    let amount: Decimal?
    /// ADR-001 canonical amount. If nil and `replaceCurrencyFields` is
    /// false, the server keeps the prior value. If `replaceCurrencyFields`
    /// is true, nil is sent as JSON null and the column is overwritten.
    let amount_native: Decimal?
    let currency: String?
    let foreign_amount: Decimal?
    let foreign_currency: String?
    let fx_rate: Decimal?
    let type: String?
    let date: String?
    let description: String?
    let category_id: String?
    let merchant_name: String?
    let account_id: String?
    /// Internal, not encoded — tells the repo whether to call the auto-transfer RPC.
    let useAutoTransferUpdate: Bool
    /// Cross-currency edit: source-account amount in source currency.
    /// When non-nil, routes to the 11-arg `update_expense_with_auto_transfer`
    /// overload so the transfer-out leg gets refreshed in its own currency.
    /// Same-currency edits leave both nil and use the 9-arg overload.
    let source_amount: Decimal?
    let source_currency: String?
    /// When true, the encoder emits ALL multi-currency columns
    /// (amount, amount_native, currency, foreign_amount, foreign_currency,
    /// fx_rate) even when nil — JSON null instead of dropping the key.
    /// This is required when the user changes the entry currency in the
    /// form: switching from a foreign-currency entry back to the account
    /// currency must NULL out foreign_amount/foreign_currency/fx_rate, not
    /// leave them as their previous values. Default false preserves the
    /// "patch only what's set" behaviour for callers that touch a single
    /// field (e.g. updating just the description).
    let replaceCurrencyFields: Bool
    /// Personal mark (contract §B3). Sent only when `updatesPersonalDebt`:
    /// then nil is a JSON null that clears the mark; otherwise the column
    /// is left alone (every pre-1.6 edit path).
    let personal_debt_user_id: String?
    let updatesPersonalDebt: Bool

    init(
        amount: Decimal? = nil,
        amount_native: Decimal? = nil,
        currency: String? = nil,
        foreign_amount: Decimal? = nil,
        foreign_currency: String? = nil,
        fx_rate: Decimal? = nil,
        type: String? = nil,
        date: String? = nil,
        description: String? = nil,
        category_id: String? = nil,
        merchant_name: String? = nil,
        account_id: String? = nil,
        useAutoTransferUpdate: Bool = false,
        replaceCurrencyFields: Bool = false,
        source_amount: Decimal? = nil,
        source_currency: String? = nil,
        personal_debt_user_id: String? = nil,
        updatesPersonalDebt: Bool = false
    ) {
        self.amount = amount
        self.amount_native = amount_native
        self.currency = currency
        self.foreign_amount = foreign_amount
        self.foreign_currency = foreign_currency?.uppercased()
        self.fx_rate = fx_rate
        self.type = type
        self.date = date; self.description = description
        self.category_id = category_id; self.merchant_name = merchant_name
        self.account_id = account_id
        self.useAutoTransferUpdate = useAutoTransferUpdate
        self.replaceCurrencyFields = replaceCurrencyFields
        self.source_amount = source_amount
        self.source_currency = source_currency?.uppercased()
        self.personal_debt_user_id = personal_debt_user_id?.lowercased()
        self.updatesPersonalDebt = updatesPersonalDebt
    }

    /// Every field of a create, as an UPDATE of the row it created (Y4):
    /// replays offline edits that were folded into a create whose INSERT
    /// had already committed. Same routing as the create (auto-transfer
    /// RPC for a payment-source expense), currency block written verbatim.
    init(replaying create: CreateTransactionInput) {
        self.init(
            amount: create.amount,
            amount_native: create.amount_native,
            currency: create.currency,
            foreign_amount: create.foreign_amount,
            foreign_currency: create.foreign_currency,
            fx_rate: create.fx_rate,
            type: create.type,
            date: create.date,
            description: create.description,
            category_id: create.category_id,
            merchant_name: create.merchant_name,
            account_id: create.account_id,
            useAutoTransferUpdate: create.routesToAutoTransferRPC,
            replaceCurrencyFields: true,
            source_amount: create.source_amount,
            source_currency: create.source_currency,
            // Only a set mark is replayed: an unmarked create never sends
            // the 1.6 column (a pre-1.6 server would reject the key).
            personal_debt_user_id: create.personal_debt_user_id,
            updatesPersonalDebt: create.personal_debt_user_id != nil
        )
    }

    // Keep `useAutoTransferUpdate` and `replaceCurrencyFields` out of the
    // NETWORK payload — they're client-only routing flags. They DO persist
    // to disk for the offline queue (gated by queuePersistenceKey): without
    // them a queued auto-transfer edit that survives an app restart would
    // replay as a plain UPDATE and desync the transfer legs.
    enum CodingKeys: String, CodingKey {
        case amount, currency, type, date, description, category_id, merchant_name, account_id
        case amount_native, foreign_amount, foreign_currency, fx_rate
        case use_auto_transfer_update, replace_currency_fields
        case source_amount, source_currency
        case personal_debt_user_id, updates_personal_debt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = try c.decodeIfPresent(Decimal.self, forKey: .amount)
        amount_native = try c.decodeIfPresent(Decimal.self, forKey: .amount_native)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        foreign_amount = try c.decodeIfPresent(Decimal.self, forKey: .foreign_amount)
        foreign_currency = try c.decodeIfPresent(String.self, forKey: .foreign_currency)
        fx_rate = try c.decodeIfPresent(Decimal.self, forKey: .fx_rate)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        category_id = try c.decodeIfPresent(String.self, forKey: .category_id)
        merchant_name = try c.decodeIfPresent(String.self, forKey: .merchant_name)
        account_id = try c.decodeIfPresent(String.self, forKey: .account_id)
        // Tolerant decode: legacy queue files (pre-offline-v2) lack these keys.
        useAutoTransferUpdate = try c.decodeIfPresent(Bool.self, forKey: .use_auto_transfer_update) ?? false
        replaceCurrencyFields = try c.decodeIfPresent(Bool.self, forKey: .replace_currency_fields) ?? false
        source_amount = try c.decodeIfPresent(Decimal.self, forKey: .source_amount)
        source_currency = try c.decodeIfPresent(String.self, forKey: .source_currency)
        personal_debt_user_id = try c.decodeIfPresent(String.self, forKey: .personal_debt_user_id)
        updatesPersonalDebt = try c.decodeIfPresent(Bool.self, forKey: .updates_personal_debt) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let forQueue = encoder.userInfo[PersistenceManager.queuePersistenceKey] as? Bool == true
        if forQueue {
            try c.encode(useAutoTransferUpdate, forKey: .use_auto_transfer_update)
            try c.encode(replaceCurrencyFields, forKey: .replace_currency_fields)
            try c.encodeIfPresent(source_amount, forKey: .source_amount)
            try c.encodeIfPresent(source_currency, forKey: .source_currency)
            if updatesPersonalDebt { try c.encode(true, forKey: .updates_personal_debt) }
        }
        // The auto-transfer RPC path sends the mark as its own PATCH
        // (`TransactionRepository.update`); the plain UPDATE carries it.
        if updatesPersonalDebt && (forQueue || !useAutoTransferUpdate) {
            try c.encode(personal_debt_user_id, forKey: .personal_debt_user_id)
        }
        if replaceCurrencyFields {
            // Always emit — nil → JSON null → DB column cleared.
            try c.encode(amount, forKey: .amount)
            try c.encode(amount_native, forKey: .amount_native)
            try c.encode(currency, forKey: .currency)
            try c.encode(foreign_amount, forKey: .foreign_amount)
            try c.encode(foreign_currency, forKey: .foreign_currency)
            try c.encode(fx_rate, forKey: .fx_rate)
        } else {
            try c.encodeIfPresent(amount, forKey: .amount)
            try c.encodeIfPresent(amount_native, forKey: .amount_native)
            try c.encodeIfPresent(currency, forKey: .currency)
            try c.encodeIfPresent(foreign_amount, forKey: .foreign_amount)
            try c.encodeIfPresent(foreign_currency, forKey: .foreign_currency)
            try c.encodeIfPresent(fx_rate, forKey: .fx_rate)
        }
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(category_id, forKey: .category_id)
        try c.encodeIfPresent(merchant_name, forKey: .merchant_name)
        try c.encodeIfPresent(account_id, forKey: .account_id)
    }
}

/// Body of the personal-mark PATCH: always emits the key (null clears).
struct PersonalDebtPatch: Encodable, Sendable {
    let personal_debt_user_id: String?

    enum CodingKeys: String, CodingKey { case personal_debt_user_id }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(personal_debt_user_id, forKey: .personal_debt_user_id)
    }
}
