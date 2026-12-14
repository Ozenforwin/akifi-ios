import Foundation

/// The database functions the app calls, for data that lives on the phone.
enum LocalFinanceFunctions {
    typealias Tx = LocalFinanceTransaction

    /// nil = the function returns nothing.
    static func call(_ name: String, _ arguments: LocalRow, in tx: inout Tx) throws -> LocalValue? {
        func argument(_ name: String) -> LocalValue { arguments[name] ?? .null }
        switch name {
        case "set_my_account_order":
            try setAccountOrder((argument("p_account_ids").items ?? []).compactMap { $0.text?.lowercased() }, in: &tx)
            return nil
        case "set_my_primary_account":
            try setPrimaryAccount(argument("p_account_id").text?.lowercased(), in: &tx)
            return nil
        case "create_debt":
            return .string(try createDebt(arguments, in: &tx))
        case "debts_summary":
            return debtsSummary(tx)
        case "create_expense_with_auto_transfer":
            return .string(try createExpense(arguments, in: &tx))
        case "update_expense_with_auto_transfer":
            try updateExpense(arguments, in: &tx)
            return nil
        case "delete_expense_with_auto_transfer":
            try deleteExpense(argument("p_expense_id").text?.lowercased(), in: &tx)
            return nil
        case "get_budget_member_expenses":
            // Partners' spending: on the phone there are none.
            return .array([])
        default:
            throw LocalFinanceError.unsupported(name)
        }
    }

    // MARK: Accounts

    private static func setAccountOrder(_ ids: [String], in tx: inout Tx) throws {
        guard (1...1000).contains(ids.count) else { throw LocalFinanceError.invalid("account_order_invalid") }
        for member in tx.rows("account_members") {
            guard let key = member["id"]?.text, let account = member["account_id"]?.text,
                  let position = ids.firstIndex(of: account) else { continue }
            try tx.update("account_members", key: key, ["sort_order": .number(String(position + 1))])
        }
    }

    private static func setPrimaryAccount(_ id: String?, in tx: inout Tx) throws {
        guard let id, tx.row("accounts", id: id) != nil else { throw LocalFinanceError.forbidden("Access denied") }
        for member in tx.rows("account_members") {
            guard let key = member["id"]?.text else { continue }
            try tx.update("account_members", key: key, ["is_primary": .bool(member["account_id"]?.text == id)])
        }
    }

    // MARK: Debts

    private static func createDebt(_ arguments: LocalRow, in tx: inout Tx) throws -> String {
        func text(_ name: String) -> String? {
            let value = arguments[name]?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        guard let currency = text("p_currency")?.lowercased(), currency.count == 3 else { throw LocalFinanceError.invalid("p_currency") }
        guard let person = text("p_counterparty_name") else { throw LocalFinanceError.invalid("p_counterparty_name") }
        let account = try tx.insert("accounts", [
            "id": .string(text("p_account_id")?.lowercased() ?? UUID().uuidString.lowercased()),
            "name": .string(text("p_name") ?? person), "icon": .string(text("p_icon") ?? "person.crop.circle"),
            "color": .string(text("p_color") ?? "#F59E0B"), "initial_balance": .number("0"),
            "currency": .string(currency), "account_type": .string("debt")
        ])
        try tx.insert("debts", [
            "account_id": account["id"] ?? .null, "counterparty_name": .string(person),
            "counterparty_contact": .optional(text("p_counterparty_contact")), "due_date": arguments["p_due_date"] ?? .null,
            "remind": .bool(arguments["p_remind"]?.flag ?? false), "note": .optional(text("p_note"))
        ])
        return account["id"]?.text ?? ""
    }

    private static func debtsSummary(_ tx: Tx) -> LocalValue {
        struct Item { var fields: LocalRow; var closed: Bool; var due: String?; var created: String; var id: String; var balance: Decimal; var currency: String }
        let items = tx.rows("accounts").filter { $0["account_type"]?.text == "debt" }.map { account -> Item in
            let id = account["id"]?.text ?? ""
            let movements = tx.rows("transactions", where: "account_id", is: id)
            var balance = (account["initial_balance"]?.decimal ?? 0) * 100
            for row in movements {
                let amount = cents(row["amount_native"]?.decimal ?? 0)
                switch row["type"]?.text {
                case "income": balance += amount
                case "expense": balance -= amount
                default: break
                }
            }
            let details = tx.row("debts", id: id)
            let due = details?["due_date"]?.text
            let closedAt = details?["closed_at"] ?? .null
            let currency = (account["currency"]?.text ?? "").uppercased()
            return Item(fields: [
                "account_id": .string(id), "name": account["name"] ?? .null, "icon": account["icon"] ?? .null,
                "color": account["color"] ?? .null, "currency": .string(currency), "balance": .decimal(balance),
                "direction": .string(balance > 0 ? "owed_to_me" : balance < 0 ? "i_owe" : "settled"),
                "counterparty_name": details?["counterparty_name"] ?? account["name"] ?? .null,
                "counterparty_contact": details?["counterparty_contact"] ?? .null, "due_date": .optional(due),
                "remind": details?["remind"] ?? .bool(false), "note": details?["note"] ?? .null, "closed_at": closedAt,
                "is_closed": .bool(!closedAt.isNull),
                "is_overdue": .bool(closedAt.isNull && balance != 0 && due.map { $0 < tx.today } ?? false),
                "has_details": .bool(details != nil), "tx_count": .number(String(movements.count)),
                "last_movement_at": .optional(movements.compactMap { $0["date"]?.text }.max()),
                "created_at": account["created_at"] ?? .null
            ], closed: !closedAt.isNull, due: due, created: account["created_at"]?.text ?? "", id: id, balance: balance, currency: currency)
        }.sorted { a, b in
            if a.closed != b.closed { return !a.closed }
            if a.due != b.due { return (a.due ?? "~") < (b.due ?? "~") }
            return (a.created, a.id) < (b.created, b.id)
        }
        let open = Dictionary(grouping: items.filter { !$0.closed }, by: \.currency)
        let totals = open.keys.sorted().map { currency -> LocalValue in
            let balances = open[currency, default: []].map(\.balance)
            return .object([
                "currency": .string(currency), "open_count": .number(String(balances.count)),
                "owed_to_me": .decimal(balances.filter { $0 > 0 }.reduce(0, +)),
                "i_owe": .decimal(-balances.filter { $0 < 0 }.reduce(0, +))
            ])
        }
        return .object([
            "version": .number("1"), "today": .string(tx.today),
            "debts": .array(items.map { .object($0.fields) }), "totals": .array(totals)
        ])
    }

    private static func cents(_ amount: Decimal) -> Decimal {
        var value = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return rounded
    }

    // MARK: An expense paid from another account

    private static func transferDescription(_ description: LocalValue?) -> LocalValue {
        let text = description?.text ?? ""
        return .string("Авто-перевод: " + (text.isEmpty ? "расход" : text))
    }

    private static func createExpense(_ arguments: LocalRow, in tx: inout Tx) throws -> String {
        func argument(_ name: String) -> LocalValue { arguments[name] ?? .null }
        let account = argument("p_account_id"), source = argument("p_payment_source_account_id")
        let isPlain = source.isNull || source.text?.lowercased() == account.text?.lowercased()
        let group = isPlain ? LocalValue.null : .string(UUID().uuidString.lowercased())
        var expense: LocalRow = [
            "account_id": account, "category_id": argument("p_category_id"),
            "amount": argument("p_amount"), "amount_native": argument("p_amount"), "currency": argument("p_currency"),
            "foreign_amount": argument("p_foreign_amount"), "foreign_currency": argument("p_foreign_currency"),
            "fx_rate": argument("p_fx_rate"), "date": argument("p_date"), "description": argument("p_description"),
            "merchant_name": argument("p_merchant_name"), "type": .string("expense")
        ]
        if !argument("p_id").isNull { expense["id"] = argument("p_id") }
        if !isPlain {
            expense["payment_source_account_id"] = source
            expense["auto_transfer_group_id"] = group
        }
        let saved = try tx.insert("transactions", expense)
        if !isPlain {
            func leg(_ type: String, account: LocalValue, amount: LocalValue, currency: LocalValue) throws {
                try tx.insert("transactions", [
                    "account_id": account, "amount": amount, "amount_native": amount, "currency": currency,
                    "date": argument("p_date"), "description": transferDescription(arguments["p_description"]),
                    "type": .string(type), "transfer_group_id": group, "auto_transfer_group_id": group
                ])
            }
            func either(_ a: String, _ b: String) -> LocalValue { argument(a).isNull ? argument(b) : argument(a) }
            try leg("expense", account: source, amount: either("p_source_amount", "p_amount"), currency: either("p_source_currency", "p_currency"))
            try leg("income", account: account, amount: argument("p_amount"), currency: argument("p_currency"))
        }
        return saved["id"]?.text ?? ""
    }

    private static func updateExpense(_ arguments: LocalRow, in tx: inout Tx) throws {
        func argument(_ name: String) -> LocalValue { arguments[name] ?? .null }
        guard let id = argument("p_expense_id").text?.lowercased(), let main = tx.row("transactions", id: id) else {
            throw LocalFinanceError(status: 404, code: "P0002", message: "Expense not found")
        }
        guard (main["transfer_group_id"] ?? .null).isNull else {
            throw LocalFinanceError.invalid("Pass the main expense of the auto-transfer, not a transfer leg")
        }
        let amount = argument("p_amount")
        // The short overloads keep the foreign side of the row.
        func foreign(_ name: String, _ column: String) -> LocalValue { arguments[name] ?? main[column] ?? .null }
        try tx.update("transactions", key: id, [
            "amount": amount, "amount_native": amount,
            "foreign_amount": foreign("p_foreign_amount", "foreign_amount"),
            "foreign_currency": foreign("p_foreign_currency", "foreign_currency"),
            "fx_rate": foreign("p_fx_rate", "fx_rate"), "category_id": argument("p_category_id"),
            "date": argument("p_date"), "description": argument("p_description"), "merchant_name": argument("p_merchant_name")
        ])
        guard let group = main["auto_transfer_group_id"]?.text else { return }
        let description = transferDescription(arguments["p_description"])
        func currency(_ row: LocalRow) -> String? {
            row["account_id"]?.text.flatMap { tx.row("accounts", id: $0) }?["currency"]?.text?.lowercased()
        }
        for leg in tx.rows("transactions", where: "transfer_group_id", is: group) {
            guard let key = leg["id"]?.text, key != id else { continue }
            var patch: LocalRow = ["date": argument("p_date"), "description": description]
            if leg["type"]?.text == "income" {
                patch["amount"] = amount
                patch["amount_native"] = amount
            } else {
                let out: LocalValue
                if !argument("p_source_amount").isNull {
                    out = argument("p_source_amount")
                    if !argument("p_source_currency").isNull { patch["currency"] = argument("p_source_currency") }
                } else if currency(leg) == currency(main) {
                    out = amount
                } else if let was = main["amount_native"]?.decimal, was != 0,
                          let paid = leg["amount_native"]?.decimal, let new = amount.decimal {
                    out = .decimal(cents(paid * new / was) / 100)
                } else {
                    throw LocalFinanceError.invalid("Cross-currency auto-transfer needs p_source_amount")
                }
                patch["amount"] = out
                patch["amount_native"] = out
            }
            try tx.update("transactions", key: key, patch)
        }
    }

    private static func deleteExpense(_ id: String?, in tx: inout Tx) throws {
        guard let id, let row = tx.row("transactions", id: id) else { return }
        guard let group = row["auto_transfer_group_id"]?.text else {
            try tx.delete("transactions", key: id)
            return
        }
        for leg in tx.rows("transactions", where: "auto_transfer_group_id", is: group) {
            if let key = leg["id"]?.text { try tx.delete("transactions", key: key) }
        }
    }
}
