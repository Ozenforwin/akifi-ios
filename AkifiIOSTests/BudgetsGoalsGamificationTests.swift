import XCTest
@testable import AkifiIOS

/// Stream S2b of the UX audit (2026-11-29): the Budgets tab's demo gate and
/// summary line, the settlement double-tap guard, savings goal edits and
/// the 100 % moment, and the phone-side achievement engine + queue.
final class BudgetsGoalsGamificationTests: XCTestCase {

    // MARK: - Factories

    private let me = "user-me"
    private let partner = "user-partner"

    private func budget(_ id: String, amount: Int64 = 30_000_00, period: BillingPeriod = .monthly, currency: String? = "RUB", userId: String? = nil) -> Budget {
        Budget(id: id, userId: userId ?? me, amount: amount, billingPeriod: period, currency: currency)
    }

    private func metrics(spent: Int64, limit: Int64, remainingDays: Int = 10) -> BudgetMetrics {
        BudgetMetrics(
            spent: spent, effectiveLimit: limit, remaining: limit - spent,
            utilization: limit > 0 ? Int(spent * 100 / limit) : 0,
            totalDays: 30, elapsedDays: 30 - remainingDays, remainingDays: remainingDays,
            safeToSpendDaily: 0, paceRatio: 1, riskLevel: .low, status: .onTrack,
            progressColor: "#10B981", subscriptionCommitted: 0, freeRemaining: limit - spent
        )
    }

    private let rubContext: BudgetMath.CurrencyContext = ([:], [:], "RUB")

    private func day(_ offset: Int, from now: Date = Date()) -> String {
        AppDateFormatters.isoDate.string(from: Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now)
    }

    private func tx(
        _ id: String,
        userId: String? = nil,
        type: TransactionType = .expense,
        date: String? = nil,
        categoryId: String? = "cat",
        transferGroupId: String? = nil,
        autoTransferGroupId: String? = nil
    ) -> Transaction {
        Transaction(
            id: id, userId: userId ?? me, accountId: "acc", amount: 100_00, currency: "RUB",
            description: nil, categoryId: categoryId, type: type, date: date ?? day(0),
            merchantName: nil, merchantFuzzy: nil, transferGroupId: transferGroupId,
            autoTransferGroupId: autoTransferGroupId,
            status: nil, createdAt: nil, updatedAt: nil
        )
    }

    private func achievement(_ key: String, id: String? = nil, condition: Int? = nil, points: Int = 10, sortOrder: Int = 0) -> Achievement {
        Achievement(
            id: id ?? "id-\(key)", key: key, category: .gettingStarted,
            nameRu: "RU \(key)", nameEn: "EN \(key)", descriptionRu: nil, descriptionEn: nil,
            icon: "⭐", tier: .bronze, points: points, conditionType: "count",
            conditionValue: condition, triggerType: "transaction", isSecret: false, sortOrder: sortOrder
        )
    }

    private func goal(_ id: String, current: Int64, target: Int64, status: SavingsGoalStatus = .active, userId: String? = nil) -> SavingsGoal {
        SavingsGoal(id: id, userId: userId ?? me, name: "Goal \(id)", icon: "🎯", color: "#4ADE80",
                    targetAmount: target, currentAmount: current, status: status)
    }

    // MARK: - Demo gate

    func testDemoGate_realItemsAlwaysWin() {
        // A new user who created a budget sees it, not the demo (they used
        // to see the demo again and create a duplicate).
        XCTAssertEqual(BudgetOverview.content(hasItems: true, hasTransactions: false, isLoading: false), .list)
        XCTAssertEqual(BudgetOverview.content(hasItems: true, hasTransactions: true, isLoading: true), .list)
    }

    func testDemoGate_demoOnlyForBrandNewUserWithEmptySegment() {
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: false, isLoading: false), .demo)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: true, isLoading: false), .empty)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: true, isLoading: true), .loading)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: false, isLoading: true), .loading)
    }

    // MARK: - Summary line

    func testSummary_needsTwoBudgets() {
        XCTAssertNil(BudgetOverview.summary(budgets: [budget("a")], metrics: [metrics(spent: 0, limit: 100)], currencyContext: rubContext))
        XCTAssertNil(BudgetOverview.summary(budgets: [], metrics: [], currencyContext: rubContext))
    }

    func testSummary_sumsRemainingAndLimit() throws {
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("a"), budget("b")],
            metrics: [metrics(spent: 10_000_00, limit: 30_000_00), metrics(spent: 2_000_00, limit: 5_000_00)],
            currencyContext: rubContext
        ))
        XCTAssertEqual(s.limit, 35_000_00)
        XCTAssertEqual(s.remaining, 23_000_00)
        XCTAssertEqual(s.daysLeft, 10)
        XCTAssertTrue(s.isMonthly)
    }

    func testSummary_neverNegative() throws {
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("a"), budget("b")],
            metrics: [metrics(spent: 50_000_00, limit: 30_000_00), metrics(spent: 0, limit: 5_000_00)],
            currencyContext: rubContext
        ))
        XCTAssertEqual(s.remaining, 0)
    }

    /// ADR-001: each budget's numbers are in its own currency — converted
    /// to base before summing, never added as-is.
    func testSummary_convertsEachBudgetToBase() throws {
        let ctx: BudgetMath.CurrencyContext = ([:], ["USD": 1, "RUB": 100], "RUB")
        let s = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("rub", currency: "RUB"), budget("usd", currency: "USD")],
            metrics: [metrics(spent: 0, limit: 1_000_00), metrics(spent: 2_00, limit: 10_00)],
            currencyContext: ctx
        ))
        // 1 000 ₽ + $10 (= 1 000 ₽) limit; $2 (= 200 ₽) spent.
        XCTAssertEqual(s.limit, 2_000_00)
        XCTAssertEqual(s.remaining, 1_800_00)
    }

    func testSummary_daysOnlyWhenAllWindowsEndTogether() throws {
        let mixed = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("a"), budget("b", period: .weekly)],
            metrics: [metrics(spent: 0, limit: 100, remainingDays: 10), metrics(spent: 0, limit: 100, remainingDays: 3)],
            currencyContext: rubContext
        ))
        XCTAssertNil(mixed.daysLeft)
        XCTAssertFalse(mixed.isMonthly)

        let sameEnd = try XCTUnwrap(BudgetOverview.summary(
            budgets: [budget("a"), budget("b", period: .weekly)],
            metrics: [metrics(spent: 0, limit: 100, remainingDays: 4), metrics(spent: 0, limit: 100, remainingDays: 4)],
            currencyContext: rubContext
        ))
        XCTAssertEqual(sameEnd.daysLeft, 4)
        XCTAssertFalse(sameEnd.isMonthly, "a weekly budget — «до конца периода», not «месяца»")
    }

    // MARK: - Card subtitle

    func testCardSubtitle_dropsCategoryThatRepeatsTheName() {
        XCTAssertEqual(BudgetOverview.cardSubtitle(name: "Groceries", categoryNames: "Groceries", period: "1–30 Nov"), "1–30 Nov")
        XCTAssertEqual(BudgetOverview.cardSubtitle(name: "продукты ", categoryNames: "Продукты", period: "1–30 ноя"), "1–30 ноя")
        XCTAssertEqual(BudgetOverview.cardSubtitle(name: "Еда", categoryNames: "Продукты, Кафе", period: "1–30 ноя"), "Продукты, Кафе · 1–30 ноя")
    }

    // MARK: - Settlement double tap

    func testInFlightGuard_secondBeginIsRefusedUntilEnd() {
        var guardState = InFlightGuard()
        XCTAssertFalse(guardState.isBusy)
        XCTAssertTrue(guardState.begin("settlement"))
        XCTAssertFalse(guardState.begin("settlement"), "a second tap must not start a second write")
        XCTAssertTrue(guardState.isBusy)
        XCTAssertTrue(guardState.begin("other"), "keys are independent")
        guardState.end("settlement")
        XCTAssertFalse(guardState.isActive("settlement"))
        XCTAssertTrue(guardState.begin("settlement"))
    }

    @MainActor
    func testSettlementViewModel_startsIdle() {
        let vm = SettlementViewModel()
        XCTAssertFalse(vm.isRecordingSettlement)
        XCTAssertEqual(SettlementViewModel.settlementWriteKey, "settlement")
    }

    // MARK: - Savings goals

    func testReachedTarget_onlyOnTheCrossing() {
        XCTAssertTrue(SavingsViewModel.reachedTarget(before: 90_00, after: 100_00, target: 100_00))
        XCTAssertTrue(SavingsViewModel.reachedTarget(before: 0, after: 150_00, target: 100_00))
        XCTAssertFalse(SavingsViewModel.reachedTarget(before: 100_00, after: 120_00, target: 100_00), "already reached")
        XCTAssertFalse(SavingsViewModel.reachedTarget(before: 50_00, after: 99_99, target: 100_00))
        XCTAssertFalse(SavingsViewModel.reachedTarget(before: 120_00, after: 80_00, target: 100_00), "a withdrawal")
        XCTAssertFalse(SavingsViewModel.reachedTarget(before: 0, after: 0, target: 0))
    }

    private func draft(target: Int64, deadline: String? = nil, accountId: String? = nil) -> SavingsGoalFormView.GoalDraft {
        SavingsGoalFormView.GoalDraft(
            name: "New name", icon: "🏠", color: "#60A5FA", targetAmount: target,
            deadline: deadline, accountId: accountId,
            interest: SavingsViewModel.GoalInterest(rate: 150, type: "annual", compound: true)
        )
    }

    func testEditInput_lowerTargetCompletesTheGoal() {
        let input = SavingsViewModel.editInput(for: goal("g", current: 80_00, target: 100_00), draft: draft(target: 80_00))
        XCTAssertEqual(input.status, .completed)
        if case .set = input.completedAt {} else { XCTFail("completed_at must be set") }
        XCTAssertEqual(input.interestRate, 100, "clamped to the DB CHECK")
    }

    func testEditInput_higherTargetReopensACompletedGoal() {
        let input = SavingsViewModel.editInput(for: goal("g", current: 100_00, target: 100_00, status: .completed), draft: draft(target: 200_00))
        XCTAssertEqual(input.status, .active)
        XCTAssertEqual(input.completedAt, .clear)
    }

    func testEditInput_keepsStatusOtherwise() {
        let input = SavingsViewModel.editInput(for: goal("g", current: 10_00, target: 100_00), draft: draft(target: 120_00))
        XCTAssertEqual(input.status, .active)
        XCTAssertEqual(input.completedAt, .keep)
    }

    /// A cleared deadline / account must reach the server as null — left
    /// out, the old value would stay.
    func testEditInput_encodesClearedFieldsAsNull() throws {
        let input = SavingsViewModel.editInput(for: goal("g", current: 10_00, target: 100_00), draft: draft(target: 120_00))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        XCTAssertTrue(object["deadline"] is NSNull)
        XCTAssertTrue(object["account_id"] is NSNull)
        XCTAssertNil(object["completed_at"], "keep = not sent")
        XCTAssertEqual(object["target_amount"] as? Int, 120_00)
        XCTAssertEqual(object["status"] as? String, "active")

        let reopened = SavingsViewModel.editInput(for: goal("g", current: 100_00, target: 100_00, status: .completed), draft: draft(target: 200_00))
        let reopenedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(reopened)) as? [String: Any])
        XCTAssertTrue(reopenedObject["completed_at"] is NSNull)
    }

    // MARK: - Celebration queue

    func testQueue_fifoAndEachOnce() {
        var queue = CelebrationQueue()
        let a = Celebration.achievement(achievement("tx_10"))
        XCTAssertTrue(queue.enqueue(a))
        XCTAssertTrue(queue.enqueue(.streak(days: 7)))
        XCTAssertFalse(queue.enqueue(a), "the same unlock never shows twice")
        XCTAssertEqual(queue.next(), a)
        XCTAssertFalse(queue.enqueue(a), "not even after it was shown")
        XCTAssertEqual(queue.next(), .streak(days: 7))
        XCTAssertNil(queue.next())
        XCTAssertTrue(queue.isEmpty)
    }

    func testQueue_burstShowsTheMostValuableFew() {
        let list = [
            achievement("a", points: 10, sortOrder: 1),
            achievement("b", points: 200, sortOrder: 2),
            achievement("c", points: 50, sortOrder: 3),
            achievement("d", points: 50, sortOrder: 0),
            achievement("e", points: 5, sortOrder: 4)
        ]
        XCTAssertEqual(CelebrationQueue.burst(list).map(\.key), ["b", "d", "c"])
        XCTAssertEqual(CelebrationQueue.burst(list, limit: 0), [])
        XCTAssertEqual(CelebrationQueue.burst([achievement("x")]).map(\.key), ["x"])
    }

    // MARK: - Achievement evaluator

    func testEvaluator_countsOwnOperationsAndTransfersOnce() {
        let input = AchievementEvaluator.Input(
            userId: me,
            transactions: [
                tx("1"), tx("2", type: .income),
                tx("t1", type: .transfer, transferGroupId: "g1"), tx("t2", type: .transfer, transferGroupId: "g1"),
                // An auto-transfer: the expense counts, its legs don't.
                tx("auto", autoTransferGroupId: "ag"),
                tx("leg1", type: .transfer, transferGroupId: "lg", autoTransferGroupId: "ag"),
                tx("leg2", type: .transfer, transferGroupId: "lg", autoTransferGroupId: "ag"),
                tx("p", userId: partner)
            ],
            accounts: [], budgets: [], goals: []
        )
        XCTAssertEqual(AchievementEvaluator.measure(input)[.operations], 4)
    }

    func testEvaluator_unlocksReachedCountsOnly() {
        let catalog = [achievement("first_transaction", condition: 1), achievement("tx_10", condition: 10), achievement("ai_first_query", condition: 1)]
        let input = AchievementEvaluator.Input(userId: me, transactions: (0..<3).map { tx("t\($0)") }, accounts: [], budgets: [], goals: [])
        let newly = AchievementEvaluator.newlyUnlocked(achievements: catalog, existing: [], input: input)
        XCTAssertEqual(newly.map(\.key), ["first_transaction"], "AI achievements need events the phone doesn't keep")

        let values = AchievementEvaluator.measure(input)
        XCTAssertEqual(AchievementEvaluator.progress(of: catalog[1], values: values) ?? -1, 0.3, accuracy: 0.0001)
        XCTAssertNil(AchievementEvaluator.progress(of: catalog[2], values: values))
    }

    func testEvaluator_skipsWhatIsAlreadyUnlocked() {
        let first = achievement("first_transaction", condition: 1)
        let existing = [UserAchievement(id: "ua", userId: me, achievementId: first.id, unlockedAt: "2026-03-01T10:00:00+00:00", progress: 1, notified: true)]
        let input = AchievementEvaluator.Input(userId: me, transactions: [tx("1")], accounts: [], budgets: [], goals: [])
        XCTAssertTrue(AchievementEvaluator.newlyUnlocked(achievements: [first], existing: existing, input: input).isEmpty)

        // A locked row with progress doesn't block the unlock.
        let lockedRow = [UserAchievement(id: "ua", userId: me, achievementId: first.id, unlockedAt: nil, progress: 0.5, notified: false)]
        XCTAssertEqual(AchievementEvaluator.newlyUnlocked(achievements: [first], existing: lockedRow, input: input).count, 1)
    }

    func testEvaluator_streakFromOwnDaysUpToToday() {
        let now = Date()
        let own = (0..<3).map { tx("d\($0)", date: day(-$0, from: now)) }
        let partnersDay = tx("p", userId: partner, date: day(-3, from: now))
        let input = AchievementEvaluator.Input(userId: me, transactions: own + [partnersDay], accounts: [], budgets: [], goals: [], now: now)
        XCTAssertEqual(AchievementEvaluator.measure(input)[.streakDays], 3, "a partner's operation doesn't extend my streak")
        let streak3 = achievement("streak_3", condition: 3)
        XCTAssertEqual(AchievementEvaluator.newlyUnlocked(achievements: [streak3], existing: [], input: input).count, 1)
    }

    func testEvaluator_goalsAndCategories() {
        let input = AchievementEvaluator.Input(
            userId: me,
            transactions: [tx("1"), tx("2", categoryId: nil)],
            accounts: [], budgets: [budget("b")],
            goals: [goal("g1", current: 60_00, target: 100_00), goal("g2", current: 0, target: 100_00), goal("x", current: 100_00, target: 100_00, userId: partner)]
        )
        let values = AchievementEvaluator.measure(input)
        XCTAssertEqual(values[.goals], 2)
        XCTAssertEqual(values[.bestGoalPercent] ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(values[.anyGoalFunded], 1)
        XCTAssertEqual(values[.categorizedShare] ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(values[.activeBudgets], 1)

        let keys = AchievementEvaluator.newlyUnlocked(
            achievements: [
                achievement("savings_50", condition: 50), achievement("savings_75", condition: 75),
                achievement("first_savings_goal", condition: 1), achievement("savings_3_goals", condition: 3),
                achievement("all_categorized", condition: 1), achievement("first_budget", condition: 1)
            ],
            existing: [], input: input
        ).map(\.key)
        XCTAssertEqual(Set(keys), ["savings_50", "first_savings_goal", "first_budget"])
    }

    func testDisplayProgress_neverBelowStored() {
        XCTAssertEqual(AchievementEvaluator.displayProgress(stored: 0.8, local: 0.3), 0.8)
        XCTAssertEqual(AchievementEvaluator.displayProgress(stored: 0.2, local: 0.6), 0.6)
        XCTAssertEqual(AchievementEvaluator.displayProgress(stored: 0.2, local: nil), 0.2)
        XCTAssertEqual(AchievementEvaluator.displayProgress(stored: 3, local: nil), 1)
    }

    // MARK: - Achievement language

    func testAchievementName_followsTheAppLanguage() {
        XCTAssertEqual(Achievement.pick(ru: "Первая операция", en: "First transaction", language: "ru"), "Первая операция")
        XCTAssertEqual(Achievement.pick(ru: "Первая операция", en: "First transaction", language: "en"), "First transaction")
        XCTAssertEqual(Achievement.pick(ru: "Первая операция", en: "First transaction", language: "es"), "First transaction", "no Spanish in the catalogue — English")
    }
}
