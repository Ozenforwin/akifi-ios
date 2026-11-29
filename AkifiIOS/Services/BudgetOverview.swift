import Foundation

/// Rules of the «Бюджеты» tab that decide what it shows (UX audit
/// 2026-11-29, stream S2b; budgets redesign 2026-11-29). Pure — the views
/// only render the answers.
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

    // MARK: - Summary card above the list

    /// How many budgets are in each state — the summary card says it in
    /// words, one count per status pill colour.
    struct StatusCounts: Equatable, Sendable {
        var onTrack = 0
        var warning = 0
        var nearLimit = 0
        var overLimit = 0

        mutating func add(_ status: BudgetStatus) {
            switch status {
            case .onTrack: onTrack += 1
            case .warning: warning += 1
            case .nearLimit: nearLimit += 1
            case .overLimit: overLimit += 1
            }
        }
    }

    /// One budget's piece of the summary bar: as wide as its share of all
    /// limits, filled as far as it is spent.
    struct Segment: Equatable, Sendable {
        let id: String
        /// Share of the whole bar, 0…1; the shares add up to 1.
        let share: Double
        /// How much of the segment is spent, 0…1 (the server's utilization).
        let filled: Double
        /// The budget's status colour (`BudgetMetrics.progressColor`).
        let colorHex: String
    }

    /// «Осталось 17 536 ₽ · из 38 000 ₽ · потрачено 20 464 ₽», the bar, the
    /// status counts and «Можно тратить ≈ N ₽ в день · K дней до конца».
    /// Every amount is in base-currency minor units.
    struct Summary: Equatable, Sendable {
        /// What is left of all limits together, never below zero.
        let remaining: Int64
        /// All limits together (rollover included).
        let limit: Int64
        /// Spent across all budgets.
        let spent: Int64
        /// How far the spending runs over all limits together; 0 when it
        /// doesn't — then the card leads with `remaining`.
        let overspent: Int64
        /// Every budget's own «можно тратить в день» (server numbers) added
        /// up, capped so that it never promises more than is left; 0 when
        /// nothing is.
        let perDay: Int64
        /// Days left when every budget's window ends on the same day; nil
        /// when they differ (one number would be wrong for some of them).
        let daysLeft: Int?
        /// Every budget is monthly — the line says «до конца месяца»,
        /// otherwise «до конца периода».
        let isMonthly: Bool
        let counts: StatusCounts
        /// One per budget, in the list's order.
        let segments: [Segment]
    }

    /// The summary for two or more budgets; nil for fewer (one budget's
    /// card already says it). Every budget's numbers are in that budget's
    /// own currency, so each is converted to base before summing (ADR-001)
    /// — never a sum of mixed currencies. The numbers themselves are the
    /// metrics' (the server's when it answered); nothing is recomputed from
    /// operations here.
    nonisolated static func summary(
        budgets: [Budget],
        metrics: [BudgetMetrics],
        currencyContext: BudgetMath.CurrencyContext
    ) -> Summary? {
        guard budgets.count >= 2, budgets.count == metrics.count else { return nil }
        var limit: Int64 = 0
        var spent: Int64 = 0
        var perDay: Int64 = 0
        var counts = StatusCounts()
        var baseLimits: [Int64] = []
        for (budget, m) in zip(budgets, metrics) {
            let budgetLimit = BudgetMath.amountInBase(m.effectiveLimit, budget: budget, currencyContext: currencyContext)
            baseLimits.append(budgetLimit)
            limit += budgetLimit
            spent += BudgetMath.amountInBase(m.spent, budget: budget, currencyContext: currencyContext)
            // On a period's last day the server's daily figure is the whole
            // leftover; once the period is over there is no «per day».
            if m.remaining > 0, m.remainingDays > 0 {
                perDay += BudgetMath.amountInBase(m.safeToSpendDaily, budget: budget, currencyContext: currencyContext)
            }
            counts.add(m.status)
        }
        let remaining = max(0, limit - spent)
        let days = Set(metrics.map(\.remainingDays))
        let daysLeft = days.count == 1 ? days.first.flatMap { $0 > 0 ? $0 : nil } : nil
        // One budget over its limit eats into what is left overall: the
        // daily figure never adds up to more than that.
        let cap = daysLeft.map { remaining / Int64($0) } ?? remaining
        let segments = zip(zip(budgets, metrics), baseLimits).map { pair, budgetLimit in
            Segment(
                id: pair.0.id,
                share: limit > 0 ? Double(budgetLimit) / Double(limit) : 1 / Double(budgets.count),
                filled: min(max(Double(pair.1.utilization) / 100, 0), 1),
                colorHex: pair.1.progressColor
            )
        }
        return Summary(
            remaining: remaining,
            limit: limit,
            spent: spent,
            overspent: max(0, spent - limit),
            perDay: min(perDay, cap),
            daysLeft: daysLeft,
            isMonthly: budgets.allSatisfy { $0.billingPeriod == .monthly },
            counts: counts,
            segments: segments
        )
    }

    // MARK: - Budget card

    /// What a budget card says in words (budgets redesign 2026-11-29): what
    /// is LEFT first, then how much a day, and a forecast only when the
    /// current pace runs over the limit. Amounts are minor units of the
    /// budget's own currency, straight from its metrics.
    struct CardOutlook: Equatable, Sendable {
        /// Spent more than the limit: the card leads with «Перерасход».
        let isOver: Bool
        /// Over: by how much. Otherwise: what is left, ≥ 0.
        let amount: Int64
        /// «Можно тратить … в день» — only while money and days are left.
        let perDay: Int64?
        /// Days to the end of the period, today included; nil once it is over.
        let daysLeft: Int?
        /// Today's place in the period, 0…1, for the bar's marker; nil when
        /// there is nothing to mark (a one-day or finished period).
        let today: Double?
        /// «При таком темпе к концу ≈ 9 100 ₽ — на 1 100 ₽ больше лимита»:
        /// both or neither.
        let projectedSpend: Int64?
        let projectedOverrun: Int64?

        /// Nothing left to spend — over, or exactly at the limit.
        var isSpentOut: Bool { isOver || amount == 0 }
    }

    nonisolated static func cardOutlook(_ m: BudgetMetrics) -> CardOutlook {
        let overspent = m.spent - m.effectiveLimit
        let isOver = overspent > 0
        let left = isOver ? 0 : max(0, m.remaining)
        let daysLeft = m.remainingDays > 0 ? m.remainingDays : nil
        let perDay: Int64? = (left > 0 && daysLeft != nil && m.safeToSpendDaily > 0) ? m.safeToSpendDaily : nil
        let overrun = BudgetInsights.projectedOverrun(m)
        return CardOutlook(
            isOver: isOver,
            amount: isOver ? overspent : left,
            perDay: perDay,
            daysLeft: daysLeft,
            today: (m.totalDays > 1 && daysLeft != nil) ? BudgetInsights.elapsedFraction(m) : nil,
            projectedSpend: overrun == nil ? nil : BudgetInsights.projectedSpend(m),
            projectedOverrun: overrun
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
