import Foundation

/// The budget form's help with the amount and the name (budgets redesign
/// 2026-11-29: «ничего не помогает выбрать разумную сумму»):
/// - what the chosen categories cost in the last full periods
///   («в прошлом месяце на это ушло 7 340 ₽»);
/// - round suggestions from that history («как в прошлом месяце · 7 400 ₽»,
///   «в среднем за 3 месяца · 7 900 ₽»);
/// - the amount spread over the period's days («≈ 267 ₽ в день»);
/// - the name the categories suggest («Продукты», «Продукты + ещё 2»,
///   «Все расходы»).
///
/// Pure. Spending goes through `BudgetMath.spentAmount` on a draft budget,
/// so it follows the card's own rules: expenses only, transfers out,
/// categories matched by id or by name, linked accounts, members' rows, and
/// `amount_native` converted from each ACCOUNT's currency into the budget's
/// (ADR-001). «В прошлом месяце ушло 7 340 ₽» is what this budget would have
/// shown for that period.
enum BudgetSuggestion {

    /// How many past periods the average looks at.
    static let maxPeriods = 3

    // MARK: - Draft

    /// What the form has chosen so far.
    struct Draft: Equatable, Sendable {
        /// The budget's owner (the viewer for a new budget).
        var ownerId: String
        /// Picked categories; empty = every expense category.
        var categoryIds: [String]
        /// Linked accounts; empty = all accounts.
        var accountIds: [String]
        var period: BillingPeriod
        /// ISO 4217 of the budget's amount.
        var currency: String
        var customStart: Date?
        var customEnd: Date?
        /// The stored budget's `created_at` when editing: its monthly windows
        /// are anchored there (nil on a legacy row: calendar months).
        var createdAt: String?
        /// A budget not saved yet: it is created now, so a monthly one runs
        /// 30 days from today.
        var isNew: Bool
    }

    /// The draft as a `Budget`, so `BudgetMath` can apply its own period and
    /// matching rules to it.
    static func budget(for draft: Draft, now: Date = Date()) -> Budget {
        let df = AppDateFormatters.isoDate
        return Budget(
            id: "draft", userId: draft.ownerId,
            accountIds: draft.accountIds.isEmpty ? nil : draft.accountIds,
            amount: 0, billingPeriod: draft.period,
            categoryIds: draft.categoryIds.isEmpty ? nil : draft.categoryIds,
            customStartDate: draft.period == .custom ? draft.customStart.map { df.string(from: $0) } : nil,
            customEndDate: draft.period == .custom ? draft.customEnd.map { df.string(from: $0) } : nil,
            currency: draft.currency.uppercased(),
            createdAt: draft.isNew ? AppDateFormatters.nowTimestamp(now) : draft.createdAt
        )
    }

    // MARK: - Periods

    /// The period the budget is in now — for a new monthly budget the 30
    /// days starting today (`BudgetMath.currentPeriod`).
    static func currentWindow(for draft: Draft, now: Date = Date()) -> (start: Date, end: Date) {
        BudgetMath.currentPeriod(for: budget(for: draft, now: now), now: now)
    }

    /// The last `count` full periods before the current one, newest first.
    /// Same shapes as `BudgetMath` (Monday weeks, 30-day windows from
    /// `created_at`, calendar quarters and years), but — unlike
    /// `BudgetMath.previousPeriod` — not limited to the time the budget has
    /// existed: the history before it is exactly what the form asks about.
    /// A custom range looks at the same number of days right before it (or
    /// before today, when the range lies ahead).
    static func previousPeriods(for budget: Budget, now: Date = Date(), count: Int = maxPeriods) -> [(start: Date, end: Date)] {
        guard count > 0 else { return [] }
        let cal = BudgetMath.calendar
        let current = BudgetMath.currentPeriod(for: budget, now: now)
        var out: [(start: Date, end: Date)] = []

        switch budget.billingPeriod {
        case .custom:
            let length = BudgetMath.daysMeta(start: current.start, end: current.end, today: current.start).total
            let before = min(cal.startOfDay(for: now), cal.startOfDay(for: current.start))
            var end = cal.date(byAdding: .day, value: -1, to: before)!
            for _ in 0..<count {
                let start = cal.date(byAdding: .day, value: -(length - 1), to: end)!
                out.append((start, end))
                end = cal.date(byAdding: .day, value: -1, to: start)!
            }
        case .monthly where BudgetMath.parseCreatedAt(budget.createdAt) != nil:
            var start = current.start
            for _ in 0..<count {
                let previous = cal.date(byAdding: .day, value: -30, to: start)!
                out.append((previous, cal.date(byAdding: .day, value: 29, to: previous)!))
                start = previous
            }
        default:
            var start = current.start
            for _ in 0..<count {
                let dayBefore = cal.date(byAdding: .day, value: -1, to: start)!
                let previous = BudgetMath.currentPeriod(for: budget, now: dayBefore)
                out.append(previous)
                start = previous.start
            }
        }
        return out
    }

    // MARK: - History

    struct History: Equatable, Sendable {
        /// Spent in the last full period, minor units of the budget's
        /// currency; nil when the history doesn't reach back over all of it.
        var lastPeriod: Int64?
        /// The mean over the last full periods the history covers; nil with
        /// fewer than two of them.
        var average: Int64?
        /// How many periods `average` spans (2…`maxPeriods`), 0 without one.
        var averagePeriods: Int

        static let empty = History(lastPeriod: nil, average: nil, averagePeriods: 0)
    }

    /// What the draft's categories cost in its last full periods.
    ///
    /// A period counts only when the user's records reach back to its first
    /// day (the earliest operation in `transactions`): a period half before
    /// the user started would understate it. `externalRows` are a shared
    /// budget's partner rows (`get_budget_member_expenses`) — pass them only
    /// while the draft still has the stored budget's categories and accounts,
    /// since the server filtered them by those.
    static func history(
        draft: Draft,
        transactions: [Transaction],
        categories: [Category],
        externalRows: [BudgetMath.ExternalSpendRow] = [],
        currencyContext: BudgetMath.CurrencyContext,
        members: Set<String>?,
        now: Date = Date()
    ) -> History {
        guard let earliest = transactions.lazy.map({ String($0.date.prefix(10)) }).min() else { return .empty }
        let budget = budget(for: draft, now: now)
        let df = AppDateFormatters.isoDate
        let covered = previousPeriods(for: budget, now: now)
            .prefix { df.string(from: $0.start) >= earliest }
        guard !covered.isEmpty else { return .empty }

        let spends = covered.map { period in
            BudgetMath.spentAmount(
                budget: budget, transactions: transactions, period: period,
                categories: categories, currencyContext: currencyContext, members: members
            ) + BudgetMath.externalSpent(rows: externalRows, budget: budget, period: period, currencyContext: currencyContext)
        }
        guard spends.count >= 2 else {
            return History(lastPeriod: spends[0], average: nil, averagePeriods: 0)
        }
        let mean = (Double(spends.reduce(0, +)) / Double(spends.count)).rounded()
        return History(lastPeriod: spends[0], average: Int64(mean), averagePeriods: spends.count)
    }

    // MARK: - Suggestions

    /// A tap-to-fill amount under the amount field.
    struct Chip: Equatable, Identifiable, Sendable {
        enum Kind: Equatable, Sendable {
            /// «как в прошлом месяце».
            case lastPeriod
            /// «в среднем за N месяцев».
            case average(periods: Int)
        }

        let kind: Kind
        /// Minor units, rounded up to a round number.
        let amount: Int64

        var id: String {
            switch kind {
            case .lastPeriod: "last"
            case .average(let periods): "average-\(periods)"
            }
        }
    }

    /// The chips for a history: the last period, then the average — only
    /// when something was spent, and the average only when it rounds to a
    /// different amount (two chips with one number are noise).
    static func chips(for history: History) -> [Chip] {
        var out: [Chip] = []
        if let last = history.lastPeriod, last > 0 {
            out.append(Chip(kind: .lastPeriod, amount: roundedUp(last)))
        }
        if let average = history.average, average > 0, history.averagePeriods >= 2 {
            let amount = roundedUp(average)
            if !out.contains(where: { $0.amount == amount }) {
                out.append(Chip(kind: .average(periods: history.averagePeriods), amount: amount))
            }
        }
        return out
    }

    /// The round step for an amount (minor units in and out): two
    /// significant digits, with a 500 step between 10 000 and 100 000 so
    /// «23 400» suggests 23 500 rather than 24 000.
    ///
    /// | amount (main units) | step |
    /// |---|---|
    /// | under 100 | 1 |
    /// | under 1 000 | 10 |
    /// | under 10 000 | 100 |
    /// | under 100 000 | 500 |
    /// | under 1 000 000 | 1 000 |
    /// | under 10 000 000 | 10 000 … |
    static func roundingStep(forMinor minor: Int64) -> Int64 {
        let major = abs(minor) / 100
        switch major {
        case ..<100: return 1_00
        case ..<1_000: return 10_00
        case ..<10_000: return 100_00
        case ..<100_000: return 500_00
        default:
            var step: Int64 = 1_000
            var ceiling: Int64 = 1_000_000
            while major >= ceiling, ceiling < Int64.max / 10 {
                step *= 10
                ceiling *= 10
            }
            return step * 100
        }
    }

    /// `minor` rounded UP to its step: a limit that covers what was spent
    /// (7 340 → 7 400), never below it. Zero and less stay zero.
    static func roundedUp(_ minor: Int64) -> Int64 {
        guard minor > 0 else { return 0 }
        let step = roundingStep(forMinor: minor)
        return (minor + step - 1) / step * step
    }

    // MARK: - Per day

    /// The amount spread over the current period's days, rounded — «8 000 ₽
    /// в месяц · ≈ 267 ₽ в день». nil without an amount.
    static func perDay(_ amount: Int64, draft: Draft, now: Date = Date()) -> Int64? {
        guard amount > 0 else { return nil }
        let window = currentWindow(for: draft, now: now)
        let days = BudgetMath.daysMeta(start: window.start, end: window.end, today: window.start).total
        return perDay(amount, days: days)
    }

    static func perDay(_ amount: Int64, days: Int) -> Int64? {
        guard amount > 0, days > 0 else { return nil }
        return Int64((Double(amount) / Double(days)).rounded())
    }

    // MARK: - Amount text

    /// An amount as the amount field shows it for editing: «30000»,
    /// «1500,75» — no grouping, the locale's decimal separator, read back by
    /// `DecimalInput`.
    static func editableText(_ minor: Int64, decimalSeparator: String = Locale.current.decimalSeparator ?? ",") -> String {
        let sign = minor < 0 ? "-" : ""
        let magnitude = minor.magnitude
        let whole = grouped(magnitude / 100)
        let cents = magnitude % 100
        guard cents != 0 else { return "\(sign)\(whole)" }
        let fraction = cents < 10 ? "0\(cents)" : "\(cents)"
        return "\(sign)\(whole)\(decimalSeparator)\(fraction)"
    }

    /// «30 000» — thousands split by a no-break space, which `DecimalInput`
    /// reads back (the edit form showed «30000»).
    private static func grouped(_ value: UInt64) -> String {
        let digits = Array(String(value))
        var out = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { out.append("\u{00A0}") }
            out.append(digit)
        }
        return out
    }

    // MARK: - Name

    /// The name the categories suggest — the placeholder of the name field,
    /// and the name an empty field saves.
    enum NameSuggestion: Equatable, Sendable {
        /// No category picked: «Все расходы».
        case allSpending
        /// «Продукты».
        case category(String)
        /// «Продукты + ещё 2».
        case categoryAndMore(String, more: Int)

        var text: String {
            switch self {
            case .allSpending:
                return String(localized: "budget.form.name.all")
            case .category(let name):
                return name
            case .categoryAndMore(let name, let more):
                return String(format: String(localized: "budget.form.name.andMore"), name, more)
            }
        }
    }

    /// `picked` in the order they were picked; names come from
    /// `categories` (pass every category, a partner's included, so a shared
    /// budget's ids resolve).
    static func suggestedName(picked: [String], categories: [Category]) -> NameSuggestion {
        guard !picked.isEmpty else { return .allSpending }
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let names = picked.compactMap { byId[$0]?.name.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // Several ids of one name (mine and a partner's «Продукты») are one
        // category to the user.
        var unique: [String] = []
        for name in names where !unique.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            unique.append(name)
        }
        guard let first = unique.first else { return .allSpending }
        return unique.count == 1 ? .category(first) : .categoryAndMore(first, more: unique.count - 1)
    }

    // MARK: - More options

    /// Whether editing opens «Дополнительно» right away: the budget has
    /// something set there — linked accounts, rollover, a description, the
    /// flexible type or alert thresholds other than the default 80 % — that
    /// a folded section would hide.
    static func opensMoreOptions(_ budget: Budget) -> Bool {
        !(budget.accountIds ?? []).isEmpty
            || budget.rolloverEnabled
            || !(budget.budgetDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || budget.budgetTypeEnum != .hard
            || (budget.alertThresholds ?? [80]) != [80]
    }

    // MARK: - Category chips

    /// Whether a category's chip is on: its id is picked, or a picked id is
    /// a category of the same name (a partner's «Продукты» on a shared
    /// budget — `BudgetMath.CategoryMatcher`'s rule).
    static func isPicked(_ category: Category, picked: [String], allCategories: [Category]) -> Bool {
        if picked.contains(category.id) { return true }
        let name = normalized(category.name)
        return picked.contains { id in
            allCategories.first(where: { $0.id == id }).map { normalized($0.name) == name } ?? false
        }
    }

    /// `picked` after a tap on `category`'s chip: on adds its id at the end;
    /// off removes it and every picked id of the same name.
    static func toggled(_ category: Category, picked: [String], allCategories: [Category]) -> [String] {
        guard isPicked(category, picked: picked, allCategories: allCategories) else {
            return picked + [category.id]
        }
        let name = normalized(category.name)
        return picked.filter { id in
            guard id != category.id else { return false }
            guard let other = allCategories.first(where: { $0.id == id }) else { return true }
            return normalized(other.name) != name
        }
    }

    /// Expense categories, the most used in the last 90 days first (by
    /// number of operations — no currency involved); ties keep the given
    /// order.
    static func orderedByUse(_ categories: [Category], transactions: [Transaction], now: Date = Date()) -> [Category] {
        let cal = BudgetMath.calendar
        let since = AppDateFormatters.isoDate.string(
            from: cal.date(byAdding: .day, value: -90, to: cal.startOfDay(for: now))!
        )
        var uses: [String: Int] = [:]
        for tx in transactions where tx.type == .expense && !tx.isTransfer && tx.date >= since {
            if let id = tx.categoryId { uses[id, default: 0] += 1 }
        }
        return categories.enumerated()
            .sorted { a, b in
                let ua = uses[a.element.id] ?? 0
                let ub = uses[b.element.id] ?? 0
                return ua != ub ? ua > ub : a.offset < b.offset
            }
            .map(\.element)
    }

    /// The chips shown while the list is folded: the first `limit`, plus any
    /// picked one further down (a picked category never hides).
    static func foldedChips(_ ordered: [Category], limit: Int, isPicked: (Category) -> Bool) -> [Category] {
        ordered.enumerated().filter { $0.offset < limit || isPicked($0.element) }.map(\.element)
    }

    private static func normalized(_ name: String) -> String {
        name.lowercased().trimmingCharacters(in: .whitespaces)
    }
}
