import XCTest
@testable import AkifiIOS

/// «По категориям» on the budget screen (`BudgetCategoryBreakdown`).
final class BudgetCategoryBreakdownTests: XCTestCase {

    private let ctx: BudgetMath.CurrencyContext = (
        ["acc-rub": account("acc-rub", "rub"), "acc-usd": account("acc-usd", "usd")],
        ["USD": 1, "RUB": 90],
        "RUB"
    )

    private func breakdown(_ rows: [Transaction], categories: [AkifiIOS.Category] = defaultCategories,
                           server: [ServerBudgetMetrics.CategoryRef] = [], limit: Int = 5) -> BudgetCategoryBreakdown.Breakdown {
        BudgetCategoryBreakdown.make(rows: rows, categories: categories, serverCategories: server,
                                     budgetCurrency: "RUB", currencyContext: ctx, limit: limit)
    }

    func testLargestFirstWithSharesOfTheTotal() {
        let b = breakdown([
            tx("1", 300_00, category: "food"),
            tx("2", 100_00, category: "taxi"),
            tx("3", 600_00, category: "food"),
        ])

        XCTAssertEqual(b.top.map(\.name), ["Продукты", "Такси"])
        XCTAssertEqual(b.top.map(\.spent), [900_00, 100_00])
        XCTAssertEqual(b.top.map(\.operationCount), [2, 1])
        XCTAssertEqual(b.top[0].share, 0.9, accuracy: 0.0001)
        XCTAssertEqual(b.total, 1_000_00)
        XCTAssertTrue(b.rest.isEmpty)
    }

    func testConvertsAmountNativeIntoTheBudgetCurrency() {
        // 10 $ on a dollar account = 900 ₽, more than the 500 ₽ taxi.
        let b = breakdown([tx("usd", 10_00, category: "food", account: "acc-usd"), tx("rub", 500_00, category: "taxi")])
        XCTAssertEqual(b.top.map(\.spent), [900_00, 500_00])
    }

    func testSameNameCategoriesAreOne() {
        // The partner's «Продукты» is another row with the same name.
        let partnerFood = AkifiIOS.Category(id: "food-partner", userId: "u2", accountId: nil, name: " продукты", icon: "🥕",
                                   color: "#00FF00", type: .expense, isActive: true, createdAt: nil)
        let b = breakdown([tx("1", 100_00, category: "food"), tx("2", 200_00, category: "food-partner")],
                          categories: defaultCategories + [partnerFood])

        XCTAssertEqual(b.top.count, 1)
        XCTAssertEqual(b.top.first?.spent, 300_00)
        XCTAssertEqual(b.top.first?.operationCount, 2)
    }

    func testNoCategoryAndUnknownCategoriesGoTogether() {
        let b = breakdown([tx("1", 100_00, category: nil), tx("2", 50_00, category: "someone-elses")])

        XCTAssertEqual(b.top.count, 1)
        XCTAssertEqual(b.top.first?.id, BudgetCategoryBreakdown.uncategorizedId)
        XCTAssertNil(b.top.first?.name)
        XCTAssertEqual(b.top.first?.spent, 150_00)
    }

    func testServerNamesCoverCategoriesThisPhoneCannotLoad() {
        let b = breakdown([tx("1", 100_00, category: "OWNERS-CAT")], categories: [],
                          server: [.init(id: "owners-cat", name: "Кафе", icon: "☕")])
        XCTAssertEqual(b.top.first?.name, "Кафе")
        XCTAssertEqual(b.top.first?.icon, "☕")
    }

    func testFoldsTheTailUnderMore() {
        let rows = (1...8).map { tx("t\($0)", Int64($0) * 100_00, category: "c\($0)") }
        let categories = (1...8).map { category("c\($0)", "Кат \($0)") }
        let b = breakdown(rows, categories: categories, limit: 5)

        XCTAssertEqual(b.top.map(\.spent), [800_00, 700_00, 600_00, 500_00, 400_00])
        XCTAssertEqual(b.rest.count, 3)
        XCTAssertEqual(b.restSpent, 600_00)
        XCTAssertEqual(b.total, 3_600_00)
    }

    func testASingleLeftoverIsShownNotFolded() {
        let rows = (1...6).map { tx("t\($0)", Int64($0) * 100_00, category: "c\($0)") }
        let categories = (1...6).map { category("c\($0)", "Кат \($0)") }
        let b = breakdown(rows, categories: categories, limit: 5)

        XCTAssertEqual(b.top.count, 6)
        XCTAssertTrue(b.rest.isEmpty)
    }

    func testShownForSeveralCategoriesOrAll() {
        XCTAssertTrue(BudgetCategoryBreakdown.spansSeveralCategories(budget(nil)))
        XCTAssertTrue(BudgetCategoryBreakdown.spansSeveralCategories(budget([])))
        XCTAssertTrue(BudgetCategoryBreakdown.spansSeveralCategories(budget(["a", "b"])))
        XCTAssertFalse(BudgetCategoryBreakdown.spansSeveralCategories(budget(["a"])))
    }

    func testNothingSpentIsEmpty() {
        XCTAssertTrue(breakdown([]).isEmpty)
        XCTAssertEqual(breakdown([]).total, 0)
    }
}

// MARK: - Fixtures

private let defaultCategories = [category("food", "Продукты"), category("taxi", "Такси")]

private func category(_ id: String, _ name: String) -> AkifiIOS.Category {
    AkifiIOS.Category(id: id, userId: "u1", accountId: nil, name: name, icon: "🛒", color: "#FF0000",
             type: .expense, isActive: true, createdAt: nil)
}

private func budget(_ categoryIds: [String]?) -> Budget {
    Budget(id: "b", userId: "u1", amount: 1_000_00, billingPeriod: .monthly, categoryIds: categoryIds)
}

private func account(_ id: String, _ currency: String) -> Account {
    Account(id: id, userId: "u1", name: id, icon: "💳", color: "#000000", initialBalance: 0, currency: currency)
}

private func tx(_ id: String, _ native: Int64, category: String?, account: String = "acc-rub") -> Transaction {
    Transaction(
        id: id, userId: "u1", accountId: account,
        amount: native, amountNative: native, currency: nil,
        description: nil, categoryId: category, type: .expense, date: "2026-11-02",
        merchantName: nil, merchantFuzzy: nil, transferGroupId: nil, status: nil, createdAt: nil, updatedAt: nil
    )
}
