import XCTest
@testable import AkifiIOS

/// The person screen's flow (device feedback 2026-12-03, «Катя сестра»):
/// a repayment goes back to the account the loan left from, the screen
/// offers the two actions that fit the balance, the history names each
/// movement and signs it from the wallet's side, a duplicate name offers
/// the existing person.
final class DebtFlowTests: XCTestCase {

    private func leg(
        _ id: String, account: String, _ type: TransactionType, _ minor: Int64,
        group: String, date: String, created: String? = nil
    ) -> Transaction {
        Transaction(id: id, userId: "me", accountId: account, amount: minor, currency: "RUB", description: nil,
                    categoryId: nil, type: type, date: String(date.prefix(10)), rawDateTime: date, merchantName: nil,
                    merchantFuzzy: nil, transferGroupId: group, status: nil, createdAt: created, updatedAt: nil)
    }

    /// Lent 25 000 from IBT BANK (30 Nov), primary account is «Семейный».
    private var katya: [Transaction] {
        [
            leg("out", account: "ibt", .expense, 25_000_00, group: "g1", date: "2026-11-30T20:19:17"),
            leg("in", account: "katya", .income, 25_000_00, group: "g1", date: "2026-11-30T20:19:17"),
        ]
    }

    private let money: Set<String> = ["ibt", "family"]

    // MARK: - Default account

    func test_repayment_defaultsToTheAccountTheLoanLeftFrom() {
        XCTAssertEqual(
            DebtMath.defaultRealAccountId(for: .gotRepaid, debtAccountId: "katya", transactions: katya, moneyAccountIds: money),
            "ibt"
        )
    }

    func test_repayment_skipsALaterPartialRepaymentOnAnotherAccount() {
        let txs = katya + [
            leg("r-out", account: "katya", .expense, 5_000_00, group: "g2", date: "2026-12-01T10:00:00"),
            leg("r-in", account: "family", .income, 5_000_00, group: "g2", date: "2026-12-01T10:00:00"),
        ]
        XCTAssertEqual(
            DebtMath.defaultRealAccountId(for: .gotRepaid, debtAccountId: "katya", transactions: txs, moneyAccountIds: money),
            "ibt", "the loan's account, not the newest movement's"
        )
        XCTAssertEqual(
            DebtMath.defaultRealAccountId(for: .lend, debtAccountId: "katya", transactions: txs, moneyAccountIds: money),
            "ibt", "lending more: the account of the last loan"
        )
    }

    func test_iRepaid_defaultsToTheAccountTheBorrowedMoneyCameInto() {
        let txs = [
            leg("b-out", account: "misha", .expense, 3_000_00, group: "g", date: "2026-11-20T10:00:00"),
            leg("b-in", account: "family", .income, 3_000_00, group: "g", date: "2026-11-20T10:00:00"),
        ]
        XCTAssertEqual(
            DebtMath.defaultRealAccountId(for: .repaid, debtAccountId: "misha", transactions: txs, moneyAccountIds: money),
            "family"
        )
    }

    func test_defaultAccount_fallsBackToAnyMovementThenNil() {
        // Only a loan, asked for «Взял в долг»: no borrow yet → newest movement.
        XCTAssertEqual(
            DebtMath.defaultRealAccountId(for: .borrow, debtAccountId: "katya", transactions: katya, moneyAccountIds: money),
            "ibt"
        )
        // The loan's account was deleted / is not a money account.
        XCTAssertNil(DebtMath.defaultRealAccountId(for: .gotRepaid, debtAccountId: "katya", transactions: katya, moneyAccountIds: ["family"]))
        XCTAssertNil(DebtMath.defaultRealAccountId(for: .gotRepaid, debtAccountId: "nobody", transactions: katya, moneyAccountIds: money))
    }

    // MARK: - Buttons

    func test_suggestedActions_followTheBalance() {
        XCTAssertEqual(DebtMath.suggestedActions(balance: 25_000_00), [.gotRepaid, .lend])
        XCTAssertEqual(DebtMath.suggestedActions(balance: -100), [.repaid, .borrow])
        XCTAssertEqual(DebtMath.suggestedActions(balance: 0), [.lend, .borrow])
    }

    // MARK: - History

    func test_movementActions_nameEachMovementAgainstTheBalanceBeforeIt() {
        let txs = katya + [
            leg("r-out", account: "katya", .expense, 25_000_00, group: "g2", date: "2026-12-03T15:38:18"),
            leg("r-in", account: "family", .income, 25_000_00, group: "g2", date: "2026-12-03T15:38:18"),
            // Then I borrow from her and pay it back.
            leg("b", account: "katya", .expense, 1_000_00, group: "g3", date: "2026-12-04T09:00:00"),
            leg("p", account: "katya", .income, 1_000_00, group: "g4", date: "2026-12-05T09:00:00"),
        ]
        let legs = DebtMath.movements(accountId: "katya", transactions: txs)
        let kinds = DebtMath.movementActions(initialBalance: 0, legs: legs)
        XCTAssertEqual(kinds["in"], .lend)
        XCTAssertEqual(kinds["r-out"], .gotRepaid)
        XCTAssertEqual(kinds["b"], .borrow)
        XCTAssertEqual(kinds["p"], .repaid)
    }

    func test_movementActions_sameMinuteOrderedByCreatedAt() {
        let legs = [
            leg("first", account: "k", .income, 100, group: "a", date: "2026-12-01T10:00:00", created: "2026-12-01T03:00:00"),
            leg("second", account: "k", .expense, 100, group: "b", date: "2026-12-01T10:00:00", created: "2026-12-01T03:00:05"),
        ]
        let kinds = DebtMath.movementActions(initialBalance: 0, legs: legs)
        XCTAssertEqual(kinds["first"], .lend)
        XCTAssertEqual(kinds["second"], .gotRepaid)
    }

    func test_movementActions_startFromTheInitialBalance() {
        let legs = [leg("x", account: "k", .income, 100, group: "a", date: "2026-12-01T10:00:00")]
        XCTAssertEqual(DebtMath.movementActions(initialBalance: -500, legs: legs)["x"], .repaid)
    }

    func test_walletSign_moneyOutIsMinus() {
        XCTAssertFalse(DebtAction.lend.isMoneyIn)
        XCTAssertFalse(DebtAction.repaid.isMoneyIn)
        XCTAssertTrue(DebtAction.gotRepaid.isMoneyIn)
        XCTAssertTrue(DebtAction.borrow.isMoneyIn)
    }

    @MainActor
    func test_movementDate_dropsTheYearOnlyThisYear() {
        let today = AppDateFormatters.day("2026-12-04")!
        XCTAssertFalse(DebtFormat.movementDate("2026-11-30", today: today).contains("2026"))
        XCTAssertTrue(DebtFormat.movementDate("2025-11-30", today: today).contains("2025"))
        XCTAssertEqual(DebtFormat.movementDate("garbage", today: today), "garbage")
    }

    // MARK: - Duplicate name

    func test_nameMatches_ignoreCaseYoAndSpaces() {
        let entry = DebtEntry(accountId: "k", name: "Катя  Сестра", icon: nil, color: nil, currency: "RUB", balance: 0,
                              contact: nil, dueDate: nil, remind: false, note: nil, closedAt: nil, hasDetails: true,
                              isOverdue: false, createdAt: nil)
        let other = DebtEntry(accountId: "a", name: "Алёна", icon: nil, color: nil, currency: "RUB", balance: 0,
                              contact: nil, dueDate: nil, remind: false, note: nil, closedAt: nil, hasDetails: true,
                              isOverdue: false, createdAt: nil)
        XCTAssertEqual(DebtMath.matches(name: " катя сестра ", in: [entry, other]).map(\.accountId), ["k"])
        XCTAssertEqual(DebtMath.matches(name: "Алена", in: [entry, other]).map(\.accountId), ["a"])
        XCTAssertTrue(DebtMath.matches(name: "Катя", in: [entry, other]).isEmpty, "a part of a name is not a match")
        XCTAssertTrue(DebtMath.matches(name: "  ", in: [entry, other]).isEmpty)
    }
}
