import XCTest
@testable import AkifiIOS

/// Plain-language numbers of a budget period (budgets redesign 2026-11-29).
final class BudgetInsightsTests: XCTestCase {
    private func metrics(spent: Int64, limit: Int64, total: Int, elapsed: Int) -> BudgetMetrics {
        BudgetMetrics(
            spent: spent, effectiveLimit: limit, remaining: limit - spent,
            utilization: limit > 0 ? Int(spent * 100 / limit) : 0,
            totalDays: total, elapsedDays: elapsed, remainingDays: max(0, total - elapsed),
            safeToSpendDaily: 0, paceRatio: 1, riskLevel: .low, status: .onTrack, progressColor: "#22C55E",
            subscriptionCommitted: 0, freeRemaining: limit - spent
        )
    }

    func testTodaysPlaceInThePeriod() {
        XCTAssertEqual(BudgetInsights.elapsedFraction(metrics(spent: 0, limit: 30_000_00, total: 30, elapsed: 15)), 0.5)
        XCTAssertEqual(BudgetInsights.elapsedFraction(metrics(spent: 0, limit: 30_000_00, total: 30, elapsed: 40)), 1, "clamped")
        XCTAssertEqual(BudgetInsights.elapsedFraction(metrics(spent: 0, limit: 30_000_00, total: 0, elapsed: 0)), 0)
        XCTAssertEqual(BudgetInsights.plannedByToday(metrics(spent: 0, limit: 30_000_00, total: 30, elapsed: 10)), 10_000_00)
    }

    func testTheProjectionFollowsTodaysPace() {
        // 12 000 in 10 of 30 days → 36 000 by the end: 6 000 over 30 000.
        let fast = metrics(spent: 12_000_00, limit: 30_000_00, total: 30, elapsed: 10)
        XCTAssertEqual(BudgetInsights.projectedSpend(fast), 36_000_00)
        XCTAssertEqual(BudgetInsights.projectedOverrun(fast), 6_000_00)
        XCTAssertEqual(BudgetInsights.aheadOfPlan(fast), 2_000_00)

        let calm = metrics(spent: 5_000_00, limit: 30_000_00, total: 30, elapsed: 10)
        XCTAssertEqual(BudgetInsights.projectedSpend(calm), 15_000_00)
        XCTAssertNil(BudgetInsights.projectedOverrun(calm))
        XCTAssertEqual(BudgetInsights.aheadOfPlan(calm), -5_000_00)
    }

    func testNoProjectionWithoutAPaceOrOnceOver() {
        XCTAssertNil(BudgetInsights.projectedSpend(metrics(spent: 0, limit: 30_000_00, total: 30, elapsed: 10)), "nothing spent")
        XCTAssertNil(BudgetInsights.projectedSpend(metrics(spent: 1_000_00, limit: 30_000_00, total: 30, elapsed: 0)), "day one")
        XCTAssertNil(BudgetInsights.projectedOverrun(metrics(spent: 31_000_00, limit: 30_000_00, total: 30, elapsed: 20)),
                     "already over: the card says so itself")
    }
}
