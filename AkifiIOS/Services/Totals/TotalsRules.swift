import Foundation

// Settings → «Итоги» (1.6.1, Vladimir: «Делай все 4», after another finance
// app's totals switches). They change what the TOTALS add up — Home's month
// tiles and account-card chips, Analytics, «Операции → Обзор», the widgets'
// month figures — never a balance, a budget or a row. Off by default: the
// totals stay what they always were (income and expense, no transfers, no
// loans).

/// How one row counts in an income / expense total.
struct TotalsRole: Equatable, Sendable {
    enum Direction: Equatable, Sendable { case income, expense }
    /// What the row is: a plain income / expense, a transfer leg counted
    /// because of «Переводы в итогах», or a loan / repayment counted because
    /// of «Долги в итогах».
    enum Source: Equatable, Sendable { case regular, transfer, debt }

    let direction: Direction
    let source: Source

    static let income = TotalsRole(direction: .income, source: .regular)
    static let expense = TotalsRole(direction: .expense, source: .regular)
}

struct TotalsRules: Equatable, Sendable {
    /// «Округлять итоги»: totals in whole units (rows keep their kopecks).
    var roundTotals = false
    /// «Итог месяца»: Home shows income − expense under the month tiles.
    var showNet = false
    /// «Переводы в итогах»: for ONE account, money moved to / from another
    /// account is its expense / income. A move between two accounts both in
    /// the total is neither (it would count twice and cancel out).
    var transfersCount = false
    /// «Долги в итогах»: lending is an expense, a repayment an income.
    var debtsCount = false

    nonisolated static let roundKey = "totals.round"
    nonisolated static let netKey = "totals.net"
    nonisolated static let transfersKey = "totals.transfers"
    nonisolated static let debtsKey = "totals.debts"
    nonisolated static let allKeys = [roundKey, netKey, transfersKey, debtsKey]

    nonisolated static func load(_ defaults: UserDefaults = .standard) -> TotalsRules {
        TotalsRules(
            roundTotals: defaults.bool(forKey: roundKey),
            showNet: defaults.bool(forKey: netKey),
            transfersCount: defaults.bool(forKey: transfersKey),
            debtsCount: defaults.bool(forKey: debtsKey)
        )
    }

    /// Whether any transfer leg can count — else the caches skip the
    /// partner lookups altogether.
    var countsTransferLegs: Bool { transfersCount || debtsCount }

    /// How `tx` counts in the totals of `scopeAccountId` (nil: every money
    /// account the user sees together), or nil when it doesn't.
    ///
    /// - partnerAccountId: the account of the transfer's other leg; nil when
    ///   unknown (a legacy one-row transfer, a leg hidden by RLS).
    /// - isDebtAccount: whether an account is a «Долги» account (a person,
    ///   not money).
    func role(
        of tx: Transaction,
        scopeAccountId: String?,
        partnerAccountId: String?,
        isDebtAccount: (String) -> Bool
    ) -> TotalsRole? {
        guard tx.isTransfer else {
            switch tx.type {
            case .income: return .income
            case .expense: return .expense
            case .transfer: return nil
            }
        }
        // A debt account's own leg is never money: the loan counts (or not)
        // on the money side.
        guard let own = tx.accountId, !isDebtAccount(own) else { return nil }
        if let scopeAccountId, scopeAccountId != own { return nil }
        let direction: TotalsRole.Direction = tx.movesMoneyOut ? .expense : .income

        if let partner = partnerAccountId, isDebtAccount(partner) {
            return debtsCount ? TotalsRole(direction: direction, source: .debt) : nil
        }
        guard transfersCount else { return nil }
        // All accounts together: a move between them is neither income nor
        // expense — and an unknown partner is assumed to be one of them.
        guard scopeAccountId != nil else { return nil }
        if let partner = partnerAccountId, partner == own { return nil }
        return TotalsRole(direction: direction, source: .transfer)
    }
}

/// The donut / breakdown slices for counted transfers and loans — next to
/// the categories, so the slices still add up to the total.
enum TotalsSlice {
    static let transfersId = "totals.slice.transfers"
    static let debtsId = "totals.slice.debts"

    static func isSynthetic(_ id: String) -> Bool { id == transfersId || id == debtsId }

    /// The slice `tx` adds to in a breakdown of `wanted` direction: its
    /// category, «Переводы» or «Долги»; nil when it doesn't count there.
    static func id(of tx: Transaction, role: TotalsRole?, wanted: TotalsRole.Direction) -> String? {
        guard let role, role.direction == wanted else { return nil }
        switch role.source {
        case .regular: return tx.categoryId ?? "uncategorized"
        case .transfer: return transfersId
        case .debt: return debtsId
        }
    }

    static func name(_ id: String) -> String {
        id == debtsId ? String(localized: "totals.slice.debts") : String(localized: "totals.slice.transfers")
    }

    static func icon(_ id: String) -> String { id == debtsId ? "🤝" : "🔁" }

    static func color(_ id: String) -> String { id == debtsId ? "#0EA5E9" : "#64748B" }
}
