import XCTest
@testable import AkifiIOS

/// The «Бюджеты» list after the budgets redesign (2026-11-29): the one
/// summary card over the list and the words of a budget card.
final class BudgetListRedesignTests: XCTestCase {

    // MARK: - Factories

    private let rub: BudgetMath.CurrencyContext = ([:], [:], "RUB")

    private func budget(_ id: String, period: BillingPeriod = .monthly, currency: String? = "RUB") -> Budget {
        Budget(id: id, userId: "me", amount: 30_000_00, billingPeriod: period, currency: currency)
    }

    /// Metrics through `BudgetMath.assemble`, the formulas the server
    /// mirrors — status, colour and «можно тратить в день» included.
    private func metrics(
        spent: Int64, limit: Int64, subscriptions: Int64 = 0,
        total: Int = 30, elapsed: Int = 20
    ) -> BudgetMetrics {
        let cal = BudgetMath.calendar
        let start = cal.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let end = cal.date(byAdding: .day, value: total - 1, to: start)!
        let today = cal.date(byAdding: .day, value: elapsed - 1, to: start)!
        return BudgetMath.assemble(
            limit: limit, carryIn: 0, spent: spent, subscriptionCommitted: subscriptions,
            period: (start, end), today: today
        )
    }

    // MARK: - Summary card

    func testSummary_spentOverspentAndCounts() throws {
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("over"), budget("near"), budget("calm")],
            metrics: [
                metrics(spent: 6_000_00, limit: 5_000_00),      // over by 1 000
                metrics(spent: 9_200_00, limit: 10_000_00),     // 92 % — near the limit
                metrics(spent: 2_000_00, limit: 20_000_00),     // on track
            ],
            currencyContext: rub
        ))
        XCTAssertEqual(s.limit, 35_000_00)
        XCTAssertEqual(s.spent, 17_200_00)
        XCTAssertEqual(s.remaining, 17_800_00)
        XCTAssertEqual(s.overspent, 0, "one budget over is not the whole set over")
        XCTAssertEqual(s.counts, BudgetOverview.StatusCounts(onTrack: 1, warning: 0, nearLimit: 1, overLimit: 1))
    }

    func testSummary_overspentWhenAllLimitsAreRunOver() throws {
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("a"), budget("b")],
            metrics: [metrics(spent: 12_000_00, limit: 5_000_00), metrics(spent: 4_000_00, limit: 5_000_00)],
            currencyContext: rub
        ))
        XCTAssertEqual(s.remaining, 0)
        XCTAssertEqual(s.overspent, 6_000_00)
        XCTAssertEqual(s.perDay, 0, "nothing left overall — no daily figure, whatever one budget still has")
    }

    /// The daily figure is every budget's own (the server's) added up —
    /// 10 days left: (8 000 − 2 000) / 10 + (5 000 − 0) / 10.
    func testSummary_perDayAddsEachBudgetsAllowance() throws {
        let a = metrics(spent: 2_000_00, limit: 8_000_00, total: 30, elapsed: 21)
        let b = metrics(spent: 0, limit: 5_000_00, total: 30, elapsed: 21)
        XCTAssertEqual(a.remainingDays, 10)
        let s = try XCTUnwrap(BudgetOverview.summary(budgets: [budget("a"), budget("b")], metrics: [a, b], currencyContext: rub))
        XCTAssertEqual(s.perDay, a.safeToSpendDaily + b.safeToSpendDaily)
        XCTAssertEqual(s.perDay, 1_100_00)
        XCTAssertEqual(s.daysLeft, 10)
    }

    /// An over-limit budget eats into what is left overall: the daily
    /// figure never promises more than remaining / days.
    func testSummary_perDayNeverExceedsWhatIsLeft() throws {
        let over = metrics(spent: 9_000_00, limit: 2_000_00, total: 30, elapsed: 21)   // 7 000 over
        let calm = metrics(spent: 0, limit: 10_000_00, total: 30, elapsed: 21)         // 1 000 a day
        let s = try XCTUnwrap(BudgetOverview.summary(budgets: [budget("o"), budget("c")], metrics: [over, calm], currencyContext: rub))
        XCTAssertEqual(s.remaining, 3_000_00)
        XCTAssertEqual(s.perDay, 300_00, "3 000 left over 10 days, not the calm budget's 1 000")
    }

    /// ADR-001: the daily figures are converted to base before summing.
    func testSummary_perDayConvertsEachBudgetToBase() throws {
        let ctx: BudgetMath.CurrencyContext = ([:], ["USD": 1, "RUB": 100], "RUB")
        let usd = metrics(spent: 0, limit: 100_00, total: 10, elapsed: 1)     // $10 a day
        let rubBudget = metrics(spent: 0, limit: 10_000_00, total: 10, elapsed: 1) // 1 000 ₽ a day
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("usd", currency: "USD"), budget("rub")],
            metrics: [usd, rubBudget], currencyContext: ctx
        ))
        XCTAssertEqual(s.limit, 20_000_00)
        XCTAssertEqual(s.perDay, 2_000_00, "$10 = 1 000 ₽ plus 1 000 ₽")
    }

    func testSummary_segmentsShareTheBarAndFillAsSpent() throws {
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("small"), budget("big")],
            metrics: [metrics(spent: 3_000_00, limit: 2_000_00), metrics(spent: 3_000_00, limit: 6_000_00)],
            currencyContext: rub
        ))
        XCTAssertEqual(s.segments.map(\.id), ["small", "big"], "the list's order")
        XCTAssertEqual(s.segments.map(\.share), [0.25, 0.75])
        XCTAssertEqual(s.segments.map(\.filled), [1, 0.5], "an over-limit budget fills its whole segment, no more")
        XCTAssertEqual(s.segments.map(\.share).reduce(0, +), 1, accuracy: 1e-9)
    }

    // MARK: - Budget card

    func testCard_leadsWithWhatIsLeftAndPerDay() {
        let m = metrics(spent: 4_734_00, limit: 8_000_00, total: 30, elapsed: 29)
        let card = BudgetOverview.cardOutlook(m)
        XCTAssertFalse(card.isOver)
        XCTAssertEqual(card.amount, 3_266_00)
        XCTAssertEqual(card.perDay, 1_633_00)
        XCTAssertEqual(card.daysLeft, 2)
        XCTAssertEqual(try XCTUnwrap(card.today), 29.0 / 30.0, accuracy: 1e-9)
        XCTAssertNil(card.projectedSpend, "calm pace — no forecast")
        XCTAssertNil(card.projectedOverrun)
    }

    func testCard_overTheLimitSaysByHowMuch() {
        let card = BudgetOverview.cardOutlook(metrics(spent: 9_200_00, limit: 8_000_00))
        XCTAssertTrue(card.isOver)
        XCTAssertTrue(card.isSpentOut)
        XCTAssertEqual(card.amount, 1_200_00, "the overspend, not the server's floored remaining (0)")
        XCTAssertNil(card.perDay)
        XCTAssertNil(card.projectedOverrun, "over already says it all")
    }

    func testCard_exactlyAtTheLimitIsSpentOutNotOver() {
        let card = BudgetOverview.cardOutlook(metrics(spent: 8_000_00, limit: 8_000_00))
        XCTAssertFalse(card.isOver)
        XCTAssertTrue(card.isSpentOut)
        XCTAssertEqual(card.amount, 0)
        XCTAssertNil(card.perDay)
    }

    /// 6 000 of 8 000 in 10 of 30 days → ≈ 18 000 by the end, 10 000 over.
    func testCard_forecastOnlyWhenThePaceRunsOver() {
        let fast = BudgetOverview.cardOutlook(metrics(spent: 6_000_00, limit: 8_000_00, total: 30, elapsed: 10))
        XCTAssertEqual(fast.projectedSpend, 18_000_00)
        XCTAssertEqual(fast.projectedOverrun, 10_000_00)

        let calm = BudgetOverview.cardOutlook(metrics(spent: 1_000_00, limit: 8_000_00, total: 30, elapsed: 10))
        XCTAssertNil(calm.projectedSpend)
        XCTAssertNil(calm.projectedOverrun)
    }

    /// Subscriptions can take the whole rest: money is left, but nothing
    /// to spend per day — the card then only says how many days are left.
    func testCard_noPerDayWhenSubscriptionsReserveTheRest() {
        let card = BudgetOverview.cardOutlook(metrics(spent: 5_000_00, limit: 8_000_00, subscriptions: 3_000_00))
        XCTAssertEqual(card.amount, 3_000_00)
        XCTAssertNil(card.perDay)
        XCTAssertNotNil(card.daysLeft)
    }

    func testCard_noTodayMarkerOnAOneDayOrFinishedPeriod() {
        XCTAssertNil(BudgetOverview.cardOutlook(metrics(spent: 0, limit: 1_000_00, total: 1, elapsed: 1)).today)
        let finished = metrics(spent: 100_00, limit: 1_000_00, total: 30, elapsed: 31)
        XCTAssertEqual(finished.remainingDays, 0)
        let card = BudgetOverview.cardOutlook(finished)
        XCTAssertNil(card.today)
        XCTAssertNil(card.daysLeft)
        XCTAssertNil(card.perDay)
    }
}
