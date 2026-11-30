import Foundation
import SwiftUI

/// Result of the category donut for one (period, type): the rows the sheet
/// drills into plus the per-category totals in base currency.
struct CategoryBreakdown {
    /// Period-scoped rows of every type (the drill-down sheet filters them).
    let filtered: [Transaction]
    /// Sorted by amount, largest first.
    let spending: [CategorySpending]
    /// Σ `spending.amount` — already FX-normalized.
    let total: Decimal

    static let empty = CategoryBreakdown(filtered: [], spending: [], total: 0)
}

/// View-state for `AnalyticsTabView`: the period / account filters and every
/// derivation the panels draw from.
///
/// The period (`AnalyticsPeriodMath`, calendar-based) drives the summary
/// tiles, the cash flow and the categories; the 6-month trend is fixed. The
/// account filter drives every panel, the forecast and the daily limit
/// included.
///
/// Memoization contract (P1): each derivation is computed at most once per
/// distinct key and every panel reads it once per `body`. Keys are built from
/// `DataStore.derivationRevision` — `txGenerationToken` (bumped by
/// `rebuildCaches()`, which also runs on every FX-rate / base-currency
/// change, so it doubles as the FX revision) plus the identity of the
/// `transactions` / `accounts` arrays — and the inputs the derivation reads
/// (filters, the period window, categories, subscriptions, the current day).
/// No key hashes the rate table.
///
/// Demo mode (no transactions yet) feeds `DemoData` through the same
/// derivations, keyed like real data, so the panels need no second code path.
///
/// The store is bound from `AnalyticsTabView.body` (Environment is not
/// readable in `init`), so the state exists from the first frame — the old
/// optional state built in `.task` made every panel compute twice on first
/// open: once with fallback inputs, once after the state arrived.
@Observable @MainActor
final class AnalyticsTabState {
    /// Drives the summary tiles, the cash flow and the categories.
    var selectedPeriod: WidgetPeriod = .month
    /// Drives every panel.
    var selectedAccountId: String?

    @ObservationIgnored private(set) weak var dataStore: DataStore?
    /// The clock — tests pin it.
    @ObservationIgnored var now: () -> Date = { Date() }

    init(dataStore: DataStore? = nil) {
        self.dataStore = dataStore
    }

    /// Attaches the store (idempotent; cheap enough to call from `body`).
    @discardableResult
    func bind(_ store: DataStore) -> AnalyticsTabState {
        if dataStore !== store {
            dataStore = store
            removeAllMemos()
        }
        return self
    }

    // MARK: - Keys

    private struct ScopeKey: Equatable {
        let revision: DerivationRevision
        let accountId: String?
    }

    private struct PeriodKey: Equatable {
        let scope: ScopeKey
        /// The calendar period, its comparison span and today (the buckets
        /// run through today's) — a new day re-keys.
        let window: AnalyticsPeriodMath.Window
    }

    private struct AggregatesKey: Equatable {
        let scope: ScopeKey
        let months: Int
        let utcMonth: String
    }

    private struct BreakdownKey: Equatable {
        let period: PeriodKey
        let type: CategoryType
        let categories: ArrayIdentity<Category>
    }

    private struct ForecastKey: Equatable {
        let revision: DerivationRevision
        let accountId: String?
        let subscriptions: ArrayIdentity<SubscriptionTracker>
        let horizonMonths: Int
        let day: String
    }

    @ObservationIgnored private let scopedMemo = Memo<ScopeKey, [Transaction]>()
    @ObservationIgnored private let periodMemo = Memo<PeriodKey, [Transaction]>()
    @ObservationIgnored private let summaryMemo = Memo<PeriodKey, AnalyticsPeriodMath.Summary>()
    @ObservationIgnored private let aggregatesMemo = Memo<AggregatesKey, [MonthlyAggregate]>()
    @ObservationIgnored private let cashflowMemo = Memo<PeriodKey, [CashflowPoint]>(capacity: 2)
    @ObservationIgnored private let breakdownMemo = Memo<BreakdownKey, CategoryBreakdown>(capacity: 2)
    @ObservationIgnored private let forecastMemo = Memo<ForecastKey, CashFlowEngine.Forecast>(capacity: 3)

    private func removeAllMemos() {
        scopedMemo.removeAll()
        periodMemo.removeAll()
        summaryMemo.removeAll()
        aggregatesMemo.removeAll()
        cashflowMemo.removeAll()
        breakdownMemo.removeAll()
        forecastMemo.removeAll()
    }

    /// How many times each derivation actually ran — for tests.
    var computeCounts: [String: Int] {
        [
            "scoped": scopedMemo.computeCount,
            "period": periodMemo.computeCount,
            "summary": summaryMemo.computeCount,
            "aggregates": aggregatesMemo.computeCount,
            "cashflow": cashflowMemo.computeCount,
            "breakdown": breakdownMemo.computeCount,
            "forecast": forecastMemo.computeCount,
        ]
    }

    // MARK: - Projections

    /// True while the user has no real transactions — panels show `DemoData`.
    var isDemo: Bool { dataStore?.transactions.isEmpty ?? true }

    /// The selected account while it still exists — a deleted account (or
    /// a shared one the user left) filters nothing, like the toolbar label.
    var selectedAccount: Account? {
        guard let selectedAccountId else { return nil }
        return dataStore?.accounts.first { $0.id == selectedAccountId }
    }

    private var effectiveAccountId: String? { selectedAccount?.id }

    private func scopeKey(_ store: DataStore) -> ScopeKey {
        ScopeKey(revision: store.derivationRevision, accountId: effectiveAccountId)
    }

    private func periodKey(_ store: DataStore) -> PeriodKey {
        PeriodKey(scope: scopeKey(store), window: window)
    }

    /// The selected period at `now` (see `AnalyticsPeriodMath`).
    var window: AnalyticsPeriodMath.Window {
        selectedPeriod.window(now: now())
    }

    /// Transactions filtered by the selected account (no period filter); the
    /// full set when none is selected. `DemoData` in demo mode.
    var scopedTransactions: [Transaction] {
        guard let store = dataStore else { return [] }
        let key = scopeKey(store)
        return scopedMemo.value(for: key) {
            if store.transactions.isEmpty { return DemoData.transactions }
            guard let accountId = key.accountId else { return store.transactions }
            return store.transactions.filter { $0.accountId == accountId }
        }
    }

    /// `scopedTransactions` inside the selected calendar period.
    var periodTransactions: [Transaction] {
        guard let store = dataStore else { return [] }
        let key = periodKey(store)
        return periodMemo.value(for: key) {
            let days = key.window.days
            return scopedTransactions.filter { days.admits($0.date) }
        }
    }

    /// Income / expenses / difference of the selected period, and of the
    /// previous period's same elapsed span (the change badges). Both count
    /// rows the way Settings → «Итоги» says (`DataStore.totalsRole`), like
    /// the monthly aggregates the tiles used to read.
    var periodSummary: AnalyticsPeriodMath.Summary {
        guard let store = dataStore else { return .empty }
        let key = periodKey(store)
        return summaryMemo.value(for: key) {
            let amount: (Transaction) -> Decimal = { store.amountInBaseDisplay($0) }
            let scope = key.scope.accountId
            let role: (Transaction) -> TotalsRole? = { store.totalsRole(of: $0, scopeAccountId: scope) }
            return AnalyticsPeriodMath.Summary(
                current: AnalyticsPeriodMath.totals(periodTransactions, in: key.window.days, amount: amount, role: role),
                previous: AnalyticsPeriodMath.totals(scopedTransactions, in: key.window.comparison, amount: amount, role: role)
            )
        }
    }

    /// Last `months` monthly aggregates (oldest first) for the trend
    /// panel; empty in demo mode (the panel handles that).
    func monthlyAggregates(months: Int = 6) -> [MonthlyAggregate] {
        guard let store = dataStore, !store.transactions.isEmpty else { return [] }
        let key = AggregatesKey(
            scope: scopeKey(store),
            months: months,
            utcMonth: DayKey.month(now(), timeZone: TimeZone(identifier: "UTC") ?? .current)
        )
        return aggregatesMemo.value(for: key) {
            store.recentMonthlyAggregates(months: months, accountId: key.scope.accountId)
        }
    }

    /// Cashflow bars for the selected period, bucketed to match it (days for
    /// a day/week, weeks for a month, months beyond); every bucket through
    /// today's is present, an empty one as zero.
    var cashflowPoints: [CashflowPoint] {
        guard let store = dataStore else { return [] }
        let key = periodKey(store)
        return cashflowMemo.value(for: key) {
            AnalyticsViewModel.cashflowData(
                from: periodTransactions,
                window: key.window,
                now: now(),
                amount: { store.amountInBaseDisplay($0) },
                role: { store.totalsRole(of: $0, scopeAccountId: key.scope.accountId) }
            )
        }
    }

    /// Category donut + list for the selected period and `type`.
    func categoryBreakdown(type: CategoryType) -> CategoryBreakdown {
        guard let store = dataStore else { return .empty }
        let categories = store.transactions.isEmpty ? DemoData.categories : store.categories
        let key = BreakdownKey(period: periodKey(store), type: type, categories: ArrayIdentity(categories))
        return breakdownMemo.value(for: key) {
            let filtered = periodTransactions
            let spending = AnalyticsDerivations.categorySpending(
                filtered,
                type: type,
                categories: categories,
                amount: { store.amountInBaseDisplay($0) },
                role: { store.totalsRole(of: $0, scopeAccountId: key.period.scope.accountId) }
            )
            let total = spending.reduce(Decimal(0)) { $0 + $1.amount } // allowlisted-amount: CategorySpending.amount is already FX-normalized via amountInBaseDisplay
            return CategoryBreakdown(filtered: filtered, spending: spending, total: total)
        }
    }

    /// Cash-flow forecast over `horizonMonths` for the selected account (its
    /// rows, its subscriptions, its balance) or for all of them. Real data
    /// only.
    func forecast(horizonMonths: Int) -> CashFlowEngine.Forecast {
        guard let store = dataStore else {
            return CashFlowEngine.forecast(startingBalance: 0, transactions: [], subscriptions: [], monthsAhead: horizonMonths)
        }
        let accountId = effectiveAccountId
        let today = now()
        let key = ForecastKey(
            revision: store.derivationRevision,
            accountId: accountId,
            subscriptions: ArrayIdentity(store.subscriptions),
            horizonMonths: horizonMonths,
            day: DayKey.day(today)
        )
        return forecastMemo.value(for: key) {
            let ctx = store.currencyContext
            let transactions = accountId.map { id in store.transactions.filter { $0.accountId == id } }
                ?? store.transactions
            return CashFlowEngine.forecast(
                startingBalance: startingBalance,
                transactions: transactions,
                subscriptions: AnalyticsScope.subscriptions(store.subscriptions, accountId: accountId),
                monthsAhead: horizonMonths,
                now: today,
                accountsById: ctx.accountsById,
                fxRates: ctx.fxRates,
                baseCode: ctx.baseCode
            )
        }
    }

    /// The forecast's "today": the selected account's cached balance, or the
    /// sum over every account (base currency kopecks).
    var startingBalance: Int64 {
        guard let store = dataStore else { return 0 }
        return AnalyticsScope.startingBalance(
            accounts: store.accounts,
            accountId: effectiveAccountId,
            balance: { store.balance(for: $0) }
        )
    }

    /// The budgets behind «Доступно на сегодня» for the selected account.
    var scopedBudgets: [Budget] {
        AnalyticsScope.budgets(dataStore?.budgets ?? [], accountId: effectiveAccountId)
    }
}

/// Pure analytics derivations (unit-tested without SwiftUI).
enum AnalyticsDerivations {
    /// Per-category totals of the non-transfer rows of `type`, largest
    /// first (ties by category id, so the order is stable across recomputes).
    ///
    /// Settings → «Итоги» (`role`): counted transfer legs and loans become
    /// the «Переводы» / «Долги» slices, so the slices still add up to the
    /// total.
    static func categorySpending(
        _ transactions: [Transaction],
        type: CategoryType,
        categories: [Category],
        amount: (Transaction) -> Decimal,
        role: (Transaction) -> TotalsRole? = { $0.isTransfer ? nil : ($0.type == .income ? .income : .expense) }
    ) -> [CategorySpending] {
        var total: Decimal = 0
        var byCategory: [String: Decimal] = [:]
        let wanted: TotalsRole.Direction = type == .income ? .income : .expense
        for tx in transactions {
            guard let slice = TotalsSlice.id(of: tx, role: role(tx), wanted: wanted) else { continue }
            // ADR-001: per-category totals and the grand total are summed
            // from the same FX-normalized value (a legacy one-row transfer
            // carries its direction in the sign).
            let value = abs(amount(tx))
            total += value
            byCategory[slice, default: 0] += value
        }
        guard total > 0 else { return [] }

        let categoryById = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return byCategory.map { catId, value in
            let cat = categoryById[catId]
            let synthetic = TotalsSlice.isSynthetic(catId)
            return CategorySpending(
                id: catId,
                name: synthetic ? TotalsSlice.name(catId) : (cat?.name ?? String(localized: "common.other")),
                icon: synthetic ? TotalsSlice.icon(catId) : (cat?.icon ?? "💰"),
                color: synthetic ? TotalsSlice.color(catId) : (cat?.color ?? "#94A3B8"),
                amount: value,
                percentage: Double(truncating: (value / total * 100) as NSDecimalNumber)
            )
        }
        .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.id < $1.id }
    }

    /// Title of an operation row: its description, or the category name
    /// when the description is missing or empty (an empty string used to
    /// leave a blank title — `??` only catches nil).
    static func rowTitle(description: String?, fallback: String) -> String {
        if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return description
        }
        return fallback
    }
}
