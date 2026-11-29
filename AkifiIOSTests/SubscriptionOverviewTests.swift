import XCTest
@testable import AkifiIOS

/// The «Подписки» summary: month and year totals, this month's charged vs
/// upcoming, the next seven days and the soonest-first groups.
final class SubscriptionOverviewTests: XCTestCase {
    private let calendar = QE.calendar
    /// Friday 27 November 2026, Moscow.
    private let today = QE.now
    private let rub: BudgetMath.CurrencyContext = (accountsById: [:], fxRates: ["USD": 1, "RUB": 100], baseCode: "RUB")

    private func sub(
        _ id: String, _ name: String, _ kopecks: Int64, currency: String = "RUB", period: BillingPeriod = .monthly,
        start: String, next: String?, status: SubscriptionTrackerStatus = .active
    ) -> SubscriptionTracker {
        SubscriptionTracker(id: id, userId: QE.me, serviceName: name, amount: kopecks, currency: currency,
                            billingPeriod: period, startDate: start, nextPaymentDate: next, status: status)
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: today))!
    }

    func testTotalsPerMonthAndYearInTheBaseCurrency() {
        let overview = SubscriptionOverview.make([
            sub("n", "Netflix", 799_00, start: "2026-10-09", next: "2026-12-09"),
            sub("g", "ChatGPT", 20_00, currency: "USD", start: "2026-10-01", next: "2026-12-01"),
            sub("y", "Яндекс Плюс", 3_588_00, period: .yearly, start: "2026-03-01", next: "2027-03-01"),
            sub("p", "Okko", 399_00, start: "2026-10-10", next: "2026-12-10", status: .paused),
            sub("a", "Иви", 399_00, start: "2026-09-10", next: "2026-10-10", status: .cancelled),
        ], currency: rub, today: today, calendar: calendar)

        XCTAssertEqual(overview.activeCount, 3, "paused and archived are not counted")
        // 799 + $20 (= 2 000 ₽) + 3 588 / 12 (= 299) per month.
        XCTAssertEqual(overview.monthlyBase, 3_098_00)
        // 799 × 12 + 2 000 × 12 + 3 588.
        XCTAssertEqual(overview.yearlyBase, 37_176_00)
        XCTAssertEqual(overview.paused.map(\.id), ["p"])
        XCTAssertEqual(overview.archived.map(\.id), ["a"])
    }

    func testGroupsGoSoonestFirstWithTheirTotals() {
        let overview = SubscriptionOverview.make([
            sub("later", "Яндекс Плюс", 3_588_00, period: .yearly, start: "2026-03-01", next: "2027-03-01"),
            sub("month", "Netflix", 799_00, start: "2026-11-09", next: "2026-12-09"),
            sub("soon2", "Spotify", 299_00, start: "2026-10-30", next: "2026-11-30"),
            sub("soon1", "iCloud+", 99_00, start: "2026-10-28", next: "2026-11-28"),
            sub("overdue", "Wink", 349_00, start: "2026-10-25", next: "2026-11-25"),
        ], currency: rub, today: today, calendar: calendar)

        XCTAssertEqual(overview.groups.map(\.horizon), [.soon, .month, .later])
        XCTAssertEqual(overview.groups[0].items.map(\.id), ["overdue", "soon1", "soon2"], "an overdue charge is the soonest")
        XCTAssertEqual(overview.groups[0].totalBase, 747_00)
        XCTAssertEqual(overview.groups[1].items.map(\.id), ["month"])
        XCTAssertEqual(overview.groups[2].items.map(\.id), ["later"])
    }

    func testThisMonthSplitsChargedFromUpcoming() {
        let overview = SubscriptionOverview.make([
            // Charged on 5 Nov; next is 5 Dec.
            sub("done", "Netflix", 799_00, start: "2026-10-05", next: "2026-12-05"),
            // Still to come on 29 Nov.
            sub("left", "Spotify", 299_00, start: "2026-10-29", next: "2026-11-29"),
            // Weekly on Mondays from 2 Nov: 2, 9, 16, 23 charged, 30 to come.
            sub("weekly", "Кофе", 100_00, period: .weekly, start: "2026-11-02", next: "2026-11-30"),
            // Overdue since 25 Nov: owed, not charged.
            sub("overdue", "Wink", 349_00, start: "2026-10-25", next: "2026-11-25"),
        ], currency: rub, today: today, calendar: calendar)

        XCTAssertEqual(overview.monthChargedBase, 799_00 + 4 * 100_00)
        XCTAssertEqual(overview.monthUpcomingBase, 299_00 + 100_00 + 349_00)
        XCTAssertEqual(overview.monthTotalBase, overview.monthChargedBase + overview.monthUpcomingBase)
    }

    func testALegacyStartDateStillCountsThePastChargesOfTheMonth() {
        // `start_date` is the day it was added (20 Oct), off the schedule of
        // the next charge (5 Dec): the anchor is then 5 Dec, and 5 Nov was
        // still charged. One added on 20 Nov never paid on 5 Nov.
        let overview = SubscriptionOverview.make([
            sub("legacy", "Netflix", 799_00, start: "2026-10-20", next: "2026-12-05"),
            sub("new", "Spotify", 299_00, start: "2026-11-20", next: "2026-12-05"),
        ], currency: rub, today: today, calendar: calendar)
        XCTAssertEqual(overview.monthChargedBase, 799_00)
        XCTAssertEqual(overview.monthUpcomingBase, 0)
    }

    func testTheNextSevenDaysDayByDay() {
        let overview = SubscriptionOverview.make([
            sub("sat", "iCloud+", 99_00, start: "2026-10-28", next: "2026-11-28"),
            sub("mon", "Spotify", 299_00, start: "2026-10-30", next: "2026-11-30"),
            sub("overdue", "Wink", 349_00, start: "2026-10-25", next: "2026-11-25"),
            sub("far", "Netflix", 799_00, start: "2026-11-09", next: "2026-12-09"),
            sub("paused", "Okko", 399_00, start: "2026-10-28", next: "2026-11-28", status: .paused),
        ], currency: rub, today: today, calendar: calendar)

        XCTAssertEqual(overview.week.count, 7)
        XCTAssertEqual(overview.week.map(\.date), (0..<7).map(day))
        XCTAssertEqual(overview.week[0].subscriptionIds, ["overdue"], "an overdue charge shows today")
        XCTAssertEqual(overview.week[1].subscriptionIds, ["sat"])
        XCTAssertEqual(overview.week[3].subscriptionIds, ["mon"])
        XCTAssertTrue(overview.week[2].subscriptionIds.isEmpty)
        XCTAssertEqual(overview.weekTotalBase, 99_00 + 299_00 + 349_00, "a paused one never charges")
    }

    func testAWeeklySubscriptionChargesEveryWeekOfTheWindow() {
        let overview = SubscriptionOverview.make([
            sub("w", "Кофе", 100_00, period: .weekly, start: "2026-11-02", next: "2026-11-30"),
        ], currency: rub, today: day(3), calendar: calendar)   // Monday 30 Nov
        XCTAssertEqual(overview.week.filter { !$0.subscriptionIds.isEmpty }.count, 1, "7 days hold one weekly charge")
        XCTAssertEqual(overview.week[0].subscriptionIds, ["w"])
    }

    func testNothingActiveIsAnEmptyOverview() {
        let overview = SubscriptionOverview.make([], currency: rub, today: today, calendar: calendar)
        XCTAssertEqual(overview.activeCount, 0)
        XCTAssertEqual(overview.monthlyBase, 0)
        XCTAssertTrue(overview.groups.isEmpty)
        XCTAssertEqual(overview.week.count, 7)
        XCTAssertEqual(overview.weekTotalBase, 0)
    }
}
