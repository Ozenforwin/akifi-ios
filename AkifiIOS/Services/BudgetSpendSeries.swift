import Foundation

/// A budget period's spending by day, added up — the line of the budget
/// screen's chart (budgets redesign 2026-11-29; Mobbin: Monzo's «This
/// month», spent so far against a dashed target).
///
/// Built from the very rows the budget counts (`BudgetMath.matchingTransactions`,
/// plus the partner rows `get_budget_member_expenses` returns), each
/// converted into the budget's currency exactly as `BudgetMath.spentAmount`
/// / `externalSpent` do (ADR-001: `amount_native` is in the account's
/// currency). So the line ends where the card's «Потрачено» is — and when
/// the server counts more than this phone can date, `reconciliation` says
/// how much and the screen says why.
///
/// Pure; amounts are minor units of the budget currency.
enum BudgetSpendSeries {
    struct Point: Equatable, Identifiable {
        /// Local midnight of the day.
        let day: Date
        /// Spent that day.
        let spent: Int64
        /// Spent from the start of the period through the end of that day.
        let cumulative: Int64

        var id: Date { day }
    }

    /// How the line's end relates to the budget's own total (the server's
    /// when there is one — it is the source of truth).
    enum Reconciliation: Equatable {
        /// The line ends at the total.
        case exact
        /// The total is this much more than the rows the phone can date:
        /// members' spending on accounts it can't see. Not on the line.
        case undated(Int64)
        /// The rows add up to this much more than the total: the newest
        /// operations aren't counted by the server yet.
        case ahead(Int64)
    }

    struct Series: Equatable {
        /// Every day from the period's start through today (or through the
        /// last dated row, if one is booked ahead), none missing.
        let points: [Point]
        let reconciliation: Reconciliation
        /// The operations the line is made of.
        let rowCount: Int

        /// Where the line ends.
        var total: Int64 { points.last?.cumulative ?? 0 }
        static let empty = Series(points: [], reconciliation: .exact, rowCount: 0)
    }

    /// - Parameters:
    ///   - rows: the budget's own rows (`BudgetMath.matchingTransactions`).
    ///   - externalRows: partner rows the phone can't list (dated, no
    ///     category); left out when the total can't contain them (a stale
    ///     copy — the server is the source of truth).
    ///   - expectedTotal: the budget's spent (`BudgetMetrics.spent`).
    ///   - currencyContext: the context the total was computed with (the
    ///     server's rates on top of the client's when the numbers are the
    ///     server's — `BudgetMetricsResolver.serverRatesContext`).
    static func make(
        rows: [Transaction],
        externalRows: [BudgetMath.ExternalSpendRow] = [],
        budgetCurrency: String,
        currencyContext: BudgetMath.CurrencyContext,
        period: (start: Date, end: Date),
        today: Date,
        expectedTotal: Int64,
        calendar: Calendar = BudgetMath.calendar
    ) -> Series {
        let start = calendar.startOfDay(for: period.start)
        let end = calendar.startOfDay(for: period.end)
        guard start <= end else { return .empty }
        let startKey = AppDateFormatters.isoDate.string(from: start)
        let endKey = AppDateFormatters.isoDate.string(from: end)

        // Day key ("yyyy-MM-dd") → spent, own rows.
        var own: [String: Int64] = [:]
        var ownCount = 0
        for tx in rows {
            let key = String(tx.date.prefix(10))
            guard key >= startKey, key <= endKey else { continue }
            own[key, default: 0] += TransactionMath.amountInBase(
                tx,
                accountsById: currencyContext.accountsById,
                fxRates: currencyContext.fxRates,
                baseCode: budgetCurrency
            )
            ownCount += 1
        }
        var partner: [String: Int64] = [:]
        var partnerCount = 0
        for row in externalRows {
            let key = String(row.txDate.prefix(10))
            guard key >= startKey, key <= endKey else { continue }
            partner[key, default: 0] += NetWorthCalculator.convert(
                amount: row.amountNative.kopecks,
                from: row.currency.uppercased(),
                to: budgetCurrency,
                rates: currencyContext.fxRates
            )
            partnerCount += 1
        }

        let ownTotal = own.values.reduce(0, +)
        let partnerTotal = partner.values.reduce(0, +)
        // Up to one minor unit per converted row is rounding, not a
        // difference (same tolerance as `BudgetMetricsResolver.mismatches`).
        let withPartners = expectedTotal - (ownTotal + partnerTotal)
        let usesPartners = partnerCount > 0 && withPartners >= -Int64(max(1, ownCount + partnerCount))
        var byDay = own
        if usesPartners {
            byDay.merge(partner, uniquingKeysWith: +)
        }
        let count = ownCount + (usesPartners ? partnerCount : 0)
        let datedTotal = ownTotal + (usesPartners ? partnerTotal : 0)

        // Through today; further when a row is booked ahead in the period.
        let todayStart = calendar.startOfDay(for: today)
        var last = min(max(todayStart, start), end)
        if let latest = byDay.keys.max(), let latestDay = AppDateFormatters.isoDate.date(from: latest) {
            last = max(last, calendar.startOfDay(for: latestDay))
        }
        guard todayStart >= start || !byDay.isEmpty else {
            // A period that hasn't begun and nothing booked in it yet.
            return Series(points: [], reconciliation: reconcile(expectedTotal, 0, rows: 0), rowCount: 0)
        }

        var points: [Point] = []
        var running: Int64 = 0
        var day = start
        while day <= last {
            let spent = byDay[AppDateFormatters.isoDate.string(from: day)] ?? 0
            running += spent
            points.append(Point(day: day, spent: spent, cumulative: running))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        let reconciliation = reconcile(expectedTotal, datedTotal, rows: count)
        if reconciliation == .exact, let tail = points.last, tail.cumulative != expectedTotal {
            // Rounding noise: the last day takes it, so the line ends exactly
            // at the number the screen shows.
            let delta = expectedTotal - tail.cumulative
            points[points.count - 1] = Point(day: tail.day, spent: tail.spent + delta, cumulative: expectedTotal)
        }
        return Series(points: points, reconciliation: reconciliation, rowCount: count)
    }

    private static func reconcile(_ expected: Int64, _ dated: Int64, rows: Int) -> Reconciliation {
        let gap = expected - dated
        if abs(gap) <= Int64(max(1, rows)) { return .exact }
        return gap > 0 ? .undated(gap) : .ahead(-gap)
    }

    /// The plan through the end of `day`: the limit spread evenly over the
    /// period — the same rule as `BudgetInsights.plannedByToday`.
    static func planned(limit: Int64, period: (start: Date, end: Date), through day: Date) -> Int64 {
        let meta = BudgetMath.daysMeta(start: period.start, end: period.end, today: day)
        guard meta.total > 0 else { return 0 }
        return Int64((Double(limit) * Double(meta.elapsed) / Double(meta.total)).rounded())
    }

    /// Spent against the plan for today, in words the screen can say.
    enum PlanComparison: Equatable {
        /// «На 2 000 ₽ больше плана на сегодня».
        case over(Int64)
        /// «На 1 200 ₽ меньше плана на сегодня».
        case under(Int64)
        /// Within 1 % of the limit of the plan.
        case onPlan
    }

    /// nil outside a running period, and once the limit is passed (the
    /// screen says «Перерасход» then — the plan no longer matters).
    static func planComparison(_ metrics: BudgetMetrics) -> PlanComparison? {
        guard metrics.elapsedDays > 0, metrics.remainingDays > 0, metrics.effectiveLimit > 0,
              metrics.spent <= metrics.effectiveLimit else { return nil }
        let ahead = BudgetInsights.aheadOfPlan(metrics)
        if abs(ahead) < max(100, metrics.effectiveLimit / 100) { return .onPlan }
        return ahead > 0 ? .over(ahead) : .under(-ahead)
    }

    /// «Потрачено · N операций»: the server's count while its answer is
    /// current (it sees every member's rows), else the rows on the line.
    static func operationCount(series: Series, source: ResolvedBudgetMetrics.Source, serverCount: Int?) -> Int {
        if source == .server, let serverCount { return serverCount }
        return series.rowCount
    }
}
