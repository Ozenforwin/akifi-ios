import XCTest
@testable import AkifiIOS

/// The budget form's history, amount suggestions, per-day split and
/// suggested name (`BudgetSuggestion`, budgets redesign 2026-11-29).
final class BudgetSuggestionTests: XCTestCase {

    private let cal = BudgetMath.calendar

    /// Sunday 2026-11-29, noon local.
    private var now: Date { day(2026, 11, 29) }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func key(_ date: Date) -> String { AppDateFormatters.isoDate.string(from: date) }

    private func daysAgo(_ n: Int) -> String {
        key(cal.date(byAdding: .day, value: -n, to: now)!)
    }

    private func category(_ id: String, _ name: String, user: String = "u1") -> AkifiIOS.Category {
        AkifiIOS.Category(id: id, userId: user, accountId: nil, name: name, icon: "🛒",
                          color: "#4ADE80", type: .expense, isActive: true, createdAt: nil)
    }

    private func tx(
        _ id: String,
        _ amountNative: Int64,
        on date: String,
        category: String? = "food",
        type: TransactionType = .expense,
        account: String = "rub-acc",
        user: String = "u1",
        legacyAmount: Int64? = nil,
        transferGroup: String? = nil
    ) -> Transaction {
        Transaction(id: id, userId: user, accountId: account, amount: legacyAmount ?? amountNative,
                    amountNative: amountNative, currency: "RUB", description: nil, categoryId: category,
                    type: type, date: date, merchantName: nil, merchantFuzzy: nil,
                    transferGroupId: transferGroup, status: nil, createdAt: nil, updatedAt: nil)
    }

    private let accounts: [String: Account] = [
        "rub-acc": Account(id: "rub-acc", userId: "u1", name: "Карта", icon: "💳", color: "#000", initialBalance: 0, currency: "rub"),
        "usd-acc": Account(id: "usd-acc", userId: "u1", name: "USD", icon: "💵", color: "#000", initialBalance: 0, currency: "usd"),
        "partner-acc": Account(id: "partner-acc", userId: "u2", name: "Партнёр", icon: "💳", color: "#000", initialBalance: 0, currency: "rub"),
    ]

    private var context: BudgetMath.CurrencyContext { (accounts, ["USD": 1, "RUB": 80], "RUB") }

    private let categories = [
        AkifiIOS.Category(id: "food", userId: "u1", accountId: nil, name: "Продукты", icon: "🛒",
                          color: "#4ADE80", type: .expense, isActive: true, createdAt: nil),
        AkifiIOS.Category(id: "cafe", userId: "u1", accountId: nil, name: "Кафе", icon: "☕",
                          color: "#FB923C", type: .expense, isActive: true, createdAt: nil),
    ]

    private func draft(
        categories: [String] = ["food"],
        accounts: [String] = [],
        period: BillingPeriod = .monthly,
        currency: String = "RUB",
        customStart: Date? = nil,
        customEnd: Date? = nil,
        createdAt: String? = nil,
        isNew: Bool = true
    ) -> BudgetSuggestion.Draft {
        BudgetSuggestion.Draft(ownerId: "u1", categoryIds: categories, accountIds: accounts, period: period,
                               currency: currency, customStart: customStart, customEnd: customEnd,
                               createdAt: createdAt, isNew: isNew)
    }

    private func history(_ draft: BudgetSuggestion.Draft, _ transactions: [Transaction],
                         external: [BudgetMath.ExternalSpendRow] = []) -> BudgetSuggestion.History {
        BudgetSuggestion.history(
            draft: draft, transactions: transactions, categories: categories, externalRows: external,
            currencyContext: context, members: ["u1"], now: now
        )
    }

    // MARK: - Periods

    func test_newMonthlyBudget_looksAtThe30DayWindowsBeforeToday() {
        let budget = BudgetSuggestion.budget(for: draft(), now: now)
        let current = BudgetMath.currentPeriod(for: budget, now: now)
        XCTAssertEqual(key(current.start), "2026-11-29", "a new monthly budget starts today")

        let periods = BudgetSuggestion.previousPeriods(for: budget, now: now)
        XCTAssertEqual(periods.map { key($0.start) }, ["2026-10-30", "2026-09-30", "2026-08-31"])
        XCTAssertEqual(periods.map { key($0.end) }, ["2026-11-28", "2026-10-29", "2026-09-29"])
    }

    func test_editedMonthlyBudget_keepsItsOwnWindows() {
        // Created 2026-05-06: the current window is 2026-11-02 … 2026-12-01.
        let budget = BudgetSuggestion.budget(for: draft(createdAt: "2026-05-06T12:00:00+00:00", isNew: false), now: now)
        let periods = BudgetSuggestion.previousPeriods(for: budget, now: now, count: 2)
        XCTAssertEqual(periods.map { key($0.start) }, ["2026-10-03", "2026-09-03"])
        XCTAssertEqual(periods.map { key($0.end) }, ["2026-11-01", "2026-10-02"])
    }

    func test_legacyMonthlyBudget_withoutCreatedAt_usesCalendarMonths() {
        // Editing a row without `created_at`: its card counts calendar
        // months, and so does the form — not 30 days from today.
        let legacy = BudgetSuggestion.budget(for: draft(createdAt: nil, isNew: false), now: now)
        XCTAssertNil(legacy.createdAt)
        XCTAssertEqual(key(BudgetSuggestion.currentWindow(for: draft(isNew: false), now: now).start), "2026-11-01")
        let periods = BudgetSuggestion.previousPeriods(for: legacy, now: now, count: 2)
        XCTAssertEqual(periods.map { key($0.start) }, ["2026-10-01", "2026-09-01"])
        XCTAssertEqual(periods.map { key($0.end) }, ["2026-10-31", "2026-09-30"])
    }

    func test_weeklyQuarterlyYearly_previousFullPeriods() {
        let weekly = BudgetSuggestion.previousPeriods(for: BudgetSuggestion.budget(for: draft(period: .weekly), now: now), now: now, count: 2)
        // Sunday 29 Nov is in the week of Monday 23 Nov.
        XCTAssertEqual(weekly.map { key($0.start) }, ["2026-11-16", "2026-11-09"])
        XCTAssertEqual(weekly.map { key($0.end) }, ["2026-11-22", "2026-11-15"])

        let quarterly = BudgetSuggestion.previousPeriods(for: BudgetSuggestion.budget(for: draft(period: .quarterly), now: now), now: now, count: 2)
        XCTAssertEqual(quarterly.map { key($0.start) }, ["2026-07-01", "2026-04-01"])
        XCTAssertEqual(quarterly.map { key($0.end) }, ["2026-09-30", "2026-06-30"])

        let yearly = BudgetSuggestion.previousPeriods(for: BudgetSuggestion.budget(for: draft(period: .yearly), now: now), now: now, count: 1)
        XCTAssertEqual(yearly.map { key($0.start) }, ["2025-01-01"])
        XCTAssertEqual(yearly.map { key($0.end) }, ["2025-12-31"])
    }

    func test_customRangeAhead_looksAtTheSameNumberOfDaysBeforeToday() {
        // 10 days in December → the 10 days ending yesterday, then the 10 before.
        let d = draft(period: .custom, customStart: day(2026, 12, 20), customEnd: day(2026, 12, 29))
        let periods = BudgetSuggestion.previousPeriods(for: BudgetSuggestion.budget(for: d, now: now), now: now, count: 2)
        XCTAssertEqual(periods.map { key($0.start) }, ["2026-11-19", "2026-11-09"])
        XCTAssertEqual(periods.map { key($0.end) }, ["2026-11-28", "2026-11-18"])
    }

    func test_customRangeUnderway_looksBeforeItsStart() {
        let d = draft(period: .custom, customStart: day(2026, 11, 25), customEnd: day(2026, 12, 4))
        let periods = BudgetSuggestion.previousPeriods(for: BudgetSuggestion.budget(for: d, now: now), now: now, count: 1)
        XCTAssertEqual(periods.map { key($0.start) }, ["2026-11-15"])
        XCTAssertEqual(periods.map { key($0.end) }, ["2026-11-24"])
    }

    // MARK: - History

    func test_history_countsOnlyThePickedCategoriesExpenses() {
        let transactions = [
            tx("a", 5_000_00, on: daysAgo(5)),                                  // last window
            tx("b", 2_340_00, on: daysAgo(20)),                                 // last window
            tx("c", 9_000_00, on: daysAgo(10), category: "cafe"),               // other category
            tx("d", 50_000_00, on: daysAgo(3), type: .income),                  // income
            tx("e", 1_000_00, on: daysAgo(4), transferGroup: "t1"),            // transfer leg
            tx("f", 700_00, on: daysAgo(0)),                                    // today: current window
            tx("old", 1_00, on: daysAgo(31), category: "cafe"),                 // history reaches back
        ]
        let h = history(draft(), transactions)
        XCTAssertEqual(h.lastPeriod, 7_340_00)
        XCTAssertNil(h.average, "one covered period gives no average")
    }

    func test_history_noCategoryPicked_countsEveryExpense() {
        let transactions = [
            tx("a", 5_000_00, on: daysAgo(5)),
            tx("c", 2_000_00, on: daysAgo(10), category: "cafe"),
            tx("n", 340_00, on: daysAgo(12), category: nil),
            tx("old", 0, on: daysAgo(30)),
        ]
        XCTAssertEqual(history(draft(categories: []), transactions).lastPeriod, 7_340_00)
    }

    func test_history_averagesTheCoveredPeriods() {
        let transactions = [
            tx("1", 7_000_00, on: daysAgo(10)),   // window 1: 30…1 days ago
            tx("2", 9_000_00, on: daysAgo(40)),   // window 2: 60…31
            tx("3", 8_000_00, on: daysAgo(70)),   // window 3: 90…61
            tx("first", 1_00, on: daysAgo(95), category: "cafe"),
        ]
        let h = history(draft(), transactions)
        XCTAssertEqual(h.lastPeriod, 7_000_00)
        XCTAssertEqual(h.average, 8_000_00)
        XCTAssertEqual(h.averagePeriods, 3)
    }

    func test_history_skipsPeriodsBeforeTheUserStarted() {
        // Records start 45 days ago: window 2 (60…31 days ago) is half
        // empty and must not drag the average down.
        let transactions = [
            tx("1", 7_000_00, on: daysAgo(10)),
            tx("2", 3_000_00, on: daysAgo(40)),
            tx("first", 1_00, on: daysAgo(45), category: "cafe"),
        ]
        let h = history(draft(), transactions)
        XCTAssertEqual(h.lastPeriod, 7_000_00)
        XCTAssertNil(h.average)
    }

    func test_history_noRecordsBeforeTheLastPeriod_isEmpty() {
        let transactions = [tx("1", 7_000_00, on: daysAgo(10))]
        XCTAssertEqual(history(draft(), transactions), .empty)
        XCTAssertEqual(history(draft(), []), .empty)
    }

    func test_history_convertsAmountNativeFromTheAccountCurrency() {
        // ADR-001: $10 on a USD account is 800 ₽ in a RUB budget, and the
        // legacy `amount` label is never read.
        let transactions = [
            tx("usd", 10_00, on: daysAgo(5), account: "usd-acc", legacyAmount: 999_999_00),
            tx("rub", 200_00, on: daysAgo(6), legacyAmount: 1),
            tx("old", 0, on: daysAgo(31)),
        ]
        XCTAssertEqual(history(draft(), transactions).lastPeriod, 1_000_00)
        // The same spend in a USD budget: $10 + 200 ₽ / 80 = $12.50.
        XCTAssertEqual(history(draft(currency: "USD"), transactions).lastPeriod, 12_50)
    }

    func test_history_respectsLinkedAccountsAndMembers() {
        let transactions = [
            tx("mine", 1_000_00, on: daysAgo(5)),
            tx("usd", 10_00, on: daysAgo(5), account: "usd-acc"),
            // A partner's row: not mine, on an account the draft doesn't link.
            tx("partner", 5_000_00, on: daysAgo(5), account: "partner-acc", user: "u2"),
            tx("old", 0, on: daysAgo(31)),
        ]
        XCTAssertEqual(history(draft(), transactions).lastPeriod, 1_800_00)
        // Linking the partner's account counts every row on it.
        XCTAssertEqual(history(draft(accounts: ["partner-acc"]), transactions).lastPeriod, 5_000_00)
    }

    func test_history_addsPartnerRowsTheViewerCannotSee() {
        let rows = [BudgetMath.ExternalSpendRow(txId: "x", amountNative: Decimal(string: "500.5")!, currency: "rub", txDate: daysAgo(3))]
        let transactions = [tx("mine", 1_000_00, on: daysAgo(5)), tx("old", 0, on: daysAgo(31))]
        XCTAssertEqual(history(draft(), transactions, external: rows).lastPeriod, 1_500_50)
    }

    // MARK: - Rounding and chips

    func test_roundedUp_toARoundStep() {
        XCTAssertEqual(BudgetSuggestion.roundedUp(7_340_00), 7_400_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(7_900_00), 7_900_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(9_950_00), 10_000_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(23_400_00), 23_500_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(734_00), 740_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(73_40), 74_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(123_456_00), 124_000_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(1_234_567_00), 1_240_000_00)
        XCTAssertEqual(BudgetSuggestion.roundedUp(0), 0)
        XCTAssertEqual(BudgetSuggestion.roundedUp(-5_00), 0)
    }

    func test_chips_lastPeriodThenAverage() {
        let h = BudgetSuggestion.History(lastPeriod: 7_340_00, average: 7_880_00, averagePeriods: 3)
        XCTAssertEqual(BudgetSuggestion.chips(for: h), [
            .init(kind: .lastPeriod, amount: 7_400_00),
            .init(kind: .average(periods: 3), amount: 7_900_00),
        ])
    }

    func test_chips_sameRoundedAmount_showsOne() {
        let h = BudgetSuggestion.History(lastPeriod: 7_340_00, average: 7_310_00, averagePeriods: 2)
        XCTAssertEqual(BudgetSuggestion.chips(for: h), [.init(kind: .lastPeriod, amount: 7_400_00)])
    }

    func test_chips_nothingSpent_noChips() {
        XCTAssertEqual(BudgetSuggestion.chips(for: .empty), [])
        let h = BudgetSuggestion.History(lastPeriod: 0, average: 0, averagePeriods: 3)
        XCTAssertEqual(BudgetSuggestion.chips(for: h), [])
        // Nothing last period, something before: the average alone.
        let quiet = BudgetSuggestion.History(lastPeriod: 0, average: 4_100_00, averagePeriods: 2)
        XCTAssertEqual(BudgetSuggestion.chips(for: quiet), [.init(kind: .average(periods: 2), amount: 4_100_00)])
    }

    // MARK: - Per day

    func test_perDay_spreadsOverThePeriodsDays() {
        XCTAssertEqual(BudgetSuggestion.perDay(8_000_00, draft: draft(), now: now), 266_67, "30-day window")
        XCTAssertEqual(BudgetSuggestion.perDay(7_000_00, draft: draft(period: .weekly), now: now), 1_000_00)
        let tenDays = draft(period: .custom, customStart: day(2026, 12, 20), customEnd: day(2026, 12, 29))
        XCTAssertEqual(BudgetSuggestion.perDay(1_000_00, draft: tenDays, now: now), 100_00)
        XCTAssertNil(BudgetSuggestion.perDay(0, draft: draft(), now: now))
    }

    // MARK: - Amount text

    func test_editableText_roundTripsThroughDecimalInput() {
        XCTAssertEqual(BudgetSuggestion.editableText(30_000_00, decimalSeparator: ","), "30\u{00A0}000", "grouped, like every amount")
        XCTAssertEqual(BudgetSuggestion.editableText(1_500_75, decimalSeparator: ","), "1\u{00A0}500,75")
        XCTAssertEqual(BudgetSuggestion.editableText(999_00, decimalSeparator: ","), "999")
        XCTAssertEqual(BudgetSuggestion.editableText(1_234_567_00, decimalSeparator: ","), "1\u{00A0}234\u{00A0}567")
        XCTAssertEqual(BudgetSuggestion.editableText(5, decimalSeparator: "."), "0.05")
        XCTAssertEqual(BudgetSuggestion.editableText(1_50, decimalSeparator: ","), "1,50")
        for minor: Int64 in [1, 99, 1_00, 1_500_75, 7_400_00, 123_456_789_01] {
            for separator in [",", "."] {
                XCTAssertEqual(DecimalInput.kopecks(BudgetSuggestion.editableText(minor, decimalSeparator: separator)), minor)
            }
        }
    }

    // MARK: - Name

    func test_suggestedName() {
        let all = categories + [category("fun", "Развлечения")]
        XCTAssertEqual(BudgetSuggestion.suggestedName(picked: [], categories: all), .allSpending)
        XCTAssertEqual(BudgetSuggestion.suggestedName(picked: ["cafe"], categories: all), .category("Кафе"))
        XCTAssertEqual(BudgetSuggestion.suggestedName(picked: ["cafe", "food", "fun"], categories: all),
                       .categoryAndMore("Кафе", more: 2), "the first picked one leads")
    }

    func test_suggestedName_partnerSameNameCategoryIsOne() {
        let all = categories + [category("food-partner", "продукты ", user: "u2")]
        XCTAssertEqual(BudgetSuggestion.suggestedName(picked: ["food", "food-partner"], categories: all), .category("Продукты"))
        XCTAssertEqual(BudgetSuggestion.suggestedName(picked: ["unknown"], categories: all), .allSpending)
    }

    func test_nameText_containsTheCategoryAndTheCount() {
        let text = BudgetSuggestion.NameSuggestion.categoryAndMore("Кафе", more: 2).text
        XCTAssertTrue(text.contains("Кафе"))
        XCTAssertTrue(text.contains("2"))
        XCTAssertFalse(BudgetSuggestion.NameSuggestion.allSpending.text.isEmpty)
    }

    // MARK: - More options

    func test_opensMoreOptions_onlyWhenSomethingIsSetThere() {
        let plain = Budget(id: "b", userId: "u1", amount: 1, billingPeriod: .monthly, alertThresholds: [80])
        XCTAssertFalse(BudgetSuggestion.opensMoreOptions(plain))
        var legacy = plain
        legacy.alertThresholds = nil
        legacy.budgetType = "hard"
        legacy.budgetDescription = "  "
        XCTAssertFalse(BudgetSuggestion.opensMoreOptions(legacy))

        var linked = plain; linked.accountIds = ["acc"]
        var rollover = plain; rollover.rolloverEnabled = true
        var described = plain; described.budgetDescription = "На семью"
        var soft = plain; soft.budgetType = "soft"
        var thresholds = plain; thresholds.alertThresholds = [50, 90]
        for budget in [linked, rollover, described, soft, thresholds] {
            XCTAssertTrue(BudgetSuggestion.opensMoreOptions(budget))
        }
    }

    // MARK: - Category chips

    func test_chipPicked_byIdOrBySameName() {
        let partnerFood = category("food-partner", "Продукты", user: "u2")
        let all = categories + [partnerFood]
        // A shared budget stores the partner's id; my «Продукты» chip is on.
        XCTAssertTrue(BudgetSuggestion.isPicked(categories[0], picked: ["food-partner"], allCategories: all))
        XCTAssertFalse(BudgetSuggestion.isPicked(categories[1], picked: ["food-partner"], allCategories: all))
        // Turning it off removes every id of that name.
        XCTAssertEqual(BudgetSuggestion.toggled(categories[0], picked: ["food-partner", "cafe"], allCategories: all), ["cafe"])
        // Turning one on appends it in tap order.
        XCTAssertEqual(BudgetSuggestion.toggled(categories[0], picked: ["cafe"], allCategories: all), ["cafe", "food"])
    }

    func test_orderedByUse_mostUsedFirst_tiesKeepOrder() {
        let all = categories + [category("fun", "Развлечения"), category("taxi", "Такси")]
        let transactions = [
            tx("1", 1_00, on: daysAgo(3), category: "taxi"),
            tx("2", 1_00, on: daysAgo(4), category: "taxi"),
            tx("3", 1_00, on: daysAgo(5), category: "cafe"),
            tx("old", 1_00, on: daysAgo(120), category: "fun"),          // outside 90 days
            tx("inc", 1_00, on: daysAgo(2), category: "fun", type: .income),
        ]
        XCTAssertEqual(BudgetSuggestion.orderedByUse(all, transactions: transactions, now: now).map(\.id),
                       ["taxi", "cafe", "food", "fun"])
    }

    func test_foldedChips_keepPickedOnesVisible() {
        let all = categories + [category("fun", "Развлечения"), category("taxi", "Такси")]
        let folded = BudgetSuggestion.foldedChips(all, limit: 2) { $0.id == "taxi" }
        XCTAssertEqual(folded.map(\.id), ["food", "cafe", "taxi"])
    }
}
