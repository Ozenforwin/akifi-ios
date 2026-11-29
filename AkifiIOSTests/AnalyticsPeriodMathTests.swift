import XCTest
@testable import AkifiIOS

/// Calendar periods of the Analytics picker, the same-span comparison of
/// the summary badges, bucket filling, the account scope and the chart
/// axis labels (UX audit 2026-11-29, stream S3).
final class AnalyticsPeriodMathTests: XCTestCase {

    // MARK: - Helpers

    private func calendar(_ zone: String = "Europe/Moscow", firstWeekday: Int = 2) -> Calendar {
        AnalyticsPeriodMath.calendar(timeZone: TimeZone(identifier: zone)!, firstWeekday: firstWeekday)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, in cal: Calendar) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func window(_ period: WidgetPeriod, _ now: Date, _ cal: Calendar) -> AnalyticsPeriodMath.Window {
        AnalyticsPeriodMath.window(for: period, now: now, calendar: cal)
    }

    private func range(_ first: String, _ last: String) -> AnalyticsPeriodMath.DayRange {
        AnalyticsPeriodMath.DayRange(first: first, last: last)
    }

    private func tx(_ id: String, _ amount: Int64, _ type: TransactionType, _ day: String, group: String? = nil) -> Transaction {
        Transaction(
            id: id, userId: "u1", accountId: "acc-1",
            amount: amount, amountNative: amount, currency: "RUB",
            description: nil, categoryId: nil, type: type,
            date: day, merchantName: nil, merchantFuzzy: nil,
            transferGroupId: group, status: nil, createdAt: nil, updatedAt: nil
        )
    }

    // MARK: - Periods are calendar-based

    /// «Сегодня» starts at local midnight — it was the last 24 hours, so at
    /// 00:30 it still showed most of yesterday.
    func test_today_isSinceLocalMidnight() {
        let cal = calendar()
        let w = window(.day, date(2026, 11, 28, 0, 30, in: cal), cal)
        XCTAssertEqual(w.days, range("2026-11-28", "2026-11-28"))
        XCTAssertEqual(w.interval.start, cal.startOfDay(for: date(2026, 11, 28, in: cal)))
        XCTAssertFalse(w.days.admits("2026-11-27"), "yesterday evening is not «today»")
    }

    func test_week_followsTheLocaleFirstWeekday() {
        let saturday = date(2026, 11, 28, in: calendar())
        XCTAssertEqual(window(.week, saturday, calendar(firstWeekday: 2)).days, range("2026-11-23", "2026-11-29"),
                       "Monday-first (ru)")
        XCTAssertEqual(window(.week, saturday, calendar(firstWeekday: 1)).days, range("2026-11-22", "2026-11-28"),
                       "Sunday-first (en_US)")
        // A Sunday is the last day of a Monday-first week, the first of a Sunday-first one.
        let sunday = date(2026, 11, 29, in: calendar())
        XCTAssertEqual(window(.week, sunday, calendar(firstWeekday: 2)).days.first, "2026-11-23")
        XCTAssertEqual(window(.week, sunday, calendar(firstWeekday: 1)).days.first, "2026-11-29")
    }

    /// «Месяц» is the calendar month — it was "now minus one month", so the
    /// donut and the tiles disagreed on the same screen.
    func test_month_isTheCalendarMonth_includingMonthEnds() {
        let cal = calendar()
        XCTAssertEqual(window(.month, date(2026, 11, 28, in: cal), cal).days, range("2026-11-01", "2026-11-30"))
        XCTAssertEqual(window(.month, date(2026, 12, 31, 23, 59, in: cal), cal).days, range("2026-12-01", "2026-12-31"))
        XCTAssertEqual(window(.month, date(2028, 2, 29, in: cal), cal).days, range("2028-02-01", "2028-02-29"), "leap year")
        XCTAssertEqual(window(.month, date(2027, 2, 1, 0, 0, in: cal), cal).days, range("2027-02-01", "2027-02-28"))
    }

    func test_threeMonths_isThisMonthAndTheTwoBefore() {
        let cal = calendar()
        XCTAssertEqual(window(.threeMonths, date(2026, 11, 28, in: cal), cal).days, range("2026-09-01", "2026-11-30"))
        XCTAssertEqual(window(.threeMonths, date(2027, 1, 10, in: cal), cal).days, range("2026-11-01", "2027-01-31"),
                       "across the new year")
    }

    func test_year_isTheCalendarYear() {
        let cal = calendar()
        XCTAssertEqual(window(.year, date(2026, 11, 28, in: cal), cal).days, range("2026-01-01", "2026-12-31"))
    }

    // MARK: - Same-span comparison

    /// Day 29 → days 1–29 of the previous month (the badge compared part
    /// of this month with all of the last one).
    func test_comparison_month_isTheSameElapsedSpan() {
        let cal = calendar()
        XCTAssertEqual(window(.month, date(2026, 11, 29, in: cal), cal).comparison, range("2026-10-01", "2026-10-29"))
        XCTAssertEqual(window(.month, date(2026, 11, 1, in: cal), cal).comparison, range("2026-10-01", "2026-10-01"),
                       "the 1st compares with the 1st")
        XCTAssertEqual(window(.month, date(2026, 3, 31, in: cal), cal).comparison, range("2026-02-01", "2026-02-28"),
                       "clamped into a shorter month")
        XCTAssertEqual(window(.month, date(2026, 1, 15, in: cal), cal).comparison, range("2025-12-01", "2025-12-15"),
                       "across the new year")
    }

    func test_comparison_week_day_threeMonths_year() {
        let cal = calendar()
        let wednesday = date(2026, 11, 25, in: cal)
        XCTAssertEqual(window(.week, wednesday, cal).comparison, range("2026-11-16", "2026-11-18"), "Mon–Wed of last week")
        XCTAssertEqual(window(.day, wednesday, cal).comparison, range("2026-11-24", "2026-11-24"), "yesterday")
        XCTAssertEqual(window(.threeMonths, date(2026, 11, 28, in: cal), cal).comparison, range("2026-06-01", "2026-08-28"))
        XCTAssertEqual(window(.threeMonths, date(2026, 5, 31, in: cal), cal).comparison, range("2025-12-01", "2026-02-28"))
        XCTAssertEqual(window(.year, date(2026, 11, 28, in: cal), cal).comparison, range("2025-01-01", "2025-11-28"))
        XCTAssertEqual(window(.year, date(2028, 2, 29, in: cal), cal).comparison, range("2027-01-01", "2027-02-28"),
                       "29 February → 28 February")
    }

    // MARK: - DST and skipped midnights

    func test_dst_shortAndLongDays() {
        // New York springs forward on Sunday 8 March 2026 (a 23-hour day).
        let ny = calendar("America/New_York", firstWeekday: 1)
        let spring = window(.day, date(2026, 3, 8, in: ny), ny)
        XCTAssertEqual(spring.days, range("2026-03-08", "2026-03-08"))
        XCTAssertEqual(spring.interval.duration, 23 * 3600)
        XCTAssertEqual(window(.week, date(2026, 3, 10, in: ny), ny).days, range("2026-03-08", "2026-03-14"))
        XCTAssertEqual(window(.day, date(2026, 3, 9, 0, 30, in: ny), ny).comparison, range("2026-03-08", "2026-03-08"))

        // Berlin falls back on Sunday 25 October 2026 (a 25-hour day).
        let berlin = calendar("Europe/Berlin")
        let autumn = window(.day, date(2026, 10, 25, in: berlin), berlin)
        XCTAssertEqual(autumn.days, range("2026-10-25", "2026-10-25"))
        XCTAssertEqual(autumn.interval.duration, 25 * 3600)
        XCTAssertEqual(window(.month, date(2026, 10, 31, 23, 30, in: berlin), berlin).days, range("2026-10-01", "2026-10-31"))
    }

    /// São Paulo skipped midnight on 4 November 2018 (00:00 → 01:00): the
    /// day starts at 01:00 and is still one day.
    func test_skippedMidnight_isStillOneDay() {
        let sp = calendar("America/Sao_Paulo", firstWeekday: 1)
        let w = window(.day, date(2018, 11, 4, in: sp), sp)
        XCTAssertEqual(w.days, range("2018-11-04", "2018-11-04"))
        XCTAssertEqual(w.comparison, range("2018-11-03", "2018-11-03"))
        let week = window(.week, date(2018, 11, 6, in: sp), sp)
        XCTAssertEqual(week.days, range("2018-11-04", "2018-11-10"))
        let buckets = AnalyticsPeriodMath.bucketStarts(for: week, through: date(2018, 11, 10, in: sp), calendar: sp)
        XCTAssertEqual(buckets.map { DayKey.day($0, timeZone: sp.timeZone) },
                       ["2018-11-04", "2018-11-05", "2018-11-06", "2018-11-07", "2018-11-08", "2018-11-09", "2018-11-10"])
    }

    func test_bucketStarts_acrossDST_haveNoGapsOrRepeats() {
        let berlin = calendar("Europe/Berlin")
        let week = window(.week, date(2026, 10, 28, in: berlin), berlin)   // Mon 26 Oct … Sun 1 Nov
        let days = AnalyticsPeriodMath.bucketStarts(for: week, through: date(2026, 11, 1, in: berlin), calendar: berlin)
            .map { DayKey.day($0, timeZone: berlin.timeZone) }
        XCTAssertEqual(days, ["2026-10-26", "2026-10-27", "2026-10-28", "2026-10-29", "2026-10-30", "2026-10-31", "2026-11-01"])

        let fallWeek = window(.week, date(2026, 10, 25, in: berlin), berlin)  // contains the 25-hour Sunday
        let fallDays = AnalyticsPeriodMath.bucketStarts(for: fallWeek, through: date(2026, 10, 25, in: berlin), calendar: berlin)
            .map { DayKey.day($0, timeZone: berlin.timeZone) }
        XCTAssertEqual(fallDays, ["2026-10-19", "2026-10-20", "2026-10-21", "2026-10-22", "2026-10-23", "2026-10-24", "2026-10-25"])
    }

    func test_bucketStarts_stopAtToday_orALaterRow() {
        let cal = calendar()
        let now = date(2026, 11, 25, in: cal)
        let w = window(.year, now, cal)
        XCTAssertEqual(AnalyticsPeriodMath.bucketStarts(for: w, through: now, calendar: cal).count, 11)
        let later = date(2026, 12, 3, in: cal)
        XCTAssertEqual(AnalyticsPeriodMath.bucketStarts(for: w, through: later, calendar: cal).count, 12)
        let beyond = date(2027, 2, 1, in: cal)
        XCTAssertEqual(AnalyticsPeriodMath.bucketStarts(for: w, through: beyond, calendar: cal).count, 12, "never past the period")
    }

    // MARK: - Totals and change

    func test_totals_countIncomeAndExpense_inRange_withoutTransfers() {
        let rows = [
            tx("in", 1_000_00, .income, "2026-11-02"),
            tx("out", 300_00, .expense, "2026-11-28"),
            tx("leg", 5_000_00, .expense, "2026-11-10", group: "g"),
            tx("transfer", 5_000_00, .transfer, "2026-11-10"),
            tx("before", 7_00, .expense, "2026-10-31"),
            tx("garbage", 7_00, .expense, "not-a-day"),
        ]
        let totals = AnalyticsPeriodMath.totals(rows, in: range("2026-11-01", "2026-11-30")) { Decimal($0.amountNative) / 100 }
        XCTAssertEqual(totals.income, 1_000)
        XCTAssertEqual(totals.expense, 300)
        XCTAssertEqual(totals.difference, 700)
    }

    func test_changePercent() {
        XCTAssertNil(AnalyticsPeriodMath.changePercent(current: 100, previous: 0), "nothing to compare with")
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: 150, previous: 100), 50)
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: 50, previous: 100), -50)
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: 0, previous: 100), -100)
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: 1127, previous: 1000), 13, "rounded")
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: 100, previous: 100), 0)
    }

    // MARK: - Account scope

    func test_scope_subscriptions_budgets_startingBalance() {
        let subs = [
            SubscriptionTracker(id: "s1", userId: "u", serviceName: "A", amount: 100, billingPeriod: .monthly, startDate: "2026-01-01", accountId: "acc-1"),
            SubscriptionTracker(id: "s2", userId: "u", serviceName: "B", amount: 100, billingPeriod: .monthly, startDate: "2026-01-01", accountId: "acc-2"),
            SubscriptionTracker(id: "s3", userId: "u", serviceName: "C", amount: 100, billingPeriod: .monthly, startDate: "2026-01-01", accountId: nil),
        ]
        XCTAssertEqual(AnalyticsScope.subscriptions(subs, accountId: nil).map(\.id), ["s1", "s2", "s3"])
        XCTAssertEqual(AnalyticsScope.subscriptions(subs, accountId: "acc-1").map(\.id), ["s1"])

        let budgets = [
            Budget(id: "b-all", userId: "u", accountIds: nil, amount: 1, billingPeriod: .monthly),
            Budget(id: "b-empty", userId: "u", accountIds: [], amount: 1, billingPeriod: .monthly),
            Budget(id: "b-1", userId: "u", accountIds: ["acc-1", "acc-3"], amount: 1, billingPeriod: .monthly),
            Budget(id: "b-2", userId: "u", accountIds: ["acc-2"], amount: 1, billingPeriod: .monthly),
        ]
        XCTAssertEqual(AnalyticsScope.budgets(budgets, accountId: nil).map(\.id), ["b-all", "b-empty", "b-1", "b-2"])
        XCTAssertEqual(AnalyticsScope.budgets(budgets, accountId: "acc-1").map(\.id), ["b-all", "b-empty", "b-1"],
                       "budgets over every account limit this one too")

        let accounts = [
            Account(id: "acc-1", userId: "u", name: "A", icon: "", color: "#000000", initialBalance: 0, currency: "RUB"),
            Account(id: "acc-2", userId: "u", name: "B", icon: "", color: "#000000", initialBalance: 0, currency: "RUB"),
        ]
        let balance: (Account) -> Int64 = { $0.id == "acc-1" ? 1_000 : 5_000 }
        XCTAssertEqual(AnalyticsScope.startingBalance(accounts: accounts, accountId: nil, balance: balance), 6_000)
        XCTAssertEqual(AnalyticsScope.startingBalance(accounts: accounts, accountId: "acc-2", balance: balance), 5_000)
        XCTAssertEqual(AnalyticsScope.startingBalance(accounts: accounts, accountId: "gone", balance: balance), 0)
    }

    // MARK: - Labels

    func test_rowTitle_fallsBackOnMissingOrEmptyDescription() {
        XCTAssertEqual(AnalyticsDerivations.rowTitle(description: nil, fallback: "Кафе"), "Кафе")
        XCTAssertEqual(AnalyticsDerivations.rowTitle(description: "", fallback: "Кафе"), "Кафе", "`??` let an empty title through")
        XCTAssertEqual(AnalyticsDerivations.rowTitle(description: "  ", fallback: "Кафе"), "Кафе")
        XCTAssertEqual(AnalyticsDerivations.rowTitle(description: "Кофе", fallback: "Кафе"), "Кофе")
    }

    private func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func test_compactCurrencyAxisLabels_areLocaleAware() {
        let ru = Locale(identifier: "ru_RU")
        XCTAssertEqual(plain(ChartAxisFormat.compactCurrency(50_000, symbol: "₽", locale: ru)), "50 тыс. ₽")
        XCTAssertEqual(plain(ChartAxisFormat.compactCurrency(1_500_000, symbol: "₽", locale: ru)), "1,5 млн ₽")
        XCTAssertEqual(plain(ChartAxisFormat.compactCurrency(0, symbol: "₽", locale: ru)), "0 ₽")
        XCTAssertEqual(plain(ChartAxisFormat.compactCurrency(50_000, symbol: "$", locale: Locale(identifier: "en_US"))), "50K $")
        XCTAssertEqual(plain(ChartAxisFormat.compactCurrency(50_000, symbol: "€", locale: Locale(identifier: "es_ES"))), "50 mil €")
        XCTAssertEqual(plain(ChartAxisFormat.wholeCurrency(48_874.4, symbol: "₽", locale: ru)), "48 874 ₽")
    }
}

/// The summary tiles, forecast and daily limit follow the picker / account
/// filter (`AnalyticsTabState` with a pinned clock).
@MainActor
final class AnalyticsTabStatePeriodTests: XCTestCase {

    private func makeStore(_ transactions: [Transaction]) -> DataStore {
        let store = DataStore()
        let cm = CurrencyManager()
        cm.dataCurrency = .rub
        cm.selectedCurrency = .rub
        cm.rates = ["USD": 1.0, "RUB": 100.0]
        store.currencyManager = cm
        store.totalsRules = TotalsRules()   // not whatever the simulator's Settings hold
        store.allAccounts = [
            Account(id: "acc-1", userId: "u1", name: "Карта", icon: "💳", color: "#3B82F6", initialBalance: 10_000_00, currency: "RUB"),
            Account(id: "acc-2", userId: "u1", name: "Наличные", icon: "💵", color: "#10B981", initialBalance: 2_000_00, currency: "RUB"),
        ]
        store.transactions = transactions
        store.rebuildCaches()
        return store
    }

    private func tx(_ id: String, _ amount: Int64, _ type: TransactionType, _ day: String, account: String = "acc-1") -> Transaction {
        Transaction(
            id: id, userId: "u1", accountId: account,
            amount: amount, amountNative: amount, currency: "RUB",
            description: nil, categoryId: nil, type: type,
            date: day, merchantName: nil, merchantFuzzy: nil,
            transferGroupId: nil, status: nil, createdAt: nil, updatedAt: nil
        )
    }

    /// Noon on 29 November 2026 in the device's zone.
    private var now: Date {
        AnalyticsPeriodMath.calendar().date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
    }

    func test_summary_isTheCalendarMonth_comparedWithTheSameDaysOfLastMonth() {
        let store = makeStore([
            tx("nov-1", 1_000_00, .expense, "2026-11-01"),
            tx("nov-29", 500_00, .expense, "2026-11-29"),
            tx("nov-in", 9_000_00, .income, "2026-11-10"),
            tx("oct-29", 1_000_00, .expense, "2026-10-29"),
            tx("oct-30", 99_000_00, .expense, "2026-10-30"),   // after day 29: not compared
            tx("oct-in", 6_000_00, .income, "2026-10-05"),
        ])
        let state = AnalyticsTabState(dataStore: store)
        state.now = { self.now }
        state.selectedPeriod = .month

        let summary = state.periodSummary
        XCTAssertEqual(summary.current.expense, 1_500)
        XCTAssertEqual(summary.current.income, 9_000)
        XCTAssertEqual(summary.current.difference, 7_500)
        XCTAssertEqual(summary.previous.expense, 1_000, "1–29 October only, not the whole month")
        XCTAssertEqual(summary.previous.income, 6_000)
        XCTAssertEqual(AnalyticsPeriodMath.changePercent(current: summary.current.expense, previous: summary.previous.expense), 50)

        // The donut / cash flow read the same period as the tiles.
        let breakdownTotal = state.categoryBreakdown(type: .expense).total
        XCTAssertEqual(breakdownTotal, summary.current.expense, "one «Расходы» on one screen")
        let barsTotal = state.cashflowPoints.reduce(Decimal(0)) { $0 + $1.expense }
        XCTAssertEqual(barsTotal, summary.current.expense)

        // «Сегодня» = the 29th only, compared with the 28th.
        state.selectedPeriod = .day
        XCTAssertEqual(state.periodSummary.current.expense, 500)
        XCTAssertEqual(state.periodSummary.previous.expense, 0)
    }

    func test_summary_followsTheAccountFilter() {
        let store = makeStore([
            tx("a", 1_000_00, .expense, "2026-11-05", account: "acc-1"),
            tx("b", 300_00, .expense, "2026-11-06", account: "acc-2"),
        ])
        let state = AnalyticsTabState(dataStore: store)
        state.now = { self.now }
        XCTAssertEqual(state.periodSummary.current.expense, 1_300)
        state.selectedAccountId = "acc-2"
        XCTAssertEqual(state.periodSummary.current.expense, 300)
        // A deleted / left account filters nothing.
        state.selectedAccountId = "gone"
        XCTAssertNil(state.selectedAccount)
        XCTAssertEqual(state.periodSummary.current.expense, 1_300)
    }

    /// Settings → «Итоги» govern the tiles and the % comparison exactly as
    /// they govern the monthly aggregates (and the donut / bars beside them).
    func test_summary_followsTheTotalsRules() {
        func leg(_ id: String, _ account: String, _ type: TransactionType, _ amount: Int64, _ group: String, _ day: String) -> Transaction {
            Transaction(
                id: id, userId: "u1", accountId: account,
                amount: amount, amountNative: amount, currency: "RUB",
                description: nil, categoryId: nil, type: type,
                date: day, merchantName: nil, merchantFuzzy: nil,
                transferGroupId: group, status: nil, createdAt: nil, updatedAt: nil
            )
        }
        let store = makeStore([
            tx("food", 100_00, .expense, "2026-11-20", account: "acc-1"),
            // Card → cash 50 ₽ this month, 20 ₽ last month (same span).
            leg("t-out", "acc-1", .expense, 50_00, "g1", "2026-11-21"),
            leg("t-in", "acc-2", .income, 50_00, "g1", "2026-11-21"),
            leg("p-out", "acc-1", .expense, 20_00, "g0", "2026-10-21"),
            leg("p-in", "acc-2", .income, 20_00, "g0", "2026-10-21"),
            // A loan from the card to a person 30 ₽.
            leg("l-out", "acc-1", .expense, 30_00, "g2", "2026-11-22"),
            leg("l-in", "acc-d", .income, 30_00, "g2", "2026-11-22"),
        ])
        store.allAccounts.append(
            Account(id: "acc-d", userId: "u1", name: "Сестра", icon: "🙂", color: "#0EA5E9", initialBalance: 0, currency: "RUB", accountType: .debt)
        )
        store.totalsRules = TotalsRules()
        store.rebuildCaches()
        let state = AnalyticsTabState(dataStore: store)
        state.now = { self.now }

        // Off (default): only the real expense.
        XCTAssertEqual(state.periodSummary.current.expense, 100)
        state.selectedAccountId = "acc-1"
        XCTAssertEqual(state.periodSummary.current.expense, 100)

        // «Переводы в итогах»: the card's own view counts what it sent; all
        // accounts together don't (a move between them is neither).
        store.totalsRules = TotalsRules(transfersCount: true)
        XCTAssertEqual(state.periodSummary.current.expense, 150)
        XCTAssertEqual(state.periodSummary.previous.expense, 20, "the comparison follows the same rule")
        XCTAssertEqual(state.categoryBreakdown(type: .expense).total, 150, "tiles and donut agree")
        XCTAssertEqual(state.cashflowPoints.reduce(Decimal(0)) { $0 + $1.expense }, 150, "tiles and bars agree")
        state.selectedAccountId = "acc-2"
        XCTAssertEqual(state.periodSummary.current.income, 50)
        state.selectedAccountId = nil
        XCTAssertEqual(state.periodSummary.current.expense, 100)

        // «Долги в итогах»: the loan left me, whichever accounts are summed.
        store.totalsRules = TotalsRules(debtsCount: true)
        XCTAssertEqual(state.periodSummary.current.expense, 130)
        XCTAssertEqual(state.periodSummary.current.income, 0, "the person's leg is no income")
        XCTAssertEqual(state.periodSummary.current.expense, store.monthlyAggregates["2026-11"].map { Decimal($0.expense) / 100 },
                       "same number as the monthly aggregates")
    }

    func test_forecastAndDailyLimit_followTheAccountFilter() {
        let store = makeStore([tx("a", 1_000_00, .expense, "2026-11-05", account: "acc-1")])
        store.budgets = [
            Budget(id: "b-1", userId: "u1", accountIds: ["acc-1"], amount: 1_000_00, billingPeriod: .monthly),
            Budget(id: "b-all", userId: "u1", accountIds: nil, amount: 1_000_00, billingPeriod: .monthly),
        ]
        let state = AnalyticsTabState(dataStore: store)
        state.now = { self.now }

        // 10 000 − 1 000 on the card + 2 000 cash, in kopecks.
        XCTAssertEqual(state.startingBalance, 11_000_00)
        _ = state.forecast(horizonMonths: 3)
        XCTAssertEqual(state.scopedBudgets.map(\.id), ["b-1", "b-all"])

        state.selectedAccountId = "acc-2"
        XCTAssertEqual(state.startingBalance, 2_000_00, "the forecast starts from the selected account")
        _ = state.forecast(horizonMonths: 3)
        XCTAssertEqual(state.computeCounts["forecast"], 2, "the account is part of the forecast key")
        XCTAssertEqual(state.scopedBudgets.map(\.id), ["b-all"], "a card-only budget doesn't limit cash")
    }
}
