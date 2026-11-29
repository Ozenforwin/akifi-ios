import Foundation

/// Rules of the «Бюджеты» tab that decide what it shows (UX audit
/// 2026-11-29, stream S2b). Pure — the view only renders the answers.
enum BudgetOverview {

    // MARK: - What a segment shows

    /// What one segment («Бюджеты» or «Подписки») renders.
    enum Content: Equatable, Sendable {
        /// The user's own budgets / subscriptions.
        case list
        /// First load, nothing cached yet.
        case loading
        /// The blurred example with a «Создать» button — a brand-new user.
        case demo
        /// «Нет бюджетов» / «Нет подписок» with a call to action.
        case empty
    }

    /// The segment's OWN items decide. The demo used to be shown while the
    /// user had no operations at all — it then covered budgets and
    /// subscriptions they had already created, and people made duplicates.
    /// Now real items always win; the demo is only for someone who has
    /// neither items in this segment nor a single operation yet; everyone
    /// else with an empty segment gets the plain empty state.
    nonisolated static func content(hasItems: Bool, hasTransactions: Bool, isLoading: Bool) -> Content {
        if hasItems { return .list }
        if isLoading { return .loading }
        return hasTransactions ? .empty : .demo
    }

    // MARK: - One-line summary above the list

    /// «Осталось X из Y · N дн. до конца месяца».
    struct Summary: Equatable, Sendable {
        /// What is left of all limits together, base-currency minor units,
        /// never below zero.
        let remaining: Int64
        /// All limits together (rollover included), base-currency minor units.
        let limit: Int64
        /// Days left when every budget's window ends on the same day; nil
        /// when they differ (one number would be wrong for some of them).
        let daysLeft: Int?
        /// Every budget is monthly — the line says «до конца месяца»,
        /// otherwise «до конца периода».
        let isMonthly: Bool
    }

    /// The summary for two or more budgets; nil for fewer (one budget's
    /// card already says it). Every budget's numbers are in that budget's
    /// own currency, so each is converted to base before summing (ADR-001)
    /// — never a sum of mixed currencies.
    nonisolated static func summary(
        budgets: [Budget],
        metrics: [BudgetMetrics],
        currencyContext: BudgetMath.CurrencyContext
    ) -> Summary? {
        guard budgets.count >= 2, budgets.count == metrics.count else { return nil }
        var limit: Int64 = 0
        var spent: Int64 = 0
        for (budget, m) in zip(budgets, metrics) {
            limit += BudgetMath.amountInBase(m.effectiveLimit, budget: budget, currencyContext: currencyContext)
            spent += BudgetMath.amountInBase(m.spent, budget: budget, currencyContext: currencyContext)
        }
        let days = Set(metrics.map(\.remainingDays))
        let daysLeft = days.count == 1 ? days.first.flatMap { $0 > 0 ? $0 : nil } : nil
        return Summary(
            remaining: max(0, limit - spent),
            limit: limit,
            daysLeft: daysLeft,
            isMonthly: budgets.allSatisfy { $0.billingPeriod == .monthly }
        )
    }

    // MARK: - Card subtitle

    /// The line under a budget's name: «Продукты · 1–30 ноя». A budget
    /// named after its only category read «Groceries · Groceries» — the
    /// category part is dropped when it repeats the name.
    nonisolated static func cardSubtitle(name: String, categoryNames: String, period: String) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCategories = categoryNames.trimmingCharacters(in: .whitespacesAndNewlines)
        let repeatsName = trimmedName.compare(trimmedCategories, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        if repeatsName || trimmedCategories.isEmpty { return period }
        return "\(trimmedCategories) · \(period)"
    }
}
