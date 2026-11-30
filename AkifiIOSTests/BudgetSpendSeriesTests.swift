import XCTest
@testable import AkifiIOS

/// The budget screen's chart line (`BudgetSpendSeries`): spending added up
/// by day, in the budget's currency, ending at the budget's own total — or
/// saying why it doesn't.
final class BudgetSpendSeriesTests: XCTestCase {

    private let rub: BudgetMath.CurrencyContext = (
        ["acc-rub": account("acc-rub", "rub"), "acc-usd": account("acc-usd", "usd")],
        ["USD": 1, "RUB": 90],
        "RUB"
    )
    private let november = (start: day("2026-11-01"), end: day("2026-11-30"))

    private func series(
        _ rows: [Transaction],
        external: [BudgetMath.ExternalSpendRow] = [],
        today: String = "2026-11-04",
        expected: Int64,
        currency: String = "RUB",
        period: (start: Date, end: Date)? = nil
    ) -> BudgetSpendSeries.Series {
        BudgetSpendSeries.make(
            rows: rows, externalRows: external, budgetCurrency: currency,
            currencyContext: rub, period: period ?? november, today: day(today), expectedTotal: expected
        )
    }

    // MARK: - The line

    func testAddsUpByDayWithEveryDayPresent() {
        let rows = [
            tx("a", 100_00, on: "2026-11-01"),
            tx("b", 200_00, on: "2026-11-03"),
            tx("c", 50_00, on: "2026-11-03"),
        ]
        let s = series(rows, expected: 350_00)

        XCTAssertEqual(s.points.map(\.cumulative), [100_00, 100_00, 350_00, 350_00], "through today, quiet days flat")
        XCTAssertEqual(s.points.map(\.spent), [100_00, 0, 250_00, 0])
        XCTAssertEqual(s.points.first?.day, day("2026-11-01"))
        XCTAssertEqual(s.points.last?.day, day("2026-11-04"))
        XCTAssertEqual(s.total, 350_00)
        XCTAssertEqual(s.reconciliation, .exact)
        XCTAssertEqual(s.rowCount, 3)
    }

    func testConvertsAmountNativeFromTheAccountCurrency() {
        // ADR-001: 10 $ on a dollar account is 900 ₽ in a rouble budget. The
        // legacy `amount` / `currency` label (999 €) is never read.
        let dollars = Transaction(
            id: "usd", userId: "u1", accountId: "acc-usd",
            amount: 999_00, amountNative: 10_00, currency: "EUR",
            description: nil, categoryId: "food", type: .expense, date: "2026-11-02",
            merchantName: nil, merchantFuzzy: nil, transferGroupId: nil, status: nil, createdAt: nil, updatedAt: nil
        )
        let s = series([dollars], expected: 900_00)

        XCTAssertEqual(s.total, 900_00)
        XCTAssertEqual(s.reconciliation, .exact)
    }

    func testEndsWhereSpentAmountEnds() {
        // The line and `BudgetMath.spentAmount` sum the same rows the same way.
        let budget = Budget(id: "b", userId: "u1", amount: 30_000_00, billingPeriod: .monthly, currency: "RUB")
        let all = [
            tx("a", 1_000_00, on: "2026-11-01"),
            tx("b", 5_00, on: "2026-11-02", account: "acc-usd"),
            tx("c", 700_00, on: "2026-10-31"),
            tx("d", 300_00, on: "2026-11-03", type: .income),
        ]
        let rows = BudgetMath.matchingTransactions(budget: budget, transactions: all, period: november)
        let spent = BudgetMath.spentAmount(budget: budget, transactions: all, period: november, currencyContext: rub)
        let s = series(rows, expected: spent)

        XCTAssertEqual(spent, 1_450_00)
        XCTAssertEqual(s.total, spent)
        XCTAssertEqual(s.reconciliation, .exact)
    }

    func testIgnoresRowsOutsideThePeriod() {
        let s = series([tx("before", 1_00, on: "2026-10-31"), tx("in", 2_00, on: "2026-11-02"), tx("after", 4_00, on: "2026-12-01")],
                       expected: 2_00)
        XCTAssertEqual(s.total, 2_00)
        XCTAssertEqual(s.rowCount, 1)
    }

    func testARowBookedAheadExtendsTheLinePastToday() {
        // `spent` counts it, so the line must reach it.
        let s = series([tx("a", 100_00, on: "2026-11-02"), tx("rent", 500_00, on: "2026-11-07")], expected: 600_00)

        XCTAssertEqual(s.points.last?.day, day("2026-11-07"))
        XCTAssertEqual(s.total, 600_00)
    }

    func testAPastPeriodRunsToItsEnd() {
        let october = (start: day("2026-10-01"), end: day("2026-10-31"))
        let s = series([tx("a", 100_00, on: "2026-10-05")], today: "2026-11-04", expected: 100_00, period: october)

        XCTAssertEqual(s.points.count, 31)
        XCTAssertEqual(s.points.last?.day, day("2026-10-31"))
    }

    func testAPeriodThatHasNotBegunHasNoLine() {
        let december = (start: day("2026-12-01"), end: day("2026-12-31"))
        let s = series([], today: "2026-11-04", expected: 0, period: december)
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertEqual(s.reconciliation, .exact)
    }

    // MARK: - Partner rows and the server's total

    func testPartnerRowsAreOnTheLineByTheirDate() {
        let partner = [BudgetMath.ExternalSpendRow(txId: "p1", amountNative: 20, currency: "usd", txDate: "2026-11-02")]
        let s = series([tx("a", 100_00, on: "2026-11-01")], external: partner, expected: 1_900_00)

        XCTAssertEqual(s.points.map(\.cumulative), [100_00, 1_900_00, 1_900_00, 1_900_00])
        XCTAssertEqual(s.reconciliation, .exact)
        XCTAssertEqual(s.rowCount, 2)
    }

    func testTheServerCountingMoreIsUndatedSpending() {
        // A member's 1 200 ₽ from an account this phone can't see: the line
        // stays at what it can date, the difference is reported.
        let s = series([tx("a", 3_000_00, on: "2026-11-02")], expected: 4_200_00)

        XCTAssertEqual(s.total, 3_000_00)
        XCTAssertEqual(s.reconciliation, .undated(1_200_00))
    }

    func testStalePartnerRowsTheTotalCannotHoldAreLeftOut() {
        // The partner deleted it; the server's total no longer has it.
        let stale = [BudgetMath.ExternalSpendRow(txId: "p1", amountNative: 800, currency: "RUB", txDate: "2026-11-03")]
        let s = series([tx("a", 1_000_00, on: "2026-11-01")], external: stale, expected: 1_000_00)

        XCTAssertEqual(s.total, 1_000_00)
        XCTAssertEqual(s.reconciliation, .exact)
        XCTAssertEqual(s.rowCount, 1)
    }

    func testRowsTheServerHasNotCountedYetAreAhead() {
        let s = series([tx("a", 1_000_00, on: "2026-11-01"), tx("new", 500_00, on: "2026-11-04")], expected: 1_000_00)

        XCTAssertEqual(s.total, 1_500_00)
        XCTAssertEqual(s.reconciliation, .ahead(500_00))
    }

    func testRoundingNoiseIsAbsorbedSoTheLineEndsAtTheTotal() {
        // Two converted rows may be a kopeck off the server's single sum.
        let s = series([tx("a", 100_00, on: "2026-11-01"), tx("b", 100_00, on: "2026-11-02")], expected: 200_01)

        XCTAssertEqual(s.reconciliation, .exact)
        XCTAssertEqual(s.total, 200_01)
        XCTAssertEqual(s.points.last?.spent, 1, "today takes the kopeck")
    }

    // MARK: - Plan and count

    func testThePlanMatchesBudgetInsights() {
        let planned = BudgetSpendSeries.planned(limit: 30_000_00, period: november, through: day("2026-11-10"))
        let metrics = BudgetMath.assemble(limit: 30_000_00, carryIn: 0, spent: 0, subscriptionCommitted: 0,
                                          period: november, today: day("2026-11-10"))

        XCTAssertEqual(planned, 10_000_00)
        XCTAssertEqual(planned, BudgetInsights.plannedByToday(metrics))
        XCTAssertEqual(BudgetSpendSeries.planned(limit: 30_000_00, period: november, through: day("2026-11-30")), 30_000_00)
    }

    func testPlanComparisonSaysAheadOrBehindInPlainWords() {
        func metrics(spent: Int64, today: String) -> BudgetMetrics {
            BudgetMath.assemble(limit: 30_000_00, carryIn: 0, spent: spent, subscriptionCommitted: 0,
                                period: november, today: day(today))
        }
        // Plan by the 10th: 10 000.
        XCTAssertEqual(BudgetSpendSeries.planComparison(metrics(spent: 12_000_00, today: "2026-11-10")), .over(2_000_00))
        XCTAssertEqual(BudgetSpendSeries.planComparison(metrics(spent: 8_800_00, today: "2026-11-10")), .under(1_200_00))
        XCTAssertEqual(BudgetSpendSeries.planComparison(metrics(spent: 10_200_00, today: "2026-11-10")), .onPlan, "within 1 % of the limit")
        XCTAssertNil(BudgetSpendSeries.planComparison(metrics(spent: 31_000_00, today: "2026-11-10")), "over the limit: no plan talk")
        XCTAssertNil(BudgetSpendSeries.planComparison(metrics(spent: 1_000_00, today: "2026-12-02")), "period over")
    }

    func testOperationCountIsTheServersWhileItsAnswerIsCurrent() {
        let s = series([tx("a", 1_00, on: "2026-11-01")], expected: 1_00)

        XCTAssertEqual(BudgetSpendSeries.operationCount(series: s, source: .server, serverCount: 7), 7)
        XCTAssertEqual(BudgetSpendSeries.operationCount(series: s, source: .serverAdjusted, serverCount: 7), 1)
        XCTAssertEqual(BudgetSpendSeries.operationCount(series: s, source: .local, serverCount: nil), 1)
    }
}

// MARK: - Fixtures

private func day(_ s: String) -> Date {
    AppDateFormatters.isoDate.date(from: s)!
}

private func account(_ id: String, _ currency: String) -> Account {
    Account(id: id, userId: "u1", name: id, icon: "💳", color: "#000000", initialBalance: 0, currency: currency)
}

private func tx(_ id: String, _ native: Int64, on date: String, account: String = "acc-rub",
                category: String? = "food", type: TransactionType = .expense) -> Transaction {
    Transaction(
        id: id, userId: "u1", accountId: account,
        amount: native, amountNative: native, currency: nil,
        description: nil, categoryId: category, type: type, date: date,
        merchantName: nil, merchantFuzzy: nil, transferGroupId: nil, status: nil, createdAt: nil, updatedAt: nil
    )
}
