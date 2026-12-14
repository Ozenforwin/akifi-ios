import XCTest
@testable import AkifiIOS

final class SkillTreeEngineTests: XCTestCase {

    private func emptyInput() -> SkillTreeEngine.Input {
        SkillTreeEngine.Input(
            transactions: [], accounts: [],
            budgets: [], subscriptions: [], goals: [],
            bestStreak: 0, hasExportedReport: false
        )
    }

    private func tx(type: TransactionType = .expense, date: String = "2026-04-15", category: String? = nil) -> Transaction {
        Transaction(
            id: UUID().uuidString, userId: "u1", accountId: "a1",
            amount: 100_00, currency: "RUB", description: nil,
            categoryId: category, type: type, date: date,
            merchantName: nil, merchantFuzzy: nil, transferGroupId: nil,
            status: nil, createdAt: nil, updatedAt: nil
        )
    }

    private func account(id: String = "a1") -> Account {
        Account(id: id, userId: "u1", name: "Main", icon: "💳",
                color: "#60A5FA", initialBalance: 0, isPrimary: true, currency: "RUB")
    }

    func testEmptyInput_NoNodesUnlocked() {
        let unlocked = SkillTreeEngine.unlockedNodes(emptyInput())
        XCTAssertTrue(unlocked.isEmpty)
    }

    func testFirstTransaction_UnlocksFirstTransactionNode() {
        var input = emptyInput()
        input = SkillTreeEngine.Input(
            transactions: [tx()], accounts: input.accounts,
            budgets: input.budgets,
            subscriptions: input.subscriptions, goals: input.goals,
            bestStreak: 0, hasExportedReport: false
        )
        XCTAssertTrue(SkillTreeEngine.unlockedNodes(input).contains(.firstTransaction))
    }

    func testPrerequisiteChain_BudgetRequiresTransaction() {
        // Have an active budget but no transactions → firstBudget shouldn't unlock
        // (its prerequisite `firstTransaction` not satisfied).
        let budget = Budget(id: "b1", userId: "u1", amount: 10_000_00,
                            billingPeriod: .monthly, isActive: true)
        let input = SkillTreeEngine.Input(
            transactions: [], accounts: [],
            budgets: [budget], subscriptions: [], goals: [],
            bestStreak: 0, hasExportedReport: false
        )
        XCTAssertFalse(SkillTreeEngine.unlockedNodes(input).contains(.firstBudget))

        // Now add a transaction — both should unlock.
        let input2 = SkillTreeEngine.Input(
            transactions: [tx()], accounts: [account()],
            budgets: [budget], subscriptions: [], goals: [],
            bestStreak: 0, hasExportedReport: false
        )
        let unlocked = SkillTreeEngine.unlockedNodes(input2)
        XCTAssertTrue(unlocked.contains(.firstTransaction))
        XCTAssertTrue(unlocked.contains(.firstBudget))
    }

    func testStreakNodes_Cascade() {
        // streak30 requires streak7. streak100 requires streak30.
        let txs = [tx()]
        let input = SkillTreeEngine.Input(
            transactions: txs, accounts: [],
            budgets: [], subscriptions: [], goals: [],
            bestStreak: 100, hasExportedReport: false
        )
        let unlocked = SkillTreeEngine.unlockedNodes(input)
        XCTAssertTrue(unlocked.contains(.streak7))
        XCTAssertTrue(unlocked.contains(.streak30))
        XCTAssertTrue(unlocked.contains(.streak100))
    }

    func testExpertReporter_RequiresExportFlag() {
        let input = SkillTreeEngine.Input(
            transactions: [tx()], accounts: [account()],
            budgets: [], subscriptions: [], goals: [],
            bestStreak: 0, hasExportedReport: false
        )
        XCTAssertFalse(SkillTreeEngine.unlockedNodes(input).contains(.expertReporter))

        let input2 = SkillTreeEngine.Input(
            transactions: [tx()], accounts: [account()],
            budgets: [], subscriptions: [], goals: [],
            bestStreak: 0, hasExportedReport: true
        )
        XCTAssertTrue(SkillTreeEngine.unlockedNodes(input2).contains(.expertReporter))
    }

    /// Everyone starts with a set of categories: having them is not yet
    /// «Присвойте категорию операции».
    func testCategoriesCountOnceUsed() {
        func unlocked(_ categories: [String?]) -> Set<SkillNodeID> {
            SkillTreeEngine.unlockedNodes(SkillTreeEngine.Input(
                transactions: categories.map { tx(category: $0) }, accounts: [account()],
                budgets: [], subscriptions: [], goals: [],
                bestStreak: 0, hasExportedReport: false
            ))
        }
        XCTAssertFalse(unlocked([nil, nil]).contains(.firstCategory))
        XCTAssertTrue(unlocked([nil, "a"]).contains(.firstCategory))
        XCTAssertFalse(unlocked(["a", "b", "a"]).contains(.threeCategories))
        XCTAssertTrue(unlocked(["a", "b", "c"]).contains(.threeCategories))
    }
}
