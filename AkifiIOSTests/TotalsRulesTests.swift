import XCTest
@testable import AkifiIOS

/// Settings → «Итоги»: what the totals count. A — a card, B — cash, D — a
/// «Долги» account (a person). Transfers: A → B 50 ₽ (legs g1), a loan
/// A → D 30 ₽ (legs g2), plus a 100 ₽ expense on A.
@MainActor
final class TotalsRulesTests: XCTestCase {

    private let day = DataStore.monthKey(for: Date()) + "-15"

    private func tx(
        _ id: String, account: String, type: TransactionType, amount: Int64,
        group: String? = nil, category: String? = nil
    ) -> Transaction {
        Transaction(
            id: id, userId: "u1", accountId: account,
            amount: amount, amountNative: amount, currency: "RUB",
            description: nil, categoryId: category, type: type,
            date: day, merchantName: nil, merchantFuzzy: nil,
            transferGroupId: group, status: nil, createdAt: nil, updatedAt: nil
        )
    }

    private var rows: [Transaction] {
        [
            tx("e1", account: "acc-a", type: .expense, amount: 100_00, category: "cat-food"),
            tx("t-out", account: "acc-a", type: .expense, amount: 50_00, group: "g1"),
            tx("t-in", account: "acc-b", type: .income, amount: 50_00, group: "g1"),
            tx("l-out", account: "acc-a", type: .expense, amount: 30_00, group: "g2"),
            tx("l-in", account: "acc-d", type: .income, amount: 30_00, group: "g2"),
        ]
    }

    private func row(_ id: String) -> Transaction { rows.first { $0.id == id }! }

    private func role(_ id: String, scope: String?, _ rules: TotalsRules) -> TotalsRole? {
        let legs = DataStore.transferLegs(of: rows)
        return rules.role(
            of: row(id),
            scopeAccountId: scope,
            partnerAccountId: DataStore.partnerAccountId(of: row(id), legs: legs),
            isDebtAccount: { $0 == "acc-d" }
        )
    }

    // MARK: - The rule

    func testByDefaultOnlyIncomeAndExpenseCount() {
        let rules = TotalsRules()
        XCTAssertEqual(role("e1", scope: nil, rules), .expense)
        XCTAssertEqual(role("e1", scope: "acc-a", rules), .expense)
        for id in ["t-out", "t-in", "l-out", "l-in"] {
            XCTAssertNil(role(id, scope: nil, rules), id)
            XCTAssertNil(role(id, scope: row(id).accountId, rules), id)
        }
    }

    func testATransferCountsForOneAccountButNotForAllTogether() {
        let rules = TotalsRules(transfersCount: true)
        XCTAssertEqual(role("t-out", scope: "acc-a", rules), TotalsRole(direction: .expense, source: .transfer))
        XCTAssertEqual(role("t-in", scope: "acc-b", rules), TotalsRole(direction: .income, source: .transfer))
        XCTAssertNil(role("t-out", scope: nil, rules), "between my own accounts: neither")
        XCTAssertNil(role("t-in", scope: nil, rules))
        XCTAssertNil(role("t-out", scope: "acc-b", rules), "not B's row")
        XCTAssertNil(role("l-out", scope: "acc-a", rules), "a loan is «Долги в итогах», not a transfer")
    }

    func testALoanCountsEverywhereWhenOn() {
        let rules = TotalsRules(debtsCount: true)
        let lent = TotalsRole(direction: .expense, source: .debt)
        XCTAssertEqual(role("l-out", scope: "acc-a", rules), lent)
        XCTAssertEqual(role("l-out", scope: nil, rules), lent, "money left me, whichever accounts are summed")
        XCTAssertNil(role("l-in", scope: nil, rules), "the person's side is never money")
        XCTAssertNil(role("l-in", scope: "acc-d", rules))
        XCTAssertNil(role("t-out", scope: "acc-a", rules), "transfers stay out")

        let repaid = tx("r-in", account: "acc-a", type: .income, amount: 10_00, group: "g3")
        let back = tx("r-out", account: "acc-d", type: .expense, amount: 10_00, group: "g3")
        let legs = DataStore.transferLegs(of: [repaid, back])
        XCTAssertEqual(
            rules.role(of: repaid, scopeAccountId: nil, partnerAccountId: DataStore.partnerAccountId(of: repaid, legs: legs), isDebtAccount: { $0 == "acc-d" }),
            TotalsRole(direction: .income, source: .debt)
        )
    }

    func testAOneRowTransferWithNoPartnerCountsOnlyForItsAccount() {
        let rules = TotalsRules(transfersCount: true)
        let legacy = tx("x", account: "acc-a", type: .transfer, amount: -20_00)
        XCTAssertEqual(rules.role(of: legacy, scopeAccountId: "acc-a", partnerAccountId: nil, isDebtAccount: { _ in false }),
                       TotalsRole(direction: .expense, source: .transfer), "the sign says it left A")
        XCTAssertNil(rules.role(of: legacy, scopeAccountId: nil, partnerAccountId: nil, isDebtAccount: { _ in false }))
    }

    func testSlices() {
        let rules = TotalsRules(transfersCount: true, debtsCount: true)
        XCTAssertEqual(TotalsSlice.id(of: row("e1"), role: role("e1", scope: "acc-a", rules), wanted: .expense), "cat-food")
        XCTAssertEqual(TotalsSlice.id(of: row("t-out"), role: role("t-out", scope: "acc-a", rules), wanted: .expense), TotalsSlice.transfersId)
        XCTAssertEqual(TotalsSlice.id(of: row("l-out"), role: role("l-out", scope: "acc-a", rules), wanted: .expense), TotalsSlice.debtsId)
        XCTAssertNil(TotalsSlice.id(of: row("t-out"), role: role("t-out", scope: "acc-a", rules), wanted: .income))
        XCTAssertNil(TotalsSlice.id(of: row("t-out"), role: nil, wanted: .expense))
    }

    func testSettingsLoadFromDefaults() {
        let defaults = UserDefaults(suiteName: "TotalsRulesTests")!
        defaults.removePersistentDomain(forName: "TotalsRulesTests")
        defer { defaults.removePersistentDomain(forName: "TotalsRulesTests") }
        XCTAssertEqual(TotalsRules.load(defaults), TotalsRules())
        defaults.set(true, forKey: TotalsRules.debtsKey)
        defaults.set(true, forKey: TotalsRules.roundKey)
        XCTAssertEqual(TotalsRules.load(defaults), TotalsRules(roundTotals: true, debtsCount: true))
    }

    // MARK: - The store and its readers

    private func makeStore() -> DataStore {
        let store = DataStore()
        let cm = CurrencyManager()
        cm.dataCurrency = .rub
        cm.selectedCurrency = .rub
        cm.rates = ["USD": 1.0, "RUB": 100.0]
        store.currencyManager = cm
        store.totalsRules = TotalsRules()
        store.allAccounts = [
            Account(id: "acc-a", userId: "u1", name: "Карта", icon: "💳", color: "#3B82F6", initialBalance: 0, currency: "RUB"),
            Account(id: "acc-b", userId: "u1", name: "Наличные", icon: "💵", color: "#22C55E", initialBalance: 0, currency: "RUB"),
            Account(id: "acc-d", userId: "u1", name: "Сестра", icon: "🙂", color: "#0EA5E9", initialBalance: 0, currency: "RUB", accountType: .debt),
        ]
        store.transactions = rows
        store.rebuildCaches()
        return store
    }

    private func account(_ store: DataStore, _ id: String) -> Account { store.account(withId: id)! }

    func testTheMonthCachesFollowTheSwitches() {
        let store = makeStore()
        let monthKey = DataStore.monthKey(for: Date())
        XCTAssertEqual(store.currentMonthFlow(for: account(store, "acc-a")).expense, 100_00)
        XCTAssertEqual(store.recentMonthlyAggregates(months: 1).last?.expense, 100_00)

        store.totalsRules = TotalsRules(transfersCount: true)
        XCTAssertEqual(store.currentMonthFlow(for: account(store, "acc-a")).expense, 150_00, "the card's month shows what it sent")
        XCTAssertEqual(store.currentMonthFlow(for: account(store, "acc-b")).income, 50_00)
        XCTAssertEqual(store.recentMonthlyAggregates(months: 1).last?.expense, 100_00, "all together: a move between them is neither")

        store.totalsRules = TotalsRules(transfersCount: true, debtsCount: true)
        XCTAssertEqual(store.currentMonthFlow(for: account(store, "acc-a")).expense, 180_00)
        XCTAssertEqual(store.recentMonthlyAggregates(months: 1).last?.expense, 130_00, "the loan left me")
        XCTAssertEqual(store.monthlyAggregates[monthKey]?.income, 0, "the person's leg is no income")

        store.totalsRules = TotalsRules()
        XCTAssertEqual(store.currentMonthFlow(for: account(store, "acc-a")).expense, 100_00, "off again — as before")
    }

    func testHomeTilesDonutAndWidgetsAgree() {
        let store = makeStore()
        store.totalsRules = TotalsRules(transfersCount: true, debtsCount: true)
        let monthStart = DataStore.monthKey(for: Date()) + "-01"

        let tiles = SummaryCardsView.monthTotals(
            store.transactions, accountId: "acc-a", monthStart: monthStart,
            amountInBase: { store.amountInBase($0) },
            role: { store.totalsRole(of: $0, scopeAccountId: "acc-a") }
        )
        XCTAssertEqual(tiles.expense, 180_00)

        let allTiles = SummaryCardsView.monthTotals(
            store.transactions, accountId: nil, monthStart: monthStart,
            amountInBase: { store.amountInBase($0) },
            role: { store.totalsRole(of: $0, scopeAccountId: nil) }
        )
        XCTAssertEqual(allTiles.expense, 130_00)
        XCTAssertEqual(allTiles.income, 0)

        let slices = AnalyticsDerivations.categorySpending(
            store.transactions.filter { $0.accountId == "acc-a" },
            type: .expense,
            categories: [],
            amount: { store.amountInBaseDisplay($0) },
            role: { store.totalsRole(of: $0, scopeAccountId: "acc-a") }
        )
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: slices.map { ($0.id, $0.amount) }),
                       ["cat-food": 100, TotalsSlice.transfersId: 50, TotalsSlice.debtsId: 30])
        XCTAssertEqual(slices.first { $0.id == TotalsSlice.debtsId }?.name, String(localized: "totals.slice.debts"))
        XCTAssertEqual(slices.reduce(Decimal(0)) { $0 + $1.amount }, Decimal(tiles.expense) / 100, // allowlisted-amount: CategorySpending.amount is FX-normalized
                       "the slices add up to the tile")

        let flows = NativeBalance.monthFlows(monthKey: DataStore.monthKey(for: Date()), transactions: store.transactions) {
            store.totalsRole(of: $0, scopeAccountId: $0.accountId)
        }
        XCTAssertEqual(flows["acc-a"]?.expense, 180_00)
        XCTAssertEqual(flows["acc-b"]?.income, 50_00)
        XCTAssertNil(flows["acc-d"], "the person's account has no month flow")

        let defaultFlows = NativeBalance.monthFlows(monthKey: DataStore.monthKey(for: Date()), transactions: store.transactions)
        XCTAssertEqual(defaultFlows["acc-a"]?.expense, 100_00)
    }

    func testRoundedTotalsDropKopecksButRowsKeepThem() {
        // Cents: ₽ / ₫ / ฿ already show whole units everywhere.
        let cm = CurrencyManager()
        cm.dataCurrency = .usd
        cm.selectedCurrency = .usd
        cm.roundTotals = false
        let exact = cm.formatTotal(Decimal(string: "1234.56")!)
        XCTAssertTrue(exact.contains("56"), exact)
        cm.roundTotals = true
        let rounded = cm.formatTotal(Decimal(string: "1234.56")!)
        XCTAssertTrue(rounded.contains("235"), rounded)
        XCTAssertFalse(rounded.contains("56"), rounded)
        XCTAssertTrue(cm.formatAmount(Decimal(string: "1234.56")!).contains("56"), "a row keeps its kopecks")
    }
}
