import XCTest
@testable import AkifiIOS

/// Every repository, unchanged, against the finances on the phone: what
/// the screens do works with no server at all.
final class LocalFinanceRepositoryTests: XCTestCase {
    private let user = "22222222-2222-4222-8222-222222222222"

    override func setUp() async throws {
        try await super.setUp()
        XCTAssertNil(SupabaseManager.shared.localUserId, "somebody is signed in on this simulator")
        SupabaseManager.debugUserId = user
        FinanceStorage.shared.forget(userId: user)
        FinanceStorage.shared.activate(userId: user)
        FinanceStorage.shared.choose(.device)
        FinanceFirewall.install()
    }

    override func tearDown() async throws {
        FinanceStorage.shared.forget(userId: user)
        SupabaseManager.debugUserId = nil
        XCTAssertFalse(FinanceStorage.shared.isOnDevice)
        try await super.tearDown()
    }

    private func account(_ name: String = "Карта", _ currency: String = "rub", type: AccountType = .checking) async throws -> Account {
        try await AccountRepository().create(name: name, icon: "💳", color: "#22c55e", initialBalance: 100_000, currency: currency, accountType: type)
    }

    private func expense(_ account: Account, _ amount: Decimal, category: String? = nil, date: String = "2026-12-11T10:00:00", source: Account? = nil) -> CreateTransactionInput {
        CreateTransactionInput(
            id: UUID().uuidString.lowercased(), user_id: user, account_id: account.id, amount: amount,
            currency: account.currency, type: "expense", date: date, description: "Кофе", category_id: category,
            merchant_name: nil, payment_source_account_id: source?.id
        )
    }

    func testTheWallIsUp() async {
        do {
            _ = try await ProfileRepository().fetch()
        } catch {
            // Refused by the server or no network: the request went out.
            XCTAssertFalse(error is FinanceStorageError)
        }
        do {
            let url = URL(string: AppConstants.supabaseURL + "/rest/v1/transactions")!
            _ = try await URLSession.shared.data(from: url)
            XCTFail("a request about money left the phone")
        } catch {
            XCTAssertTrue("\(error)".contains("FinanceStorageError") || error is FinanceStorageError, "\(error)")
        }
    }

    func testAccounts() async throws {
        let repo = AccountRepository()
        let a = try await account("Первый"), b = try await account("Второй", "usd")
        var all = try await repo.fetchAll()
        XCTAssertEqual(Set(all.map(\.id)), [a.id, b.id])
        XCTAssertEqual(all.first { $0.id == a.id }?.initialBalance, 100_000)
        XCTAssertEqual(all.first { $0.isPrimary }?.id, a.id)

        try await repo.setPrimary(id: b.id)
        try await repo.saveOrder([b.id, a.id])
        try await repo.update(id: b.id, name: "Доллары", icon: "💵", color: "#000000", currency: "usd", initialBalance: 5_000)
        all = try await repo.fetchAll()
        XCTAssertEqual(all.map(\.id), [b.id, a.id])
        XCTAssertEqual(all.first?.name, "Доллары")
        XCTAssertEqual(all.first?.initialBalance, 5_000)
        XCTAssertEqual(all.first { $0.isPrimary }?.id, b.id)

        try await AccountCoverRepository().setCoverDim(40, accountId: a.id)
        let path = AccountCoverPath.make(accountId: a.id)
        let covers = AccountCoverRepository()
        try await covers.upload(jpeg: Data([1, 2, 3]), path: path)
        try await covers.setCoverPath(path, accountId: a.id)
        let cover = try await covers.download(path: path)
        XCTAssertEqual(cover, Data([1, 2, 3]))
        let listed = try await covers.listObjects(accountId: a.id)
        XCTAssertEqual(listed, [path])
        try await covers.removeObjects(paths: [path])
        let left = try await covers.listObjects(accountId: a.id)
        XCTAssertEqual(left, [])

        try await repo.delete(id: a.id)
        all = try await repo.fetchAll()
        XCTAssertEqual(all.map(\.id), [b.id])
    }

    func testTransactions() async throws {
        let repo = TransactionRepository()
        let card = try await account()
        let created = try await repo.create(expense(card, 150.25))
        XCTAssertEqual(created.amountNative, 15_025)
        let again = try await repo.createOnce(expense(card, 10))
        XCTAssertTrue(again.inserted)

        try await repo.update(id: created.id, UpdateTransactionInput(amount: 99.9, amount_native: 99.9, description: "Чай"))
        let found = try await repo.fetch(id: created.id)
        XCTAssertEqual(found?.amountNative, 9_990)
        XCTAssertEqual(found?.description, "Чай")

        var all = try await repo.fetchAll()
        XCTAssertEqual(all.count, 2)
        all = try await repo.fetchAll(accountId: card.id, from: "2026-12-12")
        XCTAssertEqual(all.count, 0)
        try await repo.delete(id: created.id)
        all = try await repo.fetchAll()
        XCTAssertEqual(all.count, 1)
    }

    func testAnExpensePaidFromAnotherAccount() async throws {
        let repo = TransactionRepository()
        let home = try await account("Дом"), card = try await account("Карта")
        _ = try await repo.create(expense(home, 500, source: card))
        var all = try await repo.fetchAll()
        XCTAssertEqual(all.count, 3)
        let main = try XCTUnwrap(all.first { $0.transferGroupId == nil })
        XCTAssertEqual(main.accountId, home.id)
        XCTAssertEqual(main.paymentSourceAccountId, card.id)

        try await repo.update(id: main.id, UpdateTransactionInput(
            amount: 700, amount_native: 700, date: "2026-12-11T10:00:00", description: "Ужин", useAutoTransferUpdate: true
        ))
        all = try await repo.fetchAll()
        XCTAssertEqual(Set(all.map(\.amountNative)), [70_000])
        try await repo.delete(id: main.id)
        all = try await repo.fetchAll()
        XCTAssertTrue(all.isEmpty)
    }

    func testCategoriesAndBudgets() async throws {
        let categories = CategoryRepository()
        let food = try await categories.create(name: "Еда", icon: "🍔", color: "#ef4444", type: .expense)
        _ = try await categories.update(id: food.id, name: "Продукты", icon: "🍞", color: "#000000")
        try await categories.toggleActive(id: food.id, isActive: false)
        let hidden = try await categories.fetchAllIncludingHidden()
        XCTAssertEqual(hidden.map(\.name), ["Продукты"])
        XCTAssertEqual(hidden.first?.isActive, false)
        try await categories.toggleActive(id: food.id, isActive: true)
        let count = try await categories.transactionCount(categoryId: food.id)
        XCTAssertEqual(count, 0)

        let budgets = BudgetRepository()
        let budget = try await budgets.create(CreateBudgetInput(
            user_id: user, name: "На еду", description: nil, amount: 30_000, period_type: "monthly", category_ids: [food.id],
            account_ids: nil, rollover_enabled: false, alert_thresholds: [80, 100], budget_type: "hard",
            custom_start_date: nil, custom_end_date: nil, currency: "RUB"
        ))
        var patch = UpdateBudgetInput()
        patch.amount = 25_000
        try await budgets.update(id: budget.id, patch)
        var all = try await budgets.fetchAll()
        XCTAssertEqual(all.first?.amount, 2_500_000)
        XCTAssertEqual(all.first?.categoryIds, [food.id])
        try await budgets.delete(id: budget.id)
        all = try await budgets.fetchAll()
        XCTAssertTrue(all.isEmpty)
        try await categories.delete(id: food.id)
    }

    func testSubscriptions() async throws {
        let repo = SubscriptionTrackerRepository()
        let card = try await account()
        let sub = try await repo.create(CreateSubscriptionInput(
            user_id: user, service_name: "Музыка", amount: 299, billing_period: "monthly", start_date: "2026-11-15",
            last_payment_date: nil, next_payment_date: nil, icon_color: "#000", reminder_days: 1, currency: "RUB",
            status: "active", category_id: nil, account_id: card.id
        ))
        XCTAssertNotNil(sub.nextPaymentDate)
        let payment = try await repo.addPayment(CreateSubscriptionPaymentInput(subscription_id: sub.id, amount: 299, currency: "RUB", payment_date: "2026-11-15"))
        let payments = try await repo.fetchPayments(for: sub.id)
        XCTAssertEqual(payments.map(\.id), [payment.id])
        try await repo.updateDates(id: sub.id, lastPaymentDate: "2026-11-15", nextPaymentDate: "2026-12-15")
        try await repo.deletePayment(id: payment.id)
        try await repo.updateStatus(id: sub.id, .cancelled)
        var all = try await repo.fetchAll()
        XCTAssertTrue(all.isEmpty)
        all = try await repo.fetchAllIncludingCancelled()
        XCTAssertEqual(all.count, 1)
        try await repo.delete(id: sub.id)
    }

    func testDebts() async throws {
        let repo = DebtRepository()
        let id = UUID().uuidString.lowercased()
        let saved = try await repo.create(CreateDebtParams(
            p_account_id: id, p_name: nil, p_currency: "rub", p_icon: nil, p_color: nil, p_counterparty_name: "Катя",
            p_counterparty_contact: nil, p_due_date: "2026-12-31", p_remind: true, p_note: nil
        ))
        XCTAssertEqual(saved, id)
        let accounts = try await AccountRepository().fetchAll()
        let debt = try XCTUnwrap(accounts.first { $0.id == id })
        _ = try await TransactionRepository().create(CreateTransactionInput(
            user_id: user, account_id: id, amount: 1_500, currency: "rub", type: "income",
            date: "2026-12-11T10:00:00", description: nil, category_id: nil, merchant_name: nil
        ))
        XCTAssertEqual(debt.accountType, .debt)
        var summary = try await repo.fetchSummary()
        XCTAssertEqual(summary.debts.first?.balance, 150_000)
        try await repo.renameAccount(accountId: id, name: "Катя Б.")
        try await repo.setClosed(accountId: id, closed: true)
        summary = try await repo.fetchSummary()
        XCTAssertEqual(summary.debts.first?.isClosed, true)
        let all = try await repo.fetchAll()
        XCTAssertEqual(all.count, 1)
        try await repo.delete(accountId: id)
        let left = try await AccountRepository().fetchAll()
        XCTAssertTrue(left.isEmpty)
    }

    func testGoalsAndChallenges() async throws {
        let goals = SavingsGoalRepository()
        let goal = try await goals.create(CreateSavingsGoalInput(
            user_id: user, name: "Отпуск", icon: "🏝️", color: "#000", target_amount: 1_000, deadline: "2027-06-01", account_id: nil,
            reminder_enabled: false, priority: 0, interest_rate: 0, interest_type: "annual", interest_compound: false
        ))
        let put = try await goals.addContribution(CreateContributionInput(user_id: user, goal_id: goal.id, amount: 1_000, type: "contribution", note: nil))
        var all = try await goals.fetchAll()
        XCTAssertEqual(all.first?.currentAmount, 100_000)
        XCTAssertEqual(all.first?.status, .completed)
        try await goals.deleteContribution(id: put.id)
        all = try await goals.fetchAll()
        XCTAssertEqual(all.first?.currentAmount, 0)
        XCTAssertEqual(all.first?.status, .active)
        let contributions = try await goals.fetchContributions(goalId: goal.id)
        XCTAssertTrue(contributions.isEmpty)

        let challenges = SavingsChallengeRepository()
        let challenge = try await challenges.create(CreateChallengeInput(
            user_id: user, type: "no_cafe", title: "Без кафе", description: nil, target_amount: nil, duration_days: 7,
            start_date: "2026-12-11", end_date: "2026-12-18", status: "active", progress_amount: 0, category_id: nil, linked_goal_id: goal.id
        ))
        try await challenges.updateProgress(id: challenge.id, amount: 500)
        try await challenges.updateStatus(id: challenge.id, status: .completed)
        let done = try await challenges.fetchCompleted()
        XCTAssertEqual(done.map(\.id), [challenge.id])
        try await challenges.delete(id: challenge.id)
        try await goals.delete(id: goal.id)
    }

    func testDeposits() async throws {
        let repo = DepositRepository(), money = DepositContributionRepository()
        let vault = try await account("Вклад", type: .deposit)
        let deposit = try await repo.create(CreateDepositInput(
            user_id: user, account_id: vault.id, interest_rate: 16.5, compound_frequency: "monthly", start_date: "2026-12-01",
            end_date: "2027-12-01", return_to_account_id: nil, notes: nil
        ))
        let put = try await money.create(CreateDepositContributionInput(
            user_id: user, deposit_id: deposit.id, amount: 500_000, contributed_at: "2026-12-01", source_account_id: nil,
            source_currency: nil, source_amount: nil, fx_rate: nil, transfer_group_id: nil
        ))
        let all = try await money.fetchAll()
        XCTAssertEqual(all.map(\.id), [put.id])
        let forAccount = try await repo.fetchForAccount(vault.id)
        XCTAssertEqual(forAccount?.id, deposit.id)
        let active = try await repo.fetchActive()
        XCTAssertEqual(active.count, 1)
        try await money.delete(id: put.id)
        try await repo.delete(id: deposit.id)
    }

    func testNetWorth() async throws {
        let assets = AssetRepository(), holdings = InvestmentHoldingRepository()
        let asset = try await assets.create(CreateAssetInput(
            user_id: user, name: "Портфель", category: "investment", current_value: 0, currency: "USD",
            icon: nil, color: nil, notes: nil, acquired_date: nil
        ))
        let holding = try await holdings.create(CreateHoldingInput(
            userId: user, assetId: asset.id, ticker: "AAPL", kind: .stock, quantity: 2, costBasis: 30_000,
            lastPrice: 250.5, lastPriceDate: "2026-12-11", notes: nil
        ))
        var all = try await assets.fetchAll()
        XCTAssertEqual(all.first?.currentValue, 50_100)
        try await holdings.updatePrice(id: holding.id, lastPrice: 300, lastPriceDate: "2026-12-12")
        all = try await assets.fetchAll()
        XCTAssertEqual(all.first?.currentValue, 60_000)
        let own = try await holdings.fetchForAsset(asset.id)
        XCTAssertEqual(own.count, 1)

        let loans = LiabilityRepository()
        let loan = try await loans.create(CreateLiabilityInput(
            user_id: user, name: "Ипотека", category: "mortgage", current_balance: 100, original_amount: nil, interest_rate: nil,
            currency: "RUB", icon: nil, color: nil, notes: nil, monthly_payment: nil, end_date: nil
        ))
        let fetched = try await loans.fetchAll()
        XCTAssertEqual(fetched.map(\.id), [loan.id])

        let snapshots = NetWorthSnapshotRepository()
        for total in [1, 2] as [Int64] {
            _ = try await snapshots.upsertToday(accountsTotal: total, assetsTotal: 0, liabilitiesTotal: 0, netWorth: total, currency: "RUB")
        }
        let history = try await snapshots.fetchForUser()
        XCTAssertEqual(history.map(\.netWorth), [2])
        try await assets.delete(id: asset.id)
        let orphans = try await holdings.fetchAll()
        XCTAssertTrue(orphans.isEmpty)
    }

    func testTheJournalAndTheRest() async throws {
        let notes = FinancialNoteRepository()
        for n in 0..<5 {
            _ = try await notes.create(CreateNoteInput(
                id: nil, user_id: user, title: "Запись \(n)", content: "Купил 100% хлопок", transaction_id: nil,
                tags: ["дом", "тег\(n)"], mood: "good", photo_urls: nil, note_type: "freeform", period_start: nil, period_end: nil
            ))
        }
        let page = try await notes.fetchPage(limit: 2, after: nil)
        XCTAssertEqual(page.count, 2)
        let found = try await notes.search(query: "100% хлоп")
        XCTAssertEqual(found.count, 5)
        let tags = try await notes.fetchAllTags()
        XCTAssertEqual(Set(tags), ["дом", "тег0", "тег1", "тег2", "тег3", "тег4"])
        try await notes.update(id: page[0].id, UpdateNoteInput(title: "Новая", mood: .some(nil)))
        try await notes.delete(id: page[1].id)

        let days = NoSpendDayRepository()
        try await days.add("2026-12-10")
        try await days.add("2026-12-10")
        var marked = try await days.fetchAll()
        XCTAssertEqual(marked, ["2026-12-10"])
        try await days.remove("2026-12-10")
        marked = try await days.fetchAll()
        XCTAssertEqual(marked, [])

        let a = try await account("А"), b = try await account("Б")
        let defaults = UserAccountDefaultsRepository()
        try await defaults.upsert(accountId: a.id, defaultSourceId: b.id)
        try await defaults.upsert(accountId: a.id, defaultSourceId: b.id)
        let mine = try await defaults.fetchFor(accountId: a.id)
        XCTAssertEqual(mine?.defaultSourceId, b.id)
        let settlements = try await SettlementRepository().fetchForAccount(a.id)
        XCTAssertTrue(settlements.isEmpty)
        let marks = try await TransactionMemberSettlementRepository().fetchForAccount(a.id)
        XCTAssertTrue(marks.isEmpty)
        let scan = try await ReceiptScanRepository().scan(forTransaction: UUID().uuidString)
        XCTAssertNil(scan)
    }
}
