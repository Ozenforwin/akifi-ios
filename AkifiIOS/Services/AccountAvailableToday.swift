import Foundation

/// «Доступно сегодня» on a Home account card without a cover (Vladimir,
/// UX audit 2026-11-29: the empty middle of the card). The same number as
/// Analytics → «Доступно на сегодня» (`DailyLimitWidgetView`): the tightest
/// daily allowance among the budgets, converted to the base currency before
/// the minimum is taken (`BudgetMath.minDailySafeToSpend`), from the same
/// resolved metrics (server numbers when available) — scoped to the
/// budgets that limit spending from THIS account: the ones that list it
/// and the ones on every account (no `account_ids`). Pure, unit-tested.
enum AccountAvailableToday {
    /// Whether `budget` limits spending from `accountId`: it lists the
    /// account, or it lists none (a budget on every account).
    static func covers(_ budget: Budget, accountId: String) -> Bool {
        guard let ids = budget.accountIds, !ids.isEmpty else { return true }
        return ids.contains(accountId)
    }

    /// The allowance for today in the base currency (major units), or nil
    /// when no running budget covers the account — then the card shows
    /// nothing (no budgets, all of them over, metrics not resolved yet).
    static func amount(
        accountId: String,
        budgets: [Budget],
        metrics: [String: BudgetMetrics],
        currencyContext: BudgetMath.CurrencyContext
    ) -> Decimal? {
        let items = budgets
            .filter { covers($0, accountId: accountId) }
            .compactMap { budget in metrics[budget.id].map { (budget: budget, metrics: $0) } }
            // `minDailySafeToSpend` skips these too; without any left it
            // would answer 0, which reads as «nothing left today».
            .filter { $0.metrics.remainingDays > 0 }
        guard !items.isEmpty else { return nil }
        return BudgetMath.minDailySafeToSpend(items, currencyContext: currencyContext)
    }
}
