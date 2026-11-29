import Foundation

/// The widgets' «норма на день» (Settings → «Виджеты», 2026-11-29). Pure:
/// the snapshot writer feeds it the budgets' resolved metrics and the
/// counted expense rows; the app can reuse it anywhere.
///
/// Why: with three category budgets in ₽ and ₫ and no overall budget, the
/// old pick — the smallest `amount` in raw minor units across currencies —
/// chose an overspent ₫ budget, and the widget said «Можно ещё 0 ₽ · 0 из
/// 0 ₽». Budgets are now compared in one currency, an exhausted budget says
/// so, and «Авто» without an overall budget uses the usual daily spend.
///
/// Every amount: minor units ×100. Budget metrics are in each budget's own
/// currency, rows in their account's currency (ADR-001, `amount_native`);
/// everything is converted into the widget currency here.
enum DailyNorm {

    /// Days «обычно в день» looks back over (today not included).
    static let averageWindowDays = 90

    /// One active budget with the numbers every budget screen shows.
    struct BudgetInput: Sendable {
        let budget: Budget
        let metrics: BudgetMetrics
        /// Spent today, budget currency, with the card's matching rules.
        let spentToday: Int64
    }

    /// One counted expense (transfers excluded, «Итоги» rules applied).
    struct Expense: Equatable, Sendable {
        /// "yyyy-MM-dd".
        let day: String
        let accountId: String?
        /// Positive, the account's currency.
        let amount: Int64
        let currency: String
    }

    struct Input: Sendable {
        var source: WidgetSettings.NormSource
        /// The widget currency.
        var currency: String
        /// nil = every account (the average and «Своя сумма»).
        var accountIds: Set<String>?
        var budgets: [BudgetInput]
        var expenses: [Expense]
        /// Budget currencies (linked accounts) and USD-pivot rates.
        var currencyContext: BudgetMath.CurrencyContext
        var now: Date
        var calendar: Calendar = SharedSnapshot.dayCalendar
    }

    struct Result: Equatable, Sendable {
        var state: SharedSnapshot.NormState
        var info: DailyNormInfo
        /// What is left for the rest of the period (re-spread on later days).
        var leftover: Int64?
        /// Spent against the limit, 0–999 %.
        var utilization: Int
    }

    // MARK: - Resolve

    static func resolve(_ input: Input) -> Result {
        switch input.source {
        case .auto:
            if let overall = overallBudget(input.budgets, context: input.currencyContext) {
                return fromBudget(overall, source: .auto, input: input)
            }
            return fromAverage(input)
        case .budget(let id):
            // The picked budget was deleted or archived: say «не задана»
            // (with «Настроить») rather than quietly showing another one.
            guard let picked = input.budgets.first(where: { $0.budget.id == id && $0.budget.isActive }) else {
                return notSet(.budget)
            }
            return fromBudget(picked, source: .budget, input: input)
        case .custom(let amount, let currency):
            return fromCustom(amount: amount, currency: currency, input: input)
        }
    }

    /// The overall budget «Авто» uses: monthly, active, no category filter.
    /// Several → the smallest, compared in ONE currency (never raw minor
    /// units across currencies).
    static func overallBudget(_ budgets: [BudgetInput], context: BudgetMath.CurrencyContext) -> BudgetInput? {
        budgets
            .filter { $0.budget.isActive && $0.budget.billingPeriod == .monthly && ($0.budget.categoryIds?.isEmpty ?? true) }
            .min { BudgetMath.amountInBase($0.budget.amount, budget: $0.budget, currencyContext: context)
                < BudgetMath.amountInBase($1.budget.amount, budget: $1.budget, currencyContext: context) }
    }

    // MARK: Budget

    private static func fromBudget(_ item: BudgetInput, source: DailyNormInfo.Source, input: Input) -> Result {
        let ctx = input.currencyContext
        let from = BudgetMath.budgetCurrency(for: item.budget, currencyContext: ctx)
        let convert = { (amount: Int64) in
            NetWorthCalculator.convert(amount: amount, from: from, to: input.currency, rates: ctx.fxRates)
        }
        let m = item.metrics
        var info = DailyNormInfo(source: source, basis: .budget)
        info.budgetName = item.budget.name
        info.periodLimit = convert(item.budget.amount)
        if m.periodEnd != .distantPast {
            info.periodStart = SharedSnapshot.dayKey(for: m.periodStart, calendar: input.calendar)
            info.periodEnd = SharedSnapshot.dayKey(for: m.periodEnd, calendar: input.calendar)
        }
        let cadence = step(of: item.budget.billingPeriod)
        info.stepMonths = cadence.months
        info.stepDays = cadence.days

        // Nothing free left for the period (spending plus committed
        // subscriptions reached the limit): exhausted, with the overspend
        // proper — subscriptions not charged yet are no overspend.
        let free = m.effectiveLimit - m.spent - m.subscriptionCommitted
        if m.remainingDays > 0, free <= 0 {
            info.exhausted = true
            info.overspend = convert(max(0, m.spent - m.effectiveLimit))
            return Result(
                state: .exhausted(name: info.budgetName, overspend: info.overspend),
                info: info, leftover: 0, utilization: m.utilization
            )
        }
        let limit = convert(m.safeToSpendDaily)
        let spent = convert(item.spentToday)
        return Result(
            state: .normal(limit: limit, spentToday: spent),
            info: info,
            leftover: convert(max(0, free)),
            utilization: BudgetMath.computeProgress(spent: spent, limit: limit)
        )
    }

    private static func step(of period: BillingPeriod) -> (months: Int?, days: Int?) {
        switch period {
        case .weekly: (nil, 7)
        case .monthly: (1, nil)
        case .quarterly: (3, nil)
        case .yearly: (12, nil)
        case .custom: (nil, nil)
        }
    }

    // MARK: Average («обычно в день»)

    private static func fromAverage(_ input: Input) -> Result {
        guard let average = averageDaily(input) else { return notSet(.auto) }
        var info = DailyNormInfo(source: .auto, basis: .average)
        info.average = average
        let spent = spentOn(SharedSnapshot.dayKey(for: input.now, calendar: input.calendar), input)
        return Result(
            state: .normal(limit: average, spentToday: spent),
            info: info, leftover: nil,
            utilization: BudgetMath.computeProgress(spent: spent, limit: average)
        )
    }

    /// The average daily expense over the last `averageWindowDays` before
    /// today, in the widget currency, over the chosen accounts. A shorter
    /// history divides by the days it covers; no expense at all → nil.
    static func averageDaily(_ input: Input) -> Int64? {
        let cal = input.calendar
        let today = cal.startOfDay(for: input.now)
        guard let windowStart = cal.date(byAdding: .day, value: -averageWindowDays, to: today) else { return nil }
        let startKey = SharedSnapshot.dayKey(for: windowStart, calendar: cal)
        let todayKey = SharedSnapshot.dayKey(for: today, calendar: cal)
        let rows = filtered(input).filter { $0.day >= startKey && $0.day < todayKey }
        guard let first = rows.map(\.day).min(),
              let firstDate = SharedSnapshot.date(fromDayKey: first, calendar: cal) else { return nil }
        let days = (cal.dateComponents([.day], from: firstDate, to: today).day ?? 0)
        guard days > 0 else { return nil }
        let total = rows.reduce(Int64(0)) { $0 + converted($1, to: input) }
        return total / Int64(min(days, averageWindowDays))
    }

    // MARK: Custom («своя сумма»)

    private static func fromCustom(amount: Int64, currency: String, input: Input) -> Result {
        let cal = input.calendar
        let today = cal.startOfDay(for: input.now)
        guard let month = cal.dateInterval(of: .month, for: today),
              let lastDay = cal.date(byAdding: .day, value: -1, to: month.end) else { return notSet(.custom) }
        let monthly = NetWorthCalculator.convert(
            amount: amount, from: currency, to: input.currency, rates: input.currencyContext.fxRates
        )
        let startKey = SharedSnapshot.dayKey(for: month.start, calendar: cal)
        let todayKey = SharedSnapshot.dayKey(for: today, calendar: cal)
        let monthRows = filtered(input).filter { $0.day >= startKey && $0.day <= todayKey }
        let before = monthRows.filter { $0.day < todayKey }.reduce(Int64(0)) { $0 + converted($1, to: input) }
        let spentToday = monthRows.filter { $0.day == todayKey }.reduce(Int64(0)) { $0 + converted($1, to: input) }

        var info = DailyNormInfo(source: .custom, basis: .custom)
        info.periodLimit = monthly
        info.periodStart = startKey
        info.periodEnd = SharedSnapshot.dayKey(for: lastDay, calendar: cal)
        info.stepMonths = 1

        if monthly <= 0 { return notSet(.custom) }
        if before >= monthly {
            info.exhausted = true
            info.overspend = before + spentToday - monthly
            return Result(state: .exhausted(name: nil, overspend: info.overspend), info: info, leftover: 0, utilization: 999)
        }
        // What was left this morning over the days left, today included.
        let daysLeft = (cal.dateComponents([.day], from: today, to: lastDay).day ?? 0) + 1
        let daily = max(0, (monthly - before) / Int64(max(daysLeft, 1)))
        return Result(
            state: .normal(limit: daily, spentToday: spentToday),
            info: info,
            leftover: max(0, monthly - before - spentToday),
            utilization: BudgetMath.computeProgress(spent: spentToday, limit: daily)
        )
    }

    // MARK: Helpers

    private static func notSet(_ source: DailyNormInfo.Source) -> Result {
        Result(state: .notSet, info: DailyNormInfo(source: source, basis: .notSet), leftover: nil, utilization: 0)
    }

    private static func filtered(_ input: Input) -> [Expense] {
        guard let ids = input.accountIds else { return input.expenses }
        return input.expenses.filter { $0.accountId.map(ids.contains) ?? false }
    }

    private static func converted(_ row: Expense, to input: Input) -> Int64 {
        NetWorthCalculator.convert(amount: row.amount, from: row.currency, to: input.currency, rates: input.currencyContext.fxRates)
    }

    private static func spentOn(_ day: String, _ input: Input) -> Int64 {
        filtered(input).filter { $0.day == day }.reduce(Int64(0)) { $0 + converted($1, to: input) }
    }
}
