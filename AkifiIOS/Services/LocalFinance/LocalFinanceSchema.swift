import Foundation

/// The financial tables as they are in production (read from
/// `information_schema` on 2026-12-11): columns, defaults, primary keys,
/// foreign keys. The on-device store answers with the same rows Postgres
/// would. A column added by a later migration is not lost — the store keeps
/// what it doesn't know as it came — but add it here, so that it gets its
/// type and default.
enum LocalFinanceSchema {
    enum ColumnType: Sendable {
        case uuid, uuidArray, text, textArray, numeric, int, intArray, bool, date, timestamp, json
    }

    enum Default: Sendable {
        case newID, currentUser, now, value(LocalValue)
    }

    enum OnDelete: Sendable { case cascade, setNull }

    struct Column: Sendable {
        let name: String
        let type: ColumnType
        let required: Bool
        let fallback: Default?

        init(_ name: String, _ type: ColumnType, required: Bool = false, fallback: Default? = nil) {
            self.name = name
            self.type = type
            self.required = required
            self.fallback = fallback
        }
    }

    struct ForeignKey: Sendable {
        let column: String
        let table: String
        let onDelete: OnDelete

        init(_ column: String, _ table: String, _ onDelete: OnDelete) {
            self.column = column
            self.table = table
            self.onDelete = onDelete
        }
    }

    struct Table: Sendable {
        let name: String
        let primaryKey: [String]
        let unique: [[String]]
        let foreignKeys: [ForeignKey]
        let columns: [Column]
        let columnsByName: [String: Column]

        init(
            _ name: String, primaryKey: [String], unique: [[String]] = [],
            foreignKeys: [ForeignKey] = [], columns: [Column]
        ) {
            self.name = name
            self.primaryKey = primaryKey
            self.unique = unique
            self.foreignKeys = foreignKeys
            self.columns = columns
            columnsByName = Dictionary(uniqueKeysWithValues: columns.map { ($0.name, $0) })
        }

        /// The row's key in the store: its primary key.
        func key(of row: LocalRow) -> String {
            primaryKey.map { row[$0]?.text ?? "" }.joined(separator: "|")
        }
    }

    /// Parents before children: the order rows can be written in.
    static let order: [String] = all.map(\.name)

    static let byName: [String: Table] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    /// Who points at a table — what its delete cascades to.
    static let references: [String: [(table: String, key: ForeignKey)]] = {
        var result: [String: [(table: String, key: ForeignKey)]] = [:]
        for table in all {
            for key in table.foreignKeys { result[key.table, default: []].append((table.name, key)) }
        }
        return result
    }()

    static let all: [Table] = [
        Table(
            "accounts", primaryKey: ["id"],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("name", .text, required: true),
                Column("icon", .text, required: true, fallback: .value(.string("💳"))),
                Column("color", .text, required: true, fallback: .value(.string("blue"))),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("is_primary", .bool, required: true, fallback: .value(.bool(false))),
                Column("initial_balance", .int, required: true, fallback: .value(.number("0"))),
                Column("currency", .text, required: true, fallback: .value(.string("rub"))),
                Column("account_type", .text, required: true, fallback: .value(.string("checking"))),
                Column("cover_path", .text),
                Column("cover_dim", .int),
                Column("card_tint", .int),
                Column("card_texture", .text)
            ]
        ),
        Table(
            "account_members", primaryKey: ["id"],
            unique: [["account_id", "user_id"]],
            foreignKeys: [
                ForeignKey("account_id", "accounts", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("account_id", .uuid, required: true),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("role", .text, required: true, fallback: .value(.string("viewer"))),
                Column("invited_by", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("is_primary", .bool, required: true, fallback: .value(.bool(false))),
                Column("split_weight", .numeric, required: true, fallback: .value(.number("1.0"))),
                Column("sort_order", .int)
            ]
        ),
        Table(
            "categories", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("account_id", "accounts", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("name", .text, required: true),
                Column("type", .text, required: true),
                Column("icon", .text),
                Column("color", .text),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("is_active", .bool, required: true, fallback: .value(.bool(true))),
                Column("scope", .text, required: true, fallback: .value(.string("personal"))),
                Column("account_id", .uuid)
            ]
        ),
        Table(
            "transactions", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("payment_source_account_id", "accounts", .setNull),
                ForeignKey("account_id", "accounts", .cascade),
                ForeignKey("category_id", "categories", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("category_id", .uuid),
                Column("amount", .numeric, required: true),
                Column("date", .timestamp, required: true, fallback: .now),
                Column("description", .text),
                Column("type", .text, required: true),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("account_id", .uuid),
                Column("transfer_group_id", .uuid),
                Column("merchant_name", .text),
                Column("merchant_normalized", .text),
                Column("import_session_id", .uuid),
                Column("currency", .text),
                Column("payment_source_account_id", .uuid),
                Column("auto_transfer_group_id", .uuid),
                Column("amount_native", .numeric),
                Column("foreign_amount", .numeric),
                Column("foreign_currency", .text),
                Column("fx_rate", .numeric),
                Column("personal_debt_user_id", .uuid)
            ]
        ),
        Table(
            "budgets", primaryKey: ["id"],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("amount", .numeric, required: true),
                Column("created_at", .timestamp, fallback: .now),
                Column("account_ids", .uuidArray),
                Column("period_type", .text, required: true, fallback: .value(.string("monthly"))),
                Column("budget_type", .text, required: true, fallback: .value(.string("soft"))),
                Column("rollover_enabled", .bool, required: true, fallback: .value(.bool(false))),
                Column("alert_thresholds", .intArray, required: true, fallback: .value(.array([.number("80"), .number("100")]))),
                Column("custom_start_date", .date),
                Column("custom_end_date", .date),
                Column("is_active", .bool, required: true, fallback: .value(.bool(true))),
                Column("updated_at", .timestamp, required: true, fallback: .now),
                Column("category_ids", .uuidArray, required: true),
                Column("name", .text),
                Column("description", .text),
                Column("currency", .text, required: true, fallback: .value(.string("RUB")))
            ]
        ),
        Table(
            "budget_members", primaryKey: ["id"],
            unique: [["budget_id", "user_id"]],
            foreignKeys: [
                ForeignKey("budget_id", "budgets", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("budget_id", .uuid, required: true),
                Column("user_id", .uuid, required: true),
                Column("role", .text, required: true, fallback: .value(.string("viewer"))),
                Column("invited_by", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "savings_goals", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("account_id", "accounts", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("name", .text, required: true),
                Column("icon", .text, required: true, fallback: .value(.string("🎯"))),
                Column("color", .text, required: true, fallback: .value(.string("#6366f1"))),
                Column("target_amount", .numeric, required: true),
                Column("current_amount", .numeric, required: true, fallback: .value(.number("0"))),
                Column("currency", .text, required: true, fallback: .value(.string("RUB"))),
                Column("deadline", .date),
                Column("description", .text),
                Column("account_id", .uuid),
                Column("interest_rate", .numeric, required: true, fallback: .value(.number("0"))),
                Column("interest_type", .text, required: true, fallback: .value(.string("annual"))),
                Column("interest_compound", .bool, required: true, fallback: .value(.bool(true))),
                Column("total_interest_earned", .numeric, required: true, fallback: .value(.number("0"))),
                Column("last_interest_accrual", .date),
                Column("status", .text, required: true, fallback: .value(.string("active"))),
                Column("completed_at", .timestamp),
                Column("monthly_target", .numeric),
                Column("reminder_enabled", .bool, required: true, fallback: .value(.bool(true))),
                Column("reminder_day", .int),
                Column("priority", .int, required: true, fallback: .value(.number("0"))),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "savings_contributions", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("transaction_id", "transactions", .setNull),
                ForeignKey("goal_id", "savings_goals", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("goal_id", .uuid, required: true),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("amount", .numeric, required: true),
                Column("type", .text, required: true, fallback: .value(.string("contribution"))),
                Column("note", .text),
                Column("transaction_id", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "savings_challenges", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("linked_goal_id", "savings_goals", .setNull),
                ForeignKey("category_id", "categories", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("type", .text, required: true),
                Column("title", .text, required: true),
                Column("description", .text),
                Column("target_amount", .int),
                Column("duration_days", .int, required: true),
                Column("start_date", .date, required: true),
                Column("end_date", .date, required: true),
                Column("status", .text, required: true, fallback: .value(.string("active"))),
                Column("progress_amount", .int, required: true, fallback: .value(.number("0"))),
                Column("category_id", .uuid),
                Column("linked_goal_id", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "deposits", primaryKey: ["id"],
            unique: [["account_id"]],
            foreignKeys: [
                ForeignKey("return_to_account_id", "accounts", .setNull),
                ForeignKey("account_id", "accounts", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("account_id", .uuid, required: true),
                Column("interest_rate", .numeric, required: true),
                Column("compound_frequency", .text, required: true, fallback: .value(.string("monthly"))),
                Column("start_date", .date, required: true),
                Column("end_date", .date),
                Column("early_close_penalty_rate", .numeric, required: true, fallback: .value(.number("0"))),
                Column("status", .text, required: true, fallback: .value(.string("active"))),
                Column("closed_at", .timestamp),
                Column("return_to_account_id", .uuid),
                Column("notes", .text),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "deposit_contributions", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("source_account_id", "accounts", .setNull),
                ForeignKey("deposit_id", "deposits", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("deposit_id", .uuid, required: true),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("amount", .int, required: true),
                Column("contributed_at", .date, required: true),
                Column("source_account_id", .uuid),
                Column("source_currency", .text),
                Column("source_amount", .int),
                Column("fx_rate", .numeric),
                Column("transfer_group_id", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "subscriptions", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("category_id", "categories", .setNull),
                ForeignKey("account_id", "accounts", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("service_name", .text, required: true),
                Column("amount", .numeric, required: true),
                Column("currency", .text, required: true, fallback: .value(.string("RUB"))),
                Column("billing_period", .text, required: true, fallback: .value(.string("monthly"))),
                Column("start_date", .date, required: true),
                Column("next_payment_date", .date),
                Column("icon_color", .text, required: true, fallback: .value(.string("#5BB4FF"))),
                Column("is_active", .bool, required: true, fallback: .value(.bool(true))),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now),
                Column("reminder_days", .int, required: true, fallback: .value(.number("1"))),
                Column("account_id", .uuid),
                Column("last_payment_date", .timestamp),
                Column("status", .text, required: true, fallback: .value(.string("active"))),
                Column("category_id", .uuid)
            ]
        ),
        Table(
            "subscription_payments", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("subscription_id", "subscriptions", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("subscription_id", .uuid, required: true),
                Column("amount", .numeric, required: true),
                Column("currency", .text, required: true, fallback: .value(.string("RUB"))),
                Column("payment_date", .timestamp, required: true),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "debts", primaryKey: ["account_id"],
            foreignKeys: [
                ForeignKey("account_id", "accounts", .cascade)
            ],
            columns: [
                Column("account_id", .uuid, required: true),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("counterparty_name", .text, required: true),
                Column("counterparty_contact", .text),
                Column("due_date", .date),
                Column("remind", .bool, required: true, fallback: .value(.bool(false))),
                Column("note", .text),
                Column("closed_at", .timestamp),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "assets", primaryKey: ["id"],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("name", .text, required: true),
                Column("category", .text, required: true),
                Column("current_value", .int, required: true),
                Column("currency", .text, required: true),
                Column("icon", .text),
                Column("color", .text),
                Column("notes", .text),
                Column("acquired_date", .date),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "investment_holdings", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("asset_id", "assets", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("asset_id", .uuid, required: true),
                Column("ticker", .text, required: true),
                Column("kind", .text, required: true),
                Column("quantity", .numeric, required: true),
                Column("cost_basis", .int, required: true),
                Column("last_price", .numeric, required: true),
                Column("last_price_date", .date, required: true),
                Column("notes", .text),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "liabilities", primaryKey: ["id"],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("name", .text, required: true),
                Column("category", .text, required: true),
                Column("current_balance", .int, required: true),
                Column("original_amount", .int),
                Column("interest_rate", .numeric),
                Column("currency", .text, required: true),
                Column("icon", .text),
                Column("color", .text),
                Column("notes", .text),
                Column("monthly_payment", .int),
                Column("end_date", .date),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "net_worth_snapshots", primaryKey: ["id"],
            unique: [["user_id", "snapshot_date"]],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("snapshot_date", .date, required: true),
                Column("accounts_total", .int, required: true),
                Column("assets_total", .int, required: true),
                Column("liabilities_total", .int, required: true),
                Column("net_worth", .int, required: true),
                Column("currency", .text, required: true),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "settlements", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("shared_account_id", "accounts", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("shared_account_id", .uuid, required: true),
                Column("from_user_id", .uuid, required: true),
                Column("to_user_id", .uuid, required: true),
                Column("amount", .int, required: true),
                Column("currency", .text, required: true),
                Column("period_start", .date, required: true),
                Column("period_end", .date, required: true),
                Column("settled_at", .timestamp, required: true, fallback: .now),
                Column("settled_by", .uuid, required: true, fallback: .currentUser),
                Column("linked_transfer_group_id", .uuid),
                Column("note", .text),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "transaction_member_settlements", primaryKey: ["id"],
            unique: [["transaction_id", "settled_for_user_id"]],
            foreignKeys: [
                ForeignKey("shared_account_id", "accounts", .cascade),
                ForeignKey("transaction_id", "transactions", .cascade)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("transaction_id", .uuid, required: true),
                Column("shared_account_id", .uuid, required: true),
                Column("settled_for_user_id", .uuid, required: true),
                Column("settled_by_user_id", .uuid, required: true, fallback: .currentUser),
                Column("settled_at", .timestamp, required: true, fallback: .now),
                Column("note", .text)
            ]
        ),
        Table(
            "financial_notes", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("transaction_id", "transactions", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true),
                Column("title", .text),
                Column("content", .text, required: true, fallback: .value(.string(""))),
                Column("transaction_id", .uuid),
                Column("tags", .textArray, fallback: .value(.array([]))),
                Column("mood", .text),
                Column("photo_urls", .textArray, fallback: .value(.array([]))),
                Column("note_type", .text, required: true, fallback: .value(.string("freeform"))),
                Column("period_start", .date),
                Column("period_end", .date),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "user_account_defaults", primaryKey: ["user_id", "account_id"],
            foreignKeys: [
                ForeignKey("default_source_id", "accounts", .setNull),
                ForeignKey("account_id", "accounts", .cascade)
            ],
            columns: [
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("account_id", .uuid, required: true),
                Column("default_source_id", .uuid),
                Column("created_at", .timestamp, required: true, fallback: .now),
                Column("updated_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "no_spend_days", primaryKey: ["user_id", "day"],
            columns: [
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("day", .date, required: true),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        ),
        Table(
            "receipt_scans", primaryKey: ["id"],
            foreignKeys: [
                ForeignKey("category_id", "categories", .setNull),
                ForeignKey("transaction_id", "transactions", .setNull),
                ForeignKey("account_id", "accounts", .setNull)
            ],
            columns: [
                Column("id", .uuid, required: true, fallback: .newID),
                Column("user_id", .uuid, required: true, fallback: .currentUser),
                Column("account_id", .uuid),
                Column("category_id", .uuid),
                Column("transaction_id", .uuid),
                Column("source", .text, required: true, fallback: .value(.string("manual_upload"))),
                Column("image_mime_type", .text),
                Column("merchant_name", .text),
                Column("total_amount", .int),
                Column("currency", .text, required: true, fallback: .value(.string("RUB"))),
                Column("purchase_date", .date),
                Column("confidence", .numeric),
                Column("status", .text, required: true, fallback: .value(.string("processed"))),
                Column("summary", .text),
                Column("analysis", .json),
                Column("created_at", .timestamp, required: true, fallback: .now)
            ]
        )
    ]
}
