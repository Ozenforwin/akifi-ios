import Foundation

/// What the database does by itself: the production triggers and checks
/// that a single person's data can meet, as of 2026-12-11. (Those about
/// other members of a shared account have no counterpart here — on the
/// phone an account has one owner.)
enum LocalFinanceRules {
    typealias Tx = LocalFinanceTransaction

    // MARK: Before

    static func beforeInsert(_ table: String, _ row: inout LocalRow, in tx: inout Tx) throws {
        switch table {
        case "transactions":
            if (row["amount_native"] ?? .null).isNull { row["amount_native"] = row["amount"] }
            guard !(row["account_id"] ?? .null).isNull else {
                throw LocalFinanceError.notNull("account_id", table)
            }
        case "subscriptions":
            // `subscriptions_sync_is_active`.
            let status = row["status"]?.text
            if let status, status != "active" {
                row["is_active"] = .bool(false)
            } else if row["is_active"]?.flag == false {
                row["status"] = .string("cancelled")
            }
            if (row["next_payment_date"] ?? .null).isNull { row["next_payment_date"] = nextPayment(row, tx) }
        case "budgets":
            normalizeBudget(&row, old: nil, tx)
        case "debts":
            try checkDebt(&row, tx)
        default:
            break
        }
        try checkDebtLinks(table, row, tx)
    }

    static func beforeUpdate(_ table: String, old: LocalRow, _ row: inout LocalRow, in tx: inout Tx) throws {
        func changed(_ column: String) -> Bool { row[column] != old[column] }
        switch table {
        case "transactions":
            // `transactions_fill_amount_native`: an old client that moves
            // only `amount` still moves what the balance reads.
            if (row["amount_native"] ?? .null).isNull {
                row["amount_native"] = row["amount"]
            } else if (row["foreign_amount"] ?? .null).isNull, !changed("amount_native"),
                      changed("amount") || changed("account_id")
                        || row["currency"]?.text?.uppercased() != old["currency"]?.text?.uppercased() {
                row["amount_native"] = row["amount"]
            }
            if (row["account_id"] ?? .null).isNull, !(old["account_id"] ?? .null).isNull {
                throw LocalFinanceError.notNull("account_id", table)
            }
        case "accounts":
            if row["currency"]?.text?.lowercased() != old["currency"]?.text?.lowercased(),
               !tx.rows("transactions", where: "account_id", is: old["id"]?.text).isEmpty {
                throw LocalFinanceError.check("Account currency cannot change once the account has transactions")
            }
            if changed("account_type"), old["account_type"]?.text == "debt" || row["account_type"]?.text == "debt" {
                throw LocalFinanceError.forbidden("debt_account_type_fixed: an account cannot become or stop being a debt account")
            }
        case "subscriptions":
            if changed("status") {
                row["is_active"] = .bool(row["status"]?.text == "active")
            } else if changed("is_active") {
                row["status"] = .string(row["is_active"]?.flag == true ? "active" : "cancelled")
            }
            if (row["next_payment_date"] ?? .null).isNull
                || ((changed("start_date") || changed("billing_period")) && !changed("next_payment_date")) {
                row["next_payment_date"] = nextPayment(row, tx)
            }
        case "budgets":
            normalizeBudget(&row, old: old, tx)
        case "debts":
            if changed("account_id") || changed("user_id") {
                throw LocalFinanceError.forbidden("debt_owner_immutable")
            }
            try checkDebt(&row, tx)
        case "account_members":
            if changed("account_id") || changed("user_id") { throw LocalFinanceError.forbidden("membership is fixed") }
        default:
            break
        }
        try checkDebtLinks(table, row, tx)
        if touched.contains(table), row != old { row["updated_at"] = .string(tx.nowText) }
    }

    /// Tables with an `updated_at` trigger.
    private static let touched: Set<String> = [
        "assets", "budgets", "debts", "deposits", "investment_holdings", "liabilities",
        "savings_challenges", "savings_goals", "subscriptions", "user_account_defaults"
    ]

    private static func normalizeBudget(_ row: inout LocalRow, old: LocalRow?, _ tx: Tx) {
        func distinct(_ value: LocalValue?) -> [LocalValue] {
            var seen: Set<String> = []
            return (value?.items ?? []).filter { seen.insert($0.text ?? "").inserted }
        }
        row["category_ids"] = .array(distinct(row["category_ids"]))
        let accounts = distinct(row["account_ids"])
        row["account_ids"] = accounts.isEmpty ? .null : .array(accounts)
        let currency = row["currency"]?.text?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        row["currency"] = currency.isEmpty ? (old?["currency"] ?? .string(tx.baseCurrency)) : .string(currency)
    }

    private static func checkDebt(_ row: inout LocalRow, _ tx: Tx) throws {
        guard let id = row["account_id"]?.text, let account = tx.row("accounts", id: id),
              account["account_type"]?.text == "debt" else {
            throw LocalFinanceError.check("debt_account_required")
        }
        row["counterparty_name"] = .optional(row["counterparty_name"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A budget or a subscription never points at a debt.
    private static func checkDebtLinks(_ table: String, _ row: LocalRow, _ tx: Tx) throws {
        let ids: [String]
        switch table {
        case "budgets": ids = (row["account_ids"]?.items ?? []).compactMap(\.text)
        case "subscriptions": ids = [row["account_id"]?.text].compactMap { $0 }
        default: return
        }
        for id in ids where tx.row("accounts", id: id)?["account_type"]?.text == "debt" {
            throw LocalFinanceError.check("debt_account_not_linkable")
        }
    }

    /// `calculate_next_subscription_payment`: the first charge of the
    /// schedule that is not in the past.
    private static func nextPayment(_ row: LocalRow, _ tx: Tx) -> LocalValue {
        let calendar = AppDateFormatters.localCalendar
        guard let start = SubscriptionDateEngine.parseDbDate(row["start_date"]?.text),
              let today = SubscriptionDateEngine.parseDbDate(tx.today),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return .null }
        let period = BillingPeriod(rawValue: row["billing_period"]?.text ?? "") ?? .monthly
        return .string(SubscriptionDateEngine.formatDbDate(
            SubscriptionDateEngine.firstChargeDate(after: yesterday, anchor: start, period: period)
        ))
    }

    // MARK: After

    static func afterInsert(_ table: String, _ row: LocalRow, in tx: inout Tx) throws {
        switch table {
        case "accounts":
            // `handle_new_account`: the first account is the primary one —
            // a debt never is.
            let hasPrimary = tx.rows("account_members").contains { $0["is_primary"]?.flag == true }
            try tx.insert("account_members", [
                "account_id": row["id"] ?? .null, "user_id": row["user_id"] ?? .null, "role": .string("owner"),
                "is_primary": .bool(!hasPrimary && row["account_type"]?.text != "debt")
            ])
        case "budgets":
            try tx.insert("budget_members", [
                "budget_id": row["id"] ?? .null, "user_id": row["user_id"] ?? .null, "role": .string("owner")
            ])
        case "investment_holdings":
            try recomputeAsset(row["asset_id"]?.text, in: &tx)
        case "savings_contributions":
            try recomputeGoal(row["goal_id"]?.text, in: &tx)
        default:
            break
        }
    }

    static func afterUpdate(_ table: String, old: LocalRow, _ row: LocalRow, in tx: inout Tx) throws {
        guard table == "investment_holdings" else { return }
        try recomputeAsset(row["asset_id"]?.text, in: &tx)
        if old["asset_id"] != row["asset_id"] { try recomputeAsset(old["asset_id"]?.text, in: &tx) }
    }

    static func afterDelete(_ table: String, _ row: LocalRow, in tx: inout Tx) throws {
        switch table {
        case "investment_holdings": try recomputeAsset(row["asset_id"]?.text, in: &tx)
        case "savings_contributions": try recomputeGoal(row["goal_id"]?.text, in: &tx)
        default: break
        }
    }

    /// `recompute_asset_value_on_holding_change`.
    private static func recomputeAsset(_ id: String?, in tx: inout Tx) throws {
        guard let id, let asset = tx.row("assets", id: id),
              ["investment", "crypto"].contains(asset["category"]?.text ?? "") else { return }
        let value = tx.rows("investment_holdings", where: "asset_id", is: id).reduce(Decimal(0)) {
            $0 + ($1["quantity"]?.decimal ?? 0) * ($1["last_price"]?.decimal ?? 0)
        }
        try tx.update("assets", key: id, ["current_value": .decimal(value * 100)])
    }

    /// `fn_update_savings_goal_amount`.
    private static func recomputeGoal(_ id: String?, in tx: inout Tx) throws {
        guard let id, let goal = tx.row("savings_goals", id: id) else { return }
        let amount = tx.rows("savings_contributions", where: "goal_id", is: id).reduce(Decimal(0)) {
            $0 + ($1["amount"]?.decimal ?? 0)
        }
        var patch: LocalRow = ["current_amount": .decimal(amount)]
        let reached = amount >= (goal["target_amount"]?.decimal ?? 0)
        if reached, goal["status"]?.text == "active" {
            patch["status"] = .string("completed")
            patch["completed_at"] = .string(tx.nowText)
        } else if !reached, goal["status"]?.text == "completed" {
            patch["status"] = .string("active")
            patch["completed_at"] = .null
        }
        try tx.update("savings_goals", key: id, patch)
    }

    // MARK: Checks

    /// The server's CHECK constraints. Kept here so that a row the phone
    /// accepted is a row the server will accept when the data moves there.
    static func check(_ table: String, _ row: LocalRow) throws {
        for (column, allowed) in choices[table] ?? [:] {
            guard let value = row[column]?.text else { continue }
            if !allowed.contains(value) { throw LocalFinanceError.check("\(table).\(column): \(value)") }
        }
        for column in positive[table] ?? [] {
            if let value = row[column]?.decimal, value <= 0 { throw LocalFinanceError.check("\(table).\(column) must be positive") }
        }
        for column in notNegative[table] ?? [] {
            if let value = row[column]?.decimal, value < 0 { throw LocalFinanceError.check("\(table).\(column) must not be negative") }
        }
        func blank(_ column: String) -> Bool {
            (row[column]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        switch table {
        case "budgets":
            if row["category_ids"]?.items?.isEmpty ?? true { throw LocalFinanceError.check("a budget needs a category") }
            if row["period_type"]?.text == "custom" {
                guard let from = row["custom_start_date"]?.text, let to = row["custom_end_date"]?.text, from <= to else {
                    throw LocalFinanceError.check("a custom budget needs its dates")
                }
            }
        case "categories":
            let isPersonal = row["scope"]?.text != "account"
            if isPersonal != (row["account_id"] ?? .null).isNull { throw LocalFinanceError.check("categories_scope") }
        case "debts":
            if blank("counterparty_name") { throw LocalFinanceError.check("debts_name") }
            if row["remind"]?.flag == true, (row["due_date"] ?? .null).isNull { throw LocalFinanceError.check("debts_remind") }
        case "subscriptions":
            if blank("service_name") { throw LocalFinanceError.check("subscriptions_name") }
        default:
            break
        }
    }

    private static let choices: [String: [String: Set<String>]] = [
        "accounts": ["account_type": ["checking", "savings", "cash", "deposit", "investment", "debt"]],
        "account_members": ["role": ["owner", "editor", "viewer"]],
        "assets": ["category": ["real_estate", "vehicle", "crypto", "investment", "collectible", "cash", "other"]],
        "budgets": [
            "period_type": ["monthly", "weekly", "quarterly", "yearly", "custom"],
            "budget_type": ["hard", "soft", "goal"]
        ],
        "categories": ["scope": ["personal", "account"], "type": ["income", "expense"]],
        "deposits": [
            "compound_frequency": ["daily", "monthly", "quarterly", "yearly", "simple"],
            "status": ["active", "matured", "closed_early"]
        ],
        "financial_notes": [
            "note_type": ["transaction", "reflection", "freeform"],
            "mood": ["great", "good", "neutral", "worried", "stressed"]
        ],
        "investment_holdings": ["kind": ["stock", "etf", "bond", "crypto", "metal", "fund", "other"]],
        "liabilities": ["category": ["mortgage", "loan", "credit_card", "personal_debt", "other"]],
        "savings_challenges": [
            "type": ["no_cafe", "round_up", "weekly_amount", "category_limit"],
            "status": ["active", "completed", "abandoned"]
        ],
        "savings_contributions": ["type": ["contribution", "withdrawal", "interest"]],
        "savings_goals": [
            "interest_type": ["annual", "monthly"],
            "status": ["active", "completed", "paused", "archived"]
        ],
        "subscriptions": [
            "status": ["active", "paused", "cancelled"],
            "billing_period": ["weekly", "monthly", "quarterly", "yearly"]
        ],
        "transactions": ["type": ["income", "expense", "transfer"]]
    ]

    private static let positive: [String: [String]] = [
        "budgets": ["amount"], "deposit_contributions": ["amount"],
        "savings_goals": ["target_amount"], "subscriptions": ["amount"], "savings_challenges": ["duration_days"]
    ]

    private static let notNegative: [String: [String]] = [
        "account_members": ["split_weight"], "deposits": ["interest_rate", "early_close_penalty_rate"],
        "investment_holdings": ["quantity", "cost_basis", "last_price"], "subscription_payments": ["amount"],
        "savings_goals": ["interest_rate"], "subscriptions": ["reminder_days"]
    ]
}
