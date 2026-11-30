import Foundation

/// What the «Подписки» segment says about the user's subscriptions (redesign
/// 2026-11-29: «более информативным и удобным»):
/// - the active total per month and per year, in the base currency;
/// - this calendar month's charges: already charged vs still to come;
/// - the next seven days, day by day;
/// - the active list grouped by how soon each one charges (soonest first),
///   with the paused and archived ones apart.
///
/// Charge dates follow `SubscriptionDateEngine`'s schedule (anchor + k
/// periods), the one `check-subscriptions` charges on. A charge is «списано»
/// once the server moved `next_payment_date` past it.
///
/// Pure: same subscriptions, rates and day → same answer.
struct SubscriptionOverview {
    /// How soon the next charge is.
    enum Horizon: Int, CaseIterable, Sendable {
        /// Within `soonDays` (an overdue charge counts here too).
        case soon
        /// Within `monthDays`.
        case month
        case later
    }

    struct Group: Identifiable {
        let horizon: Horizon
        /// Soonest first.
        let items: [SubscriptionTracker]
        /// One charge of each, in the base currency (kopecks).
        let totalBase: Int64
        var id: Horizon { horizon }
    }

    struct Day: Identifiable {
        let date: Date
        /// Subscriptions charging that day, in list order.
        let subscriptionIds: [String]
        let totalBase: Int64
        var id: Date { date }
    }

    static let soonDays = 7
    static let monthDays = 31

    let activeCount: Int
    /// Active subscriptions per month / per year, base currency (kopecks).
    let monthlyBase: Int64
    let yearlyBase: Int64
    /// This calendar month's scheduled charges, base currency.
    let monthChargedBase: Int64
    let monthUpcomingBase: Int64
    /// Today and the six days after it.
    let week: [Day]
    /// Non-empty groups of active subscriptions, soon → later.
    let groups: [Group]
    let paused: [SubscriptionTracker]
    let archived: [SubscriptionTracker]

    var monthTotalBase: Int64 { monthChargedBase + monthUpcomingBase }
    var weekTotalBase: Int64 { week.reduce(0) { $0 + $1.totalBase } }

    static func make(
        _ subscriptions: [SubscriptionTracker],
        currency: BudgetMath.CurrencyContext,
        today now: Date = Date(),
        calendar: Calendar = AppDateFormatters.localCalendar
    ) -> SubscriptionOverview {
        let today = calendar.startOfDay(for: now)
        func inBase(_ sub: SubscriptionTracker) -> Int64 {
            NetWorthCalculator.convert(
                amount: sub.amount,
                from: (sub.currency ?? currency.baseCode).uppercased(),
                to: currency.baseCode,
                rates: currency.fxRates
            )
        }

        let active = subscriptions.filter { $0.status == .active }
        let byName: (SubscriptionTracker, SubscriptionTracker) -> Bool = {
            $0.serviceName.localizedCaseInsensitiveCompare($1.serviceName) == .orderedAscending
        }

        // Next charge of each active subscription (nil: no schedule at all).
        var next: [String: Date] = [:]
        for sub in active {
            next[sub.id] = nextCharge(of: sub, today: today, calendar: calendar)
        }

        // Groups by horizon.
        let sorted = active.sorted { a, b in
            switch (next[a.id], next[b.id]) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return byName(a, b)
            }
        }
        var buckets: [Horizon: [SubscriptionTracker]] = [:]
        for sub in sorted {
            buckets[horizon(of: next[sub.id], today: today, calendar: calendar), default: []].append(sub)
        }
        let groups = Horizon.allCases.compactMap { horizon -> Group? in
            guard let items = buckets[horizon], !items.isEmpty else { return nil }
            return Group(horizon: horizon, items: items, totalBase: items.reduce(0) { $0 + inBase($1) })
        }

        // This calendar month.
        var charged: Int64 = 0
        var upcoming: Int64 = 0
        if let month = calendar.dateInterval(of: .month, for: today) {
            for sub in active {
                let amount = inBase(sub)
                for date in chargeDates(of: sub, from: month.start, until: month.end, calendar: calendar) {
                    if isCharged(date, sub: sub, next: next[sub.id], today: today, calendar: calendar) {
                        charged += amount
                    } else {
                        upcoming += amount
                    }
                }
            }
        }

        // The next seven days: what is still to come (an overdue charge
        // shows today).
        var week: [Day] = []
        let weekEnd = calendar.date(byAdding: .day, value: soonDays, to: today) ?? today
        var perDay: [Date: [SubscriptionTracker]] = [:]
        for sub in sorted {
            guard let first = next[sub.id] else { continue }
            if first < today {
                perDay[today, default: []].append(sub)
            }
            for date in chargeDates(of: sub, from: max(first, today), until: weekEnd, calendar: calendar) {
                perDay[calendar.startOfDay(for: date), default: []].append(sub)
            }
        }
        for offset in 0..<soonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let subs = perDay[day] ?? []
            week.append(Day(date: day, subscriptionIds: subs.map(\.id), totalBase: subs.reduce(0) { $0 + inBase($1) }))
        }

        let monthly = BudgetMath.activeSubscriptionsMonthlyTotalInBase(subscriptions: active, currencyContext: currency)
        let yearly = active.reduce(Int64(0)) { total, sub in
            total + NetWorthCalculator.convert(
                amount: BudgetMath.normalizedAmount(sub.amount, from: sub.billingPeriod, to: .yearly),
                from: (sub.currency ?? currency.baseCode).uppercased(),
                to: currency.baseCode,
                rates: currency.fxRates
            )
        }

        return SubscriptionOverview(
            activeCount: active.count,
            monthlyBase: monthly,
            yearlyBase: yearly,
            monthChargedBase: charged,
            monthUpcomingBase: upcoming,
            week: week,
            groups: groups,
            paused: subscriptions.filter { $0.status == .paused }.sorted(by: byName),
            archived: subscriptions.filter { $0.status == .cancelled }.sorted(by: byName)
        )
    }

    // MARK: - Schedule helpers

    /// The stored next charge, else the schedule's first charge from today.
    static func nextCharge(of sub: SubscriptionTracker, today: Date, calendar: Calendar) -> Date? {
        if let stored = SubscriptionDateEngine.parseDay(sub.nextPaymentDate, calendar: calendar) {
            return calendar.startOfDay(for: stored)
        }
        guard let anchor = SubscriptionDateEngine.anchor(for: sub, calendar: calendar) else { return nil }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        return calendar.startOfDay(for: SubscriptionDateEngine.firstChargeDate(
            after: yesterday, anchor: anchor, period: sub.billingPeriod, calendar: calendar
        ))
    }

    static func horizon(of next: Date?, today: Date, calendar: Calendar) -> Horizon {
        guard let next else { return .later }
        let days = SubscriptionDateEngine.daysBetween(today, next, calendar: calendar)
        if days < soonDays { return .soon }
        if days < monthDays { return .month }
        return .later
    }

    /// Scheduled charge dates in `[from, until)`, never before the
    /// subscription was added (`start_date`).
    ///
    /// Walks back from `until` with `previousChargeDate` (any k), so a
    /// schedule anchored at the next charge still finds the charges before
    /// it — legacy rows store «created on» as `start_date`, and the anchor
    /// is then the next charge itself.
    static func chargeDates(of sub: SubscriptionTracker, from: Date, until: Date, calendar: Calendar) -> [Date] {
        guard let anchor = SubscriptionDateEngine.anchor(for: sub, calendar: calendar), from < until else { return [] }
        var lower = calendar.startOfDay(for: from)
        if let start = SubscriptionDateEngine.parseDay(sub.startDate, calendar: calendar) {
            lower = max(lower, calendar.startOfDay(for: start))
        }
        var dates: [Date] = []
        var date = SubscriptionDateEngine.previousChargeDate(before: until, anchor: anchor, period: sub.billingPeriod, calendar: calendar)
        // A weekly schedule has at most five a month — the cap is a guard.
        while date >= lower, dates.count < 60 {
            dates.append(date)
            date = SubscriptionDateEngine.previousChargeDate(before: date, anchor: anchor, period: sub.billingPeriod, calendar: calendar)
        }
        return dates.reversed()
    }

    /// Charged once the server moved the next charge past it; without a
    /// stored next date, anything before today.
    static func isCharged(_ date: Date, sub: SubscriptionTracker, next: Date?, today: Date, calendar: Calendar) -> Bool {
        let day = calendar.startOfDay(for: date)
        if let next { return day < next }
        return day < today
    }
}
