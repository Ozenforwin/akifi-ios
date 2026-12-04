#if DEBUG
import Foundation

/// `-AkifiUIHarnessDebts`: «Долги» that can be walked through end to end in
/// the simulator (with `-AkifiUIHarnessScreen debts`, or from Home).
///
/// - Accounts: «Семейный» (primary), «IBT BANK», plus the demo ones.
/// - Катя сестра owes 25 000 ₽ lent from IBT BANK four days ago, due
///   tomorrow (the 2026-12-03 device case: the repayment defaulted to the
///   primary account); Миша — I borrowed 10 000 ₽ and paid back 4 000 ₽;
///   Олег — paid off and archived.
/// - Writes land locally: transactions are echoed back as saved rows, the
///   debt RPCs are an in-memory table, `debts_summary` is computed from the
///   local rows — so the screens behave as against a server.
enum UIHarnessDebts {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-AkifiUIHarnessDebts") }

    /// The in-memory `debts` table.
    @MainActor
    final class Table {
        struct Row {
            var name: String
            var contact: String?
            var dueDate: String?
            var remind: Bool
            var note: String?
            var closedAt: String?
            var createdAt: String
        }
        var rows: [String: Row] = [:]
    }

    @MainActor
    static func install(in app: AppViewModel) {
        let store = app.dataStore
        let family = Account(id: "harness-family", userId: "demo", name: "Семейный", icon: "💵", color: "#F59E0B",
                             initialBalance: 76_864_00, isPrimary: true, currency: "rub")
        let card = Account(id: "harness-ibt", userId: "demo", name: "IBT BANK", icon: "💳", color: "#60A5FA",
                           initialBalance: 140_000_00, currency: "rub")
        let demo = DemoData.accounts.map {
            Account(id: $0.id, userId: $0.userId, name: $0.name, icon: $0.icon, color: $0.color,
                    initialBalance: $0.initialBalance, isPrimary: false, currency: $0.currency)
        }
        func debt(_ id: String, _ name: String, color: String) -> Account {
            Account(id: id, userId: "demo", name: name, icon: DebtDefaults.icon, color: color,
                    initialBalance: 0, currency: "rub", accountType: .debt, createdAt: stamp(daysAgo: 30))
        }
        let katya = debt("harness-debt-katya", "Катя сестра", color: "#F59E0B")
        let misha = debt("harness-debt-misha", "Миша", color: "#60A5FA")
        let oleg = debt("harness-debt-oleg", "Олег", color: "#A78BFA")
        store.allAccounts = [family, card] + demo + [katya, misha, oleg]

        var rows: [Transaction] = []
        func move(_ group: String, from: Account, to: Account, _ minor: Int64, daysAgo: Int, name: String) {
            let raw = stamp(daysAgo: daysAgo)
            for (account, type) in [(from, TransactionType.expense), (to, .income)] {
                rows.append(Transaction(
                    id: "\(group)-\(type.rawValue)", userId: "demo", accountId: account.id, amount: minor,
                    currency: "RUB", description: "Долг: \(name)", categoryId: nil, type: type,
                    date: String(raw.prefix(10)), rawDateTime: raw, merchantName: name, merchantFuzzy: nil,
                    transferGroupId: group, status: nil, createdAt: raw, updatedAt: nil
                ))
            }
        }
        move("harness-g-katya", from: card, to: katya, 25_000_00, daysAgo: 4, name: katya.name)
        move("harness-g-misha-1", from: misha, to: family, 10_000_00, daysAgo: 20, name: misha.name)
        move("harness-g-misha-2", from: card, to: misha, 4_000_00, daysAgo: 5, name: misha.name)
        move("harness-g-oleg-1", from: family, to: oleg, 3_000_00, daysAgo: 40, name: oleg.name)
        move("harness-g-oleg-2", from: oleg, to: family, 3_000_00, daysAgo: 25, name: oleg.name)
        store.transactions = (rows + store.transactions).sorted { $0.rawDateTime > $1.rawDateTime }
        store.rebuildCaches()

        let table = Table()
        table.rows[katya.id] = .init(name: katya.name, contact: nil, dueDate: day(offset: 1), remind: true,
                                     note: nil, closedAt: nil, createdAt: stamp(daysAgo: 4))
        table.rows[misha.id] = .init(name: misha.name, contact: "@misha", dueDate: day(offset: 30), remind: false,
                                     note: "на ремонт", closedAt: nil, createdAt: stamp(daysAgo: 20))
        table.rows[oleg.id] = .init(name: oleg.name, contact: nil, dueDate: nil, remind: false,
                                    note: nil, closedAt: stamp(daysAgo: 25), createdAt: stamp(daysAgo: 40))

        // Writes «reach the server» and come back as saved rows; a refresh
        // finds no session and keeps what is in memory.
        store.sessionValidator = { true }
        store.remote.createTransaction = { input in
            var tx = Transaction.placeholder(for: input, nowISO: AppDateFormatters.nowTimestamp())
            tx.status = nil
            return tx
        }
        store.remote.updateTransaction = { _, _ in }
        store.remote.deleteTransaction = { _ in }
        store.remote.deleteTransferGroup = { _ in }

        app.debts.remote = DebtsStore.Remote(
            fetchSummary: { await summary(table: table, app: app) },
            create: { params in
                await MainActor.run {
                    table.rows[params.p_account_id] = .init(
                        name: params.p_counterparty_name, contact: params.p_counterparty_contact,
                        dueDate: params.p_due_date, remind: params.p_remind, note: params.p_note,
                        closedAt: nil, createdAt: AppDateFormatters.nowTimestamp()
                    )
                    return params.p_account_id
                }
            },
            updateDetails: { id, patch in
                await MainActor.run {
                    table.rows[id]?.name = patch.counterparty_name
                    table.rows[id]?.contact = patch.counterparty_contact
                    table.rows[id]?.dueDate = patch.due_date
                    table.rows[id]?.remind = patch.remind
                    table.rows[id]?.note = patch.note
                }
            },
            rename: { id, name in
                await MainActor.run {
                    guard let index = app.dataStore.allAccounts.firstIndex(where: { $0.id == id }) else { return }
                    let old = app.dataStore.allAccounts[index]
                    app.dataStore.allAccounts[index] = Account(
                        id: old.id, userId: old.userId, name: name, icon: old.icon, color: old.color,
                        initialBalance: old.initialBalance, currency: old.currency, accountType: .debt,
                        createdAt: old.createdAt
                    )
                    app.dataStore.rebuildCaches()
                }
            },
            setClosed: { id, closed in
                await MainActor.run { table.rows[id]?.closedAt = closed ? AppDateFormatters.nowTimestamp() : nil }
            },
            delete: { id in
                await MainActor.run { _ = table.rows.removeValue(forKey: id) }
            },
            currentUserId: { "demo" }
        )
    }

    /// `debts_summary` from the table and the local rows.
    @MainActor
    private static func summary(table: Table, app: AppViewModel) -> DebtsSummary {
        let store = app.dataStore
        let today = DebtMath.localToday()
        let entries: [DebtsSummary.Entry] = store.debtAccounts.compactMap { account in
            guard let row = table.rows[account.id] else { return nil }
            let balance = DebtMath.balance(of: account, transactions: store.transactions)
            return DebtsSummary.Entry(
                accountId: account.id, name: account.name, icon: account.icon, color: account.color,
                currency: account.currency, balance: balance, counterpartyName: row.name,
                counterpartyContact: row.contact, dueDate: row.dueDate, remind: row.remind, note: row.note,
                closedAt: row.closedAt,
                isOverdue: DebtMath.isOverdue(dueDate: row.dueDate, balance: balance, isClosed: row.closedAt != nil, today: today),
                createdAt: row.createdAt
            )
        }
        let local = DebtMath.merge(summary: DebtsSummary(version: 1, today: today, debts: entries),
                                   debtAccounts: [], transactions: [], preferServerBalance: true, today: today)
        return DebtsSummary(version: 1, today: today, debts: entries, totals: DebtMath.totals(local))
    }

    private static func stamp(daysAgo: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        return AppDateFormatters.nowTimestamp(date)
    }

    private static func day(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        return AppDateFormatters.localDate.string(from: date)
    }
}
#endif
