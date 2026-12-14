import Foundation

/// Subscription charges for finances kept on the phone — what
/// `check-subscriptions` does every morning on the server. Nobody runs the
/// app at night, so the charges that came due are posted when it opens,
/// each on its own date.
enum LocalSubscriptionCharges {
    /// How far back a missed charge is still posted (the server's window).
    static let catchUpDays = 45

    /// Posts what is due. A charge and the move of its date are one change:
    /// it can't be posted twice. Returns how many were posted.
    @discardableResult
    static func post(in tx: inout LocalFinanceTransaction, rates: [String: Double]) throws -> Int {
        guard let today = SubscriptionDateEngine.parseDbDate(tx.today) else { return 0 }
        var posted = 0
        for row in tx.rows("subscriptions") where row["is_active"]?.flag == true {
            guard let id = row["id"]?.text, let plan = plan(row, today: today) else { continue }
            var patch: LocalRow = [:]
            if plan.next != row["next_payment_date"]?.text { patch["next_payment_date"] = .string(plan.next) }
            // A billing day at the end of a month would be lost the first
            // time a short month clamps it (31.01 → 28.02 → 28.03).
            if let anchor = plan.lostAnchor { patch["start_date"] = .string(anchor) }
            var failed = false
            for day in plan.due {
                switch try charge(row, id: id, on: day, rates: rates, in: &tx) {
                case .posted:
                    posted += 1
                    patch["last_payment_date"] = .string(day + "T00:00:00+00:00")
                case .noAccount:
                    break
                case .noRate:
                    // Try again when there are rates; nothing is guessed.
                    failed = true
                }
                if failed {
                    patch["next_payment_date"] = .string(day)
                    break
                }
            }
            if !patch.isEmpty { try tx.update("subscriptions", key: id, patch) }
        }
        return posted
    }

    struct Plan: Equatable {
        var due: [String]
        var next: String
        var lostAnchor: String?
    }

    /// `planCatchUp`.
    static func plan(_ row: LocalRow, today: Date) -> Plan? {
        guard let storedText = row["next_payment_date"]?.text,
              let stored = SubscriptionDateEngine.parseDbDate(storedText) else { return nil }
        let period = BillingPeriod(rawValue: row["billing_period"]?.text ?? "") ?? .monthly
        let start = SubscriptionDateEngine.parseDbDate(row["start_date"]?.text)
        let anchorsOnStart = start.map { SubscriptionDateEngine.isOnSchedule(stored, anchor: $0, period: period) } ?? false
        let anchor = anchorsOnStart ? (start ?? stored) : stored

        var due: [String] = []
        var cursor = stored
        for _ in 0..<1200 where cursor <= today {
            if SubscriptionDateEngine.daysBetween(cursor, today) <= catchUpDays {
                due.append(SubscriptionDateEngine.formatDbDate(cursor))
            }
            cursor = SubscriptionDateEngine.firstChargeDate(after: cursor, anchor: anchor, period: period)
        }
        let day = Int(storedText.suffix(2)) ?? 0
        return Plan(
            due: due, next: SubscriptionDateEngine.formatDbDate(cursor),
            lostAnchor: !anchorsOnStart && day >= 29 ? storedText : nil
        )
    }

    private enum Outcome { case posted, noAccount, noRate }

    private static func charge(
        _ row: LocalRow, id: String, on day: String, rates: [String: Double], in tx: inout LocalFinanceTransaction
    ) throws -> Outcome {
        guard let accountId = row["account_id"]?.text, let account = tx.row("accounts", id: accountId),
              let amount = row["amount"]?.decimal else { return .noAccount }
        let from = (row["currency"]?.text ?? "RUB").uppercased()
        let to = (account["currency"]?.text ?? "RUB").uppercased()
        guard let charged = try? TransactionMath.convertForStorage(amount, from: from, to: to, rates: rates), charged > 0 else {
            return .noRate
        }
        var expense: LocalRow = [
            "account_id": .string(accountId), "category_id": .string(try category(for: row, in: &tx)),
            "type": .string("expense"), "amount": .decimal(charged), "amount_native": .decimal(charged),
            "currency": .string(to), "date": .string(day),
            "description": .string("Подписка: \(row["service_name"]?.text ?? "")")
        ]
        if from != to {
            expense["foreign_amount"] = .decimal(amount)
            expense["foreign_currency"] = .string(from)
            expense["fx_rate"] = .decimal(charged / amount)
        }
        try tx.insert("transactions", expense)
        try tx.insert("subscription_payments", [
            "subscription_id": .string(id), "amount": .decimal(charged),
            "currency": .string(to), "payment_date": .string(day)
        ])
        return .posted
    }

    /// The subscription's own category, else «Подписки», else «Другое» —
    /// made when there is neither.
    private static func category(for row: LocalRow, in tx: inout LocalFinanceTransaction) throws -> String {
        let usable = tx.rows("categories").filter { $0["type"]?.text == "expense" && $0["is_active"]?.flag != false }
        if let own = row["category_id"]?.text, usable.contains(where: { $0["id"]?.text == own }) { return own }
        for name in [StarterCategories.subscriptionsName, "Подписки", StarterCategories.otherName, "Другое"] {
            if let match = usable.first(where: { $0["name"]?.text?.lowercased() == name.lowercased() }), let id = match["id"]?.text { return id }
        }
        let made = try tx.insert("categories", [
            "name": .string(StarterCategories.subscriptionsName), "type": .string("expense"),
            "icon": .string("🔁"), "color": .string("#F59E0B")
        ])
        return made["id"]?.text ?? ""
    }
}
