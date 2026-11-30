import XCTest
@testable import AkifiIOS

/// `AnalyticsViewModel.cashflowData` — bucketing for the cashflow chart,
/// zero-filled — and `BudgetMath.minDailySafeToSpend` (extracted from
/// DailyLimitWidget).
@MainActor
final class AnalyticsViewModelTests: XCTestCase {

    private lazy var store: DataStore = {
        let store = DataStore()
        let cm = CurrencyManager()
        cm.dataCurrency = .rub
        cm.selectedCurrency = .rub
        cm.rates = ["USD": 1.0, "RUB": 100.0]
        store.currencyManager = cm
        store.allAccounts = [Account(
            id: "acc-1", userId: "u1", name: "Карта", icon: "💳", color: "#3B82F6",
            initialBalance: 0, currency: "RUB"
        )]
        store.rebuildCaches()
        return store
    }()

    private func makeTx(
        id: String,
        amountNative: Int64,
        type: TransactionType,
        date: String,
        transferGroupId: String? = nil
    ) -> Transaction {
        Transaction(
            id: id, userId: "u1", accountId: "acc-1",
            amount: amountNative, amountNative: amountNative, currency: "RUB",
            description: nil, categoryId: nil, type: type,
            date: date, merchantName: nil, merchantFuzzy: nil,
            transferGroupId: transferGroupId, status: nil, createdAt: nil, updatedAt: nil
        )
    }

    private func dateStr(daysAgo: Int) -> String {
        let df = AppDateFormatters.posix("yyyy-MM-dd", timeZone: .current)
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!)
    }

    // MARK: - cashflowData

    /// Moscow, Monday-first; "now" = Saturday 2026-11-28 15:00 local.
    private var calendar: Calendar {
        AnalyticsPeriodMath.calendar(timeZone: TimeZone(identifier: "Europe/Moscow")!, firstWeekday: 2)
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 15))!
    }

    private func points(_ txs: [Transaction], _ period: WidgetPeriod) -> [CashflowPoint] {
        let cal = calendar
        let window = AnalyticsPeriodMath.window(for: period, now: now, calendar: cal)
        return AnalyticsViewModel.cashflowData(
            from: txs, window: window, now: now, calendar: cal,
            amount: { self.store.amountInBaseDisplay($0) }
        )
    }

    func test_cashflowData_bucketsChronologically_andFillsEmptyDays() {
        // Days out of order — buckets are sorted by date, not by dictionary
        // order (the old bar-shuffle bug); the quiet days are zero bars.
        let txs = [
            makeTx(id: "t1", amountNative: 100_00, type: .expense, date: "2026-11-27"),
            makeTx(id: "t2", amountNative: 200_00, type: .expense, date: "2026-11-23"),
            makeTx(id: "t3", amountNative: 300_00, type: .expense, date: "2026-11-25"),
        ]

        let week = points(txs, .week)

        XCTAssertEqual(week.map(\.key), ["2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28"],
                       "Monday through today, oldest first")
        XCTAssertEqual(week.map(\.expense), [200, 0, 300, 0, 100, 0], "empty days are zero, not dropped")
    }

    func test_cashflowData_separatesIncomeAndExpense() {
        let txs = [
            makeTx(id: "t1", amountNative: 500_00, type: .income, date: "2026-11-26"),
            makeTx(id: "t2", amountNative: 150_00, type: .expense, date: "2026-11-26"),
        ]

        let day = points(txs, .week).first { $0.key == "2026-11-26" }

        XCTAssertEqual(day?.income, 500)
        XCTAssertEqual(day?.expense, 150, "same day folds into one bucket")
    }

    func test_cashflowData_excludesTransfers() {
        let txs = [
            makeTx(id: "t1", amountNative: 100_00, type: .expense, date: "2026-11-27"),
            makeTx(id: "t2", amountNative: 900_00, type: .expense, date: "2026-11-27", transferGroupId: "g1"),
            makeTx(id: "t3", amountNative: 900_00, type: .transfer, date: "2026-11-27"),
        ]

        let day = points(txs, .week).first { $0.key == "2026-11-27" }

        XCTAssertEqual(day?.expense, 100, "transfer legs must not inflate cashflow")
    }

    func test_cashflowData_monthPeriod_bucketsByWeek_clippedToTheMonth() {
        let txs = [
            makeTx(id: "t1", amountNative: 100_00, type: .expense, date: "2026-11-28"),
            makeTx(id: "t2", amountNative: 200_00, type: .expense, date: "2026-11-01"),
            makeTx(id: "outside", amountNative: 999_00, type: .expense, date: "2026-10-31"),
        ]

        let month = points(txs, .month)

        // 1 Nov is a Sunday: its week (Mon 26 Oct) is clipped to the 1st.
        XCTAssertEqual(month.map(\.key), ["2026-11-01", "2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23"])
        XCTAssertEqual(month.map(\.expense), [200, 0, 0, 0, 100], "31 October is not November")
        XCTAssertEqual(DayKey.day(month[0].end, timeZone: calendar.timeZone), "2026-11-02", "the clipped week is one day")
    }

    func test_cashflowData_yearPeriod_monthsThroughTheCurrentOne() {
        let txs = [makeTx(id: "t1", amountNative: 100_00, type: .income, date: "2026-03-15")]

        let year = points(txs, .year)

        XCTAssertEqual(year.count, 11, "January … November, December has not begun")
        XCTAssertEqual(year.first?.key, "2026-01-01")
        XCTAssertEqual(year.map(\.income), [0, 0, 100, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    func test_cashflowData_laterDatedRowGetsItsBucket() {
        // A row dated later this week still shows (buckets run through it).
        let txs = [makeTx(id: "t1", amountNative: 100_00, type: .expense, date: "2026-11-29")]

        let week = points(txs, .week)

        XCTAssertEqual(week.last?.key, "2026-11-29")
        XCTAssertEqual(week.last?.expense, 100)
        XCTAssertEqual(week.count, 7)
    }

    // MARK: - minDailySafeToSpend

    private var defaultContext: BudgetMath.CurrencyContext { ([:], [:], "RUB") }

    private func makeBudget(id: String, amount: Int64) -> Budget {
        // Fresh created_at → 30-day rolling period is current → remainingDays > 0.
        let iso = ISO8601DateFormatter().string(from: Date())
        return Budget(
            id: id, userId: "u1", amount: amount, billingPeriod: .monthly,
            createdAt: iso
        )
    }

    func test_minDailySafeToSpend_noBudgets_zero() {
        XCTAssertEqual(
            BudgetMath.minDailySafeToSpend(budgets: [], transactions: [], currencyContext: defaultContext),
            0
        )
    }

    func test_minDailySafeToSpend_takesMostRestrictiveBudget() {
        let generous = makeBudget(id: "b1", amount: 300_000_00)
        let tight = makeBudget(id: "b2", amount: 3_000_00)

        let daily = BudgetMath.minDailySafeToSpend(
            budgets: [generous, tight], transactions: [], currencyContext: defaultContext
        )

        // The tight budget dominates: 3 000 ₽ over its remaining days is
        // far below the generous one. Exact remaining days depend on today,
        // so assert the bound instead of an exact figure.
        XCTAssertGreaterThan(daily, 0)
        XCTAssertLessThanOrEqual(daily, 3_000, "min across budgets can never exceed the tight budget's whole amount")
    }

    func test_minDailySafeToSpend_neverNegative() {
        let budget = makeBudget(id: "b1", amount: 1_000_00)
        // Overspent: expense far above the limit inside the current period.
        let txs = [makeTx(id: "t1", amountNative: 50_000_00, type: .expense, date: dateStr(daysAgo: 0))]

        let daily = BudgetMath.minDailySafeToSpend(
            budgets: [budget], transactions: txs, currencyContext: defaultContext
        )

        XCTAssertEqual(daily, 0, "overspent budget clamps to zero, not negative")
    }
}
