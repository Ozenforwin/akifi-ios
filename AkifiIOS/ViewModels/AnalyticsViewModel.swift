import Foundation

/// One bar group of the cashflow chart.
struct CashflowPoint: Identifiable, Sendable, Equatable {
    /// "yyyy-MM-dd" of the bucket's first day — the chart's x value and a
    /// stable identity (a fresh `UUID()` per recompute made Charts rebuild
    /// every bar).
    let key: String
    /// The bucket's first instant (the period start for a clipped first week).
    let start: Date
    /// The instant after the bucket's last day (clipped to the period end).
    let end: Date
    /// Base currency, major units.
    let income: Decimal
    let expense: Decimal

    var id: String { key }
}

struct CategorySpending: Identifiable, Sendable {
    let id: String
    let name: String
    let icon: String
    let color: String
    let amount: Decimal
    let percentage: Double
}

/// Cashflow bucketing for the Analytics chart (the pure part — the panel
/// state memoizes it in `AnalyticsTabState.cashflowPoints`).
enum AnalyticsViewModel {
    /// Income / expense of `transactions` in buckets of the window's period
    /// (days for a day / week, weeks for a month, months beyond), oldest
    /// first. Every bucket from the period start through the one holding
    /// today is present — an empty one is a zero bar, not a gap that
    /// silently shifts the axis.
    ///
    /// `role` says how a row counts (Settings → «Итоги»); by default a plain
    /// income / expense counts and a transfer leg doesn't.
    static func cashflowData(
        from transactions: [Transaction],
        window: AnalyticsPeriodMath.Window,
        now: Date = Date(),
        calendar: Calendar = AnalyticsPeriodMath.calendar(),
        amount: (Transaction) -> Decimal,
        role: (Transaction) -> TotalsRole? = { $0.isTransfer ? nil : ($0.type == .income ? .income : .expense) }
    ) -> [CashflowPoint] {
        let unit = AnalyticsPeriodMath.bucketUnit(for: window.period)
        let tz = calendar.timeZone
        // Bucket per day key: a year of rows spans at most ~366 days, so
        // each day is parsed and bucketed once instead of once per row.
        var bucketByDay: [String: Date?] = [:]
        var grouped: [Date: (income: Decimal, expense: Decimal)] = [:]
        var latest = now

        for tx in transactions where window.days.admits(tx.date) {
            guard let counted = role(tx) else { continue }
            let bucket: Date?
            if let cached = bucketByDay[tx.date] {
                bucket = cached
            } else {
                bucket = AppDateFormatters.day(tx.date, calendar: calendar).map { day in
                    AnalyticsPeriodMath.bucketStart(of: day, unit: unit, periodStart: window.interval.start, calendar: calendar)
                }
                bucketByDay[tx.date] = bucket
            }
            guard let bucket else { continue }
            latest = max(latest, bucket)
            var entry = grouped[bucket, default: (income: .zero, expense: .zero)]
            // A legacy one-row transfer carries its direction in the sign.
            let value = abs(amount(tx))
            switch counted.direction {
            case .income: entry.income += value
            case .expense: entry.expense += value
            }
            grouped[bucket] = entry
        }

        let starts = AnalyticsPeriodMath.bucketStarts(for: window, through: latest, calendar: calendar)
        return starts.enumerated().map { index, start in
            let end = index + 1 < starts.count
                ? starts[index + 1]
                : min(calendar.dateInterval(of: unit, for: start)?.end ?? window.interval.end, window.interval.end)
            let entry = grouped[start] ?? (income: .zero, expense: .zero)
            return CashflowPoint(
                key: DayKey.day(start, timeZone: tz),
                start: start,
                end: end,
                income: entry.income,
                expense: entry.expense
            )
        }
    }
}
