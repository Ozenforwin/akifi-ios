import XCTest
@testable import AkifiIOS

/// Category prediction, «repeat recent» and defaults from history.
final class QuickEntryPredictorTests: XCTestCase {

    private func rank(
        _ text: String,
        type: TransactionType = .expense,
        accountId: String? = nil,
        at entryDate: Date = QE.now,
        hints: [QuickEntryParse.CategoryHint] = [],
        context: QuickEntryContext
    ) -> [QuickEntryCategorySuggestion] {
        QuickEntryPredictor.rankCategories(
            text: text, type: type, accountId: accountId, entryDate: entryDate,
            nameHints: hints, context: context, now: QE.now
        )
    }

    // MARK: - Same text

    func testSameTextUsesTheMostRecentCategory() {
        let context = QE.context(transactions: [
            // Filed under «Продукты» three times long ago, under «Кафе» yesterday.
            QE.tx("t1", "кофе", amount: 30000, category: "cat-food", raw: "2026-09-01T09:00:00"),
            QE.tx("t2", "Кофе", amount: 30000, category: "cat-food", raw: "2026-09-02T09:00:00"),
            QE.tx("t3", "кофе", amount: 30000, category: "cat-food", raw: "2026-09-03T09:00:00"),
            QE.tx("t4", "Кофе!", amount: 30000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
        ])
        let result = rank("кофе", context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-cafe")
        XCTAssertEqual(result.first?.reason, .sameText)
        XCTAssertGreaterThanOrEqual(result.first!.confidence, QuickEntryPredictor.autoApplyThreshold)
        XCTAssertEqual(result[1].categoryId, "cat-food")
        XCTAssertLessThan(result[1].confidence, result[0].confidence)
    }

    func testMerchantCountsAsSameText() {
        let context = QE.context(transactions: [
            QE.tx("t1", nil, amount: 50000, category: "cat-food", raw: "2026-11-20T18:00:00", merchant: "Пятёрочка"),
        ])
        let result = rank("пятерочка", context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-food")
        XCTAssertEqual(result.first?.reason, .sameText)
    }

    func testInflectedTextIsTheSameText() {
        let context = QE.context(transactions: [
            QE.tx("t1", "Зарплата", amount: 15_000_000, category: "cat-salary", type: .income, raw: "2026-11-05T10:00:00"),
        ])
        XCTAssertEqual(rank("зарплату", type: .income, context: context).first?.categoryId, "cat-salary")
    }

    // MARK: - Types never mix

    func testExpenseAndIncomeAreSeparate() {
        let context = QE.context(transactions: [
            QE.tx("t1", "подарок", amount: 500000, category: "cat-gifts", type: .income, raw: "2026-11-20T10:00:00"),
        ])
        XCTAssertTrue(rank("подарок", type: .expense, context: context).allSatisfy { $0.categoryId != "cat-gifts" })
        XCTAssertEqual(rank("подарок", type: .income, context: context).first?.categoryId, "cat-gifts")
        XCTAssertTrue(rank("кофе", type: .transfer, context: context).isEmpty)
    }

    // MARK: - Hidden and shared categories (DataStore.displayCategories rules)

    func testHiddenCategoryIsNeverSuggested() {
        let hidden = QE.category("cat-old", "Старое кафе", active: false)
        let context = QE.context(
            categories: [QE.cafe, QE.groceries, hidden],
            transactions: [QE.tx("t1", "латте", amount: 30000, category: "cat-old", raw: "2026-11-26T09:00:00")]
        )
        XCTAssertTrue(rank("латте", context: context).isEmpty)
        XCTAssertTrue(rank("", context: context).allSatisfy { $0.categoryId != "cat-old" })
    }

    func testPartnerDuplicateCountsForTheDisplayTwin() {
        // The partner's «Кафе» on a shared account dedups onto mine.
        let partnerCafe = QE.category("cat-partner-cafe", "Кафе", userId: QE.partner, createdAt: "2025-01-01T00:00:00Z")
        let categories = [QE.cafe, QE.groceries, partnerCafe]
        let display = [QE.cafe, QE.groceries]   // what DataStore.displayCategories returns
        let context = QE.context(
            categories: categories,
            display: display,
            transactions: [QE.tx("t1", "латте", amount: 30000, category: "cat-partner-cafe", raw: "2026-11-26T09:00:00", userId: QE.partner)]
        )
        XCTAssertEqual(context.displayCategoryIdById["cat-partner-cafe"], "cat-cafe")
        XCTAssertEqual(rank("латте", context: context).first?.categoryId, "cat-cafe")
    }

    func testHiddenCategoryWithAVisibleTwinMapsToTheTwin() {
        let myHiddenCafe = QE.category("cat-my-cafe", "Кафе", active: false)
        let sharedCafe = QE.category("cat-shared-cafe", "Кафе", userId: QE.partner)
        let context = QE.context(
            categories: [myHiddenCafe, sharedCafe],
            display: [sharedCafe],
            transactions: [QE.tx("t1", "латте", amount: 30000, category: "cat-my-cafe", raw: "2026-11-26T09:00:00")]
        )
        XCTAssertEqual(rank("латте", context: context).first?.categoryId, "cat-shared-cafe")
    }

    // MARK: - Name, similarity, frequency

    func testCategoryNameWithoutHistory() {
        let context = QE.context()
        let parse = QE.parse("такси 500", vocabulary: context.vocabulary)
        let result = rank(parse.description, hints: parse.categoryHints, context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-taxi")
        XCTAssertEqual(result.first?.reason, .categoryName)
        XCTAssertGreaterThanOrEqual(result.first!.confidence, QuickEntryPredictor.autoApplyThreshold)
    }

    func testSameTextBeatsCategoryName() {
        // The user files «такси» under «Продукты»?! Their history wins.
        let context = QE.context(transactions: [
            QE.tx("t1", "такси", amount: 50000, category: "cat-food", raw: "2026-11-25T09:00:00"),
        ])
        let parse = QE.parse("такси 500", vocabulary: context.vocabulary)
        let result = rank(parse.description, hints: parse.categoryHints, context: context)
        XCTAssertEqual(result.map(\.categoryId).prefix(2), ["cat-food", "cat-taxi"])
    }

    func testPartnersSameTextDoesNotBeatACategoryTheUserNamed() {
        // Device 2026-11-28: «кофе 350» went to «Продукты» because the
        // partner once filed «Кофе» there on the shared account, although
        // the user has a «Кофе» category. Here: «такси» / «Такси».
        let context = QE.context(transactions: [
            QE.tx("t1", "такси", amount: 50000, category: "cat-food", raw: "2026-11-25T09:00:00", userId: QE.partner),
        ])
        let parse = QE.parse("такси 500", vocabulary: context.vocabulary)
        let result = rank(parse.description, hints: parse.categoryHints, context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-taxi")
        XCTAssertEqual(result.first?.reason, .categoryName)
        XCTAssertGreaterThanOrEqual(result.first!.confidence, QuickEntryPredictor.autoApplyThreshold)
        XCTAssertEqual(result.dropFirst().first?.categoryId, "cat-food", "the partner's filing stays as a chip")
        XCTAssertLessThan(result[1].confidence, result[0].confidence)
    }

    func testOwnSameTextBeatsAPartnersAndTheName() {
        let context = QE.context(transactions: [
            QE.tx("t1", "такси", amount: 50000, category: "cat-taxi", raw: "2026-11-26T09:00:00", userId: QE.partner),
            QE.tx("t2", "такси", amount: 50000, category: "cat-food", raw: "2026-11-20T09:00:00"),
        ])
        let parse = QE.parse("такси 500", vocabulary: context.vocabulary)
        let result = rank(parse.description, hints: parse.categoryHints, context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-food", "the user's own most recent filing is the correction to learn")
        XCTAssertEqual(result.first?.reason, .sameText)
    }

    func testPartnersSameTextStillHelpsWithoutAName() {
        let context = QE.context(transactions: [
            QE.tx("t1", "пятёрочка", amount: 50000, category: "cat-food", raw: "2026-11-25T09:00:00", userId: QE.partner),
        ])
        let result = rank("пятерочка", context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-food")
        XCTAssertEqual(result.first?.reason, .sameText)
    }

    func testSimilarText() {
        let context = QE.context(transactions: [
            QE.tx("t1", "латте с собой", amount: 30000, category: "cat-cafe", raw: "2026-11-20T09:00:00"),
            QE.tx("t2", "хлеб молоко", amount: 30000, category: "cat-food", raw: "2026-11-21T19:00:00"),
        ])
        let result = rank("латте большой", context: context)
        XCTAssertEqual(result.first?.categoryId, "cat-cafe")
        XCTAssertEqual(result.first?.reason, .similarText)
    }

    func testFrequencyFollowsTimeOfDayAndStaysBelowAutoApply() {
        var rows: [Transaction] = []
        // Mornings: «Кафе»; evenings: «Продукты». Same counts, same days.
        for day in 10...20 {
            rows.append(QE.tx("m\(day)", "утро \(day)", amount: 30000, category: "cat-cafe", raw: "2026-11-\(day)T08:30:00"))
            rows.append(QE.tx("e\(day)", "вечер \(day)", amount: 90000, category: "cat-food", raw: "2026-11-\(day)T20:00:00"))
        }
        let context = QE.context(transactions: rows)
        let morning = rank("", at: QE.date(2026, 11, 27, 8, 40), context: context)
        let evening = rank("", at: QE.date(2026, 11, 27, 20, 10), context: context)
        XCTAssertEqual(morning.first?.categoryId, "cat-cafe")
        XCTAssertEqual(evening.first?.categoryId, "cat-food")
        XCTAssertEqual(morning.first?.reason, .frequent)
        XCTAssertTrue(morning.allSatisfy { $0.confidence < QuickEntryPredictor.autoApplyThreshold })
    }

    func testRecentUseOutweighsOldUse() {
        var rows: [Transaction] = []
        for i in 0..<5 { rows.append(QE.tx("old\(i)", "x\(i)", amount: 100, category: "cat-food", raw: "2026-01-1\(i)T12:00:00")) }
        for i in 0..<3 { rows.append(QE.tx("new\(i)", "y\(i)", amount: 100, category: "cat-cafe", raw: "2026-11-2\(i)T12:00:00")) }
        XCTAssertEqual(rank("", context: QE.context(transactions: rows)).first?.categoryId, "cat-cafe")
    }

    func testTransfersAreNotHistory() {
        let context = QE.context(transactions: [
            QE.tx("t1", "кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-26T09:00:00", transferGroupId: "g1"),
        ])
        XCTAssertTrue(context.history.isEmpty)
        XCTAssertTrue(rank("кофе", context: context).isEmpty)
    }

    func testHistoryType() {
        let context = QE.context(transactions: [
            QE.tx("t1", "Аренда квартиры", amount: 3_000_000, category: nil, type: .income, raw: "2026-11-01T10:00:00"),
            QE.tx("t2", "кофе", amount: 30000, category: nil, raw: "2026-11-01T10:00:00"),
            QE.tx("t3", "кофе", amount: 30000, category: nil, type: .income, raw: "2026-11-02T10:00:00"),
        ])
        XCTAssertEqual(QuickEntryPredictor.historyType(for: "аренда квартиры", context: context), .income)
        XCTAssertNil(QuickEntryPredictor.historyType(for: "кофе", context: context), "both types seen")
        XCTAssertNil(QuickEntryPredictor.historyType(for: "новое", context: context))
    }

    // MARK: - Repeat recent

    func testRepeatCandidates() {
        let context = QE.context(transactions: [
            QE.tx("t1", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
            QE.tx("t2", "кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-25T09:00:00"),
            QE.tx("t3", "Кофе", amount: 35000, category: "cat-cafe", raw: "2026-11-24T09:00:00"),
            QE.tx("t4", "Такси", amount: 50000, category: "cat-taxi", account: "acc-cash", raw: "2026-11-23T09:00:00"),
            // A partner's one-off on a shared account — not mine to repeat.
            QE.tx("t5", "Пиво", amount: 20000, category: "cat-food", raw: "2026-11-26T22:00:00", userId: QE.partner),
            // Deleted account.
            QE.tx("t6", "Обед", amount: 40000, category: "cat-food", account: "acc-gone", raw: "2026-11-26T13:00:00"),
            // Nothing to repeat: no description, no category.
            QE.tx("t7", nil, amount: 10000, category: nil, raw: "2026-11-26T15:00:00"),
            QE.tx("t8", "Зарплата", amount: 15_000_000, category: "cat-salary", type: .income, raw: "2026-11-05T10:00:00"),
        ])
        let all = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now)
        XCTAssertEqual(all.map(\.sourceTransactionId), ["t1", "t3", "t4", "t8"])
        XCTAssertEqual(all[0].useCount, 2)
        XCTAssertEqual(all[0].amount, 300)
        XCTAssertEqual(all[0].currencyCode, "RUB")
        XCTAssertEqual(all[0].amountNative, 30000)

        let expenses = QuickEntryPredictor.repeatCandidates(context: context, type: .expense, limit: 2, now: QE.now)
        XCTAssertEqual(expenses.map(\.sourceTransactionId), ["t1", "t3"])
        XCTAssertEqual(QuickEntryPredictor.repeatCandidates(context: context, type: .income, now: QE.now).map(\.sourceTransactionId), ["t8"])
    }

    func testRepeatOfAForeignEntryRepeatsTheForeignAmount() {
        // 50 000 VND entered on a RUB account (ADR-001: native 190 ₽).
        let context = QE.context(transactions: [
            QE.tx("t1", "Фо бо", amount: 19000, category: "cat-cafe", raw: "2026-11-26T12:00:00",
                  foreignAmount: 50000, foreignCurrency: "vnd"),
        ])
        let item = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now).first!
        XCTAssertEqual(item.amount, 50000)
        XCTAssertEqual(item.currencyCode, "VND")
        XCTAssertEqual(item.amountNative, 19000)
        XCTAssertEqual(item.accountCurrency, "RUB")

        let draft = QuickEntryEngine.draft(repeating: item, context: context, now: QE.now)
        XCTAssertEqual(draft.amount, 50000)
        XCTAssertEqual(draft.currencyCode, "VND")
        XCTAssertEqual(draft.accountId, "acc-card")
        XCTAssertEqual(draft.categoryId, "cat-cafe")
        XCTAssertEqual(draft.description, "Фо бо")
        XCTAssertEqual(draft.date, QE.now)
    }

    func testRepeatDropsAHiddenCategory() {
        let hidden = QE.category("cat-old", "Старое", active: false)
        let context = QE.context(
            categories: [QE.cafe, hidden],
            transactions: [QE.tx("t1", "Кофе", amount: 30000, category: "cat-old", raw: "2026-11-26T09:00:00")]
        )
        let item = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now).first!
        XCTAssertNil(item.categoryId)
        XCTAssertNil(QuickEntryEngine.draft(repeating: item, context: context, now: QE.now).categoryId)
    }

    // MARK: - Defaults

    func testDefaultAccountIsTheLastUsedForTheType() {
        let context = QE.context(transactions: [
            QE.tx("t1", "кофе", amount: 100, category: nil, account: "acc-cash", raw: "2026-11-26T09:00:00"),
            QE.tx("t2", "обед", amount: 100, category: nil, account: "acc-card", raw: "2026-11-25T09:00:00"),
            QE.tx("t3", "зп", amount: 100, category: nil, account: "acc-sber", type: .income, raw: "2026-11-05T09:00:00"),
        ])
        XCTAssertEqual(QuickEntryDefaults.defaultAccount(for: .expense, context: context)?.id, "acc-cash")
        XCTAssertEqual(QuickEntryDefaults.defaultAccount(for: .income, context: context)?.id, "acc-sber")
    }

    func testDefaultAccountSkipsDepositsAndPartnersAndFallsBackToPrimary() {
        let context = QE.context(transactions: [
            QE.tx("t1", "вклад", amount: 100, category: nil, account: "acc-dep", raw: "2026-11-26T09:00:00"),
            QE.tx("t2", "пиво", amount: 100, category: nil, account: "acc-sber", raw: "2026-11-26T10:00:00", userId: QE.partner),
        ])
        XCTAssertEqual(QuickEntryDefaults.defaultAccount(for: .expense, context: context)?.id, "acc-card", "primary")
        XCTAssertFalse(QuickEntryDefaults.isEligibleDefault(QE.deposit))
        XCTAssertTrue(QuickEntryDefaults.isEligibleDefault(QE.cash))
    }

    func testDefaultAccountWithoutPrimaryOrAccounts() {
        let noPrimary = QE.context(accounts: [QE.deposit, QE.sber, QE.cash])
        XCTAssertEqual(QuickEntryDefaults.defaultAccount(for: .expense, context: noPrimary)?.id, "acc-sber")
        let onlyDeposit = QE.context(accounts: [QE.deposit])
        XCTAssertNil(QuickEntryDefaults.defaultAccount(for: .expense, context: onlyDeposit))
        XCTAssertEqual(QuickEntryDefaults.currency(for: nil, context: QE.context(fallbackCurrency: "eur")), "EUR")
        XCTAssertEqual(QuickEntryDefaults.currency(for: QE.usd, context: QE.context()), "USD")
    }

    func testHourOfStoredTimestamps() {
        XCTAssertEqual(QuickEntryContext.hour(of: "2026-11-17T08:30:00"), 8)
        XCTAssertEqual(QuickEntryContext.hour(of: "2026-11-17T23:30:00+00:00"), 23)
        XCTAssertEqual(QuickEntryContext.hour(of: "2026-11-17 07:05:00+00"), 7)
        XCTAssertNil(QuickEntryContext.hour(of: "2026-11-17"))
    }
}

// MARK: - Recurring entries (device feedback 2026-11-28)

/// «Введите сумму — остальное подставим»: a bare amount takes the currency
/// and the category it keeps being entered with; «Повторить» offers habits,
/// not just the latest rows.
final class QuickEntryRecurringTests: XCTestCase {

    /// A row typed in dong on the rouble card (the native amount is irrelevant here).
    private func dong(
        _ id: String,
        _ description: String?,
        _ amount: Decimal,
        category: String?,
        raw: String,
        account: String = "acc-card",
        userId: String = QE.me
    ) -> Transaction {
        QE.tx(id, description, amount: 25_000, category: category, account: account, raw: raw,
              userId: userId, foreignAmount: amount, foreignCurrency: "VND")
    }

    private func draft(_ text: String, accountId: String? = nil, context: QuickEntryContext) -> QuickEntryDraft {
        QuickEntryEngine.draft(text: text, overrides: QuickEntryOverrides(accountId: accountId), context: context, now: QE.now)
    }

    // MARK: Category from the amount

    func testAmountAloneAppliesTheCategoryItKeepsGoingTo() {
        let context = QE.context(transactions: [
            dong("c1", nil, 81000, category: "cat-cafe", raw: "2026-11-26T09:00:00", userId: QE.partner),
            dong("c2", nil, 81000, category: "cat-cafe", raw: "2026-11-25T09:00:00", userId: QE.partner),
            dong("c3", "кофе", 81000, category: "cat-cafe", raw: "2026-11-24T09:00:00"),
            dong("f1", "хлеб", 81000, category: "cat-food", raw: "2026-10-01T19:00:00"),
        ])
        let result = draft("81000", context: context)
        XCTAssertEqual(result.amount, 81000)
        XCTAssertEqual(result.currencyCode, "VND")
        XCTAssertEqual(result.currencySource, .history)
        XCTAssertEqual(result.categoryId, "cat-cafe")
        XCTAssertEqual(result.categorySource, .history)
        XCTAssertEqual(result.suggestions.first?.reason, .sameAmount)
        XCTAssertEqual(result.suggestions.dropFirst().first?.categoryId, "cat-food", "the rarer filing stays a chip")
        XCTAssertLessThan(result.suggestions[1].confidence, QuickEntryPredictor.autoApplyThreshold)
        XCTAssertTrue(result.isReadyToSave)
    }

    func testAnAmountSeenOnceOnlyOrdersTheChips() {
        let context = QE.context(transactions: [
            dong("t1", "Такси", 150000, category: "cat-taxi", raw: "2026-11-20T20:00:00"),
            dong("b1", "Завтрак", 150000, category: "cat-cafe", raw: "2026-11-18T11:00:00"),
        ])
        let result = draft("150000", context: context)
        XCTAssertEqual(result.currencyCode, "VND")
        XCTAssertNil(result.categoryId, "two different one-offs are no habit")
        XCTAssertEqual(Set(result.suggestions.prefix(2).map(\.categoryId)), ["cat-taxi", "cat-cafe"])
        XCTAssertTrue(result.suggestions.prefix(2).allSatisfy { $0.reason == .sameAmount })
    }

    // MARK: Repeat by the typed amount

    /// «15000» → «Повторить: Алименты», however rare next to the daily ones.
    func testTheTypedAmountOffersItsMonthlyHabit() {
        let context = QE.context(categories: [QE.cafe, QE.groceries, QE.taxi, QE.kids], transactions: QE.monthlyAlimonyHistory())

        let everyday = QuickEntryPredictor.repeatCandidates(context: context, type: .expense, limit: 6, now: QE.now)
        XCTAssertEqual(everyday.count, 6)
        XCTAssertFalse(everyday.contains { $0.categoryId == "cat-kids" }, "a monthly payment never makes the everyday strip")

        let matched = QuickEntryPredictor.repeatCandidates(context: context, type: .expense, limit: 6, now: QE.now, amount: 15000)
        let first = try? XCTUnwrap(matched.first)
        XCTAssertEqual(first?.description, "Алименты", "the wording most rows share, not the newest typo")
        XCTAssertEqual(first?.categoryId, "cat-kids")
        XCTAssertEqual(first?.amount, 15000)
        XCTAssertEqual(first?.currencyCode, "RUB")
        XCTAssertEqual(first?.useCount, 4)
        XCTAssertFalse(matched.contains { $0.currencyCode == "LKR" }, "the trip's rupees aren't offered at home")
    }

    func testTheTypedCurrencyPicksTheTripsEntry() {
        let context = QE.context(categories: [QE.cafe, QE.groceries, QE.taxi, QE.kids], transactions: QE.monthlyAlimonyHistory())
        let matched = QuickEntryPredictor.repeatCandidates(
            context: context, type: .expense, limit: 6, now: QE.now, amount: 15000, currencyCode: "lkr"
        )
        XCTAssertEqual(matched.map(\.description), ["Кальянка"])
        XCTAssertEqual(matched.first?.currencyCode, "LKR")
    }

    // MARK: Repeat by the typed words

    /// «Алименты» → the entry with its amount (Vladimir, 2026-12-08:
    /// «напишу алименты — категорию предложит, а сумму нет»). The start of
    /// the word is enough; other words bring nothing.
    func testTypedWordsOfferTheEntryWithItsAmount() {
        let context = QE.context(categories: [QE.cafe, QE.groceries, QE.taxi, QE.kids], transactions: QE.monthlyAlimonyHistory())
        let matched = QuickEntryPredictor.repeatCandidates(
            context: context, type: .expense, limit: 6, now: QE.now, words: QuickEntryText.matchKeys("Алименты")
        )
        XCTAssertEqual(matched.map(\.description), ["Алименты"])
        XCTAssertEqual(matched.first?.amount, 15000)
        XCTAssertEqual(matched.first?.categoryId, "cat-kids")

        let start = QuickEntryPredictor.repeatCandidates(context: context, type: .expense, now: QE.now, words: QuickEntryText.matchKeys("алим"))
        XCTAssertEqual(start.first?.amount, 15000)
        XCTAssertTrue(QuickEntryPredictor.repeatCandidates(context: context, type: .expense, now: QE.now, words: QuickEntryText.matchKeys("абонемент")).isEmpty)
        XCTAssertTrue(QuickEntryPredictor.repeatCandidates(context: context, type: .income, now: QE.now, words: QuickEntryText.matchKeys("Алименты")).isEmpty,
                      "an expense is never offered as income")
    }

    func testAnAmountNeverEnteredOffersNothing() {
        let context = QE.context(categories: [QE.cafe, QE.groceries, QE.taxi, QE.kids], transactions: QE.monthlyAlimonyHistory())
        XCTAssertTrue(QuickEntryPredictor.repeatCandidates(context: context, type: .expense, now: QE.now, amount: 777).isEmpty)
        XCTAssertTrue(QuickEntryPredictor.repeatCandidates(context: context, type: .income, now: QE.now, amount: 15000).isEmpty,
                      "an expense amount isn't an income to repeat")
    }

    func testWordsDecideOverTheAmount() {
        let context = QE.context(transactions: [
            dong("c1", nil, 81000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
            dong("c2", nil, 81000, category: "cat-cafe", raw: "2026-11-25T09:00:00"),
            dong("c3", nil, 81000, category: "cat-cafe", raw: "2026-11-24T09:00:00"),
        ])
        let result = draft("квиз 81000", context: context)
        XCTAssertNil(result.categoryId, "«квиз» is not coffee because it cost the same")
        XCTAssertEqual(result.suggestions.first?.categoryId, "cat-cafe")
        XCTAssertLessThan(result.suggestions.first!.confidence, QuickEntryPredictor.autoApplyThreshold)
    }

    func testTheSameNumberInAnotherCurrencyIsNotTheSameAmount() {
        let context = QE.context(transactions: [
            QE.tx("r1", "Обед", amount: 30000, category: "cat-food", raw: "2026-11-26T13:00:00"),
            QE.tx("r2", "Обед", amount: 30000, category: "cat-food", raw: "2026-11-25T13:00:00"),
        ])
        let ranked = QuickEntryPredictor.rankCategories(
            text: "", type: .expense, amount: 300, currencyCode: "VND", entryDate: QE.now, context: context, now: QE.now
        )
        XCTAssertFalse(ranked.contains { $0.reason == .sameAmount })
        XCTAssertEqual(draft("300", context: context).categoryId, "cat-food", "300 ₽ — the same amount")
    }

    // MARK: Currency

    func testRecentForeignEntriesSetTheCurrencyUnlessTheAmountIsNotTypical() {
        let context = QE.context(transactions: [
            dong("v1", nil, 95000, category: "cat-food", raw: "2026-11-26T19:00:00"),
            dong("v2", nil, 95000, category: "cat-food", raw: "2026-11-25T19:00:00"),
            dong("v3", nil, 95000, category: "cat-food", raw: "2026-11-24T19:00:00"),
            QE.tx("r1", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-10-01T09:00:00"),
            QE.tx("r2", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-10-02T09:00:00"),
        ])
        XCTAssertEqual(draft("", context: context).currencyCode, "VND", "before any amount")
        let typical = draft("120000", context: context)
        XCTAssertEqual(typical.currencyCode, "VND")
        XCTAssertEqual(typical.currencySource, .history)
        XCTAssertNil(typical.categoryId, "120 000 ₫ is new")

        let small = draft("300", context: context)
        XCTAssertEqual(small.currencyCode, "RUB", "300 ₫ is less than a rouble")
        XCTAssertEqual(small.currencySource, .fallback)
        XCTAssertEqual(small.categoryId, "cat-cafe")

        XCTAssertEqual(draft("95000", context: context).categoryId, "cat-food")
    }

    func testOldForeignEntriesDoNotDecideTheCurrency() {
        // Back home: the trip ended two months ago.
        let context = QE.context(transactions: [
            dong("v1", nil, 95000, category: "cat-food", raw: "2026-09-26T19:00:00"),
            dong("v2", nil, 95000, category: "cat-food", raw: "2026-09-25T19:00:00"),
        ])
        let result = draft("95000", context: context)
        XCTAssertEqual(result.currencyCode, "RUB", "an amount once typed in dong is not a reason to switch back")
        XCTAssertEqual(result.currencySource, .fallback)
    }

    func testAOneOffCurrencyDoesNotFlipTheHabit() {
        let context = QE.context(transactions: [
            QE.tx("u1", "Netflix", amount: 110000, category: "cat-food", raw: "2026-11-26T22:00:00",
                  foreignAmount: 12, foreignCurrency: "USD"),
            dong("v1", nil, 81000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
            dong("v2", nil, 95000, category: "cat-food", raw: "2026-11-25T19:00:00"),
            dong("v3", nil, 120000, category: "cat-food", raw: "2026-11-24T19:00:00"),
            dong("v4", nil, 41000, category: "cat-cafe", raw: "2026-11-23T09:00:00"),
            dong("v5", nil, 200000, category: "cat-food", raw: "2026-11-22T19:00:00"),
        ])
        XCTAssertEqual(draft("", context: context).currencyCode, "VND", "one dollar row among dong")
        XCTAssertEqual(draft("150000", context: context).currencyCode, "VND", "150 000 is not a dollar amount")
        XCTAssertEqual(draft("12", context: context).currencyCode, "USD", "12 was the dollar subscription")
    }

    func testEachAccountHasItsOwnRecentCurrency() {
        let context = QE.context(transactions: [
            dong("v1", nil, 95000, category: "cat-food", raw: "2026-11-26T19:00:00"),
            dong("v2", nil, 95000, category: "cat-food", raw: "2026-11-25T19:00:00"),
        ])
        XCTAssertEqual(draft("95000", context: context).currencyCode, "VND")
        XCTAssertEqual(draft("95000", accountId: "acc-sber", context: context).currencyCode, "RUB")
        XCTAssertEqual(draft("95000", accountId: "acc-usd", context: context).currencyCode, "USD")
    }

    func testPrefilledAmountsStayInTheAccountCurrency() {
        let context = QE.context(transactions: [
            dong("v1", nil, 95000, category: "cat-food", raw: "2026-11-26T19:00:00"),
            dong("v2", nil, 95000, category: "cat-food", raw: "2026-11-25T19:00:00"),
        ])
        // A widget link / Siri hand-over without a currency: the account's.
        let request = QuickEntryRequest(mode: .expense, source: .widget, amount: 95000, accountId: "acc-card")
        XCTAssertEqual(request.overrides.currencyDefault, .account)
        let seeded = QuickEntryEngine.draft(text: "", mode: .expense, overrides: request.overrides, context: context, now: QE.now)
        XCTAssertEqual(seeded.currencyCode, "RUB")
        XCTAssertEqual(QuickEntryRequest(mode: .expense, source: .widget, text: "95000").overrides.currencyDefault, .inferred)

        // Siri saves without showing anything: the amount is in the account currency.
        let input = QuickEntryIntentInput(type: .expense, amount: 95000, categoryId: nil, accountId: nil, note: nil)
        guard case .save(let saved) = QuickEntryIntentSupport.plan(input, context: context, now: QE.now) else {
            return XCTFail("expected a save")
        }
        XCTAssertEqual(saved.currencyCode, "RUB")
    }

    // MARK: «Повторить»

    func testHabitsComeBeforeRecentOneOffs() {
        let context = QE.context(transactions: [
            dong("u1", "Ужин", 540000, category: "cat-food", raw: "2026-11-27T10:00:00"),
            // The partner's morning coffee, four days running.
            dong("c1", nil, 81000, category: "cat-cafe", raw: "2026-11-26T09:00:00", userId: QE.partner),
            dong("c2", nil, 81000, category: "cat-cafe", raw: "2026-11-25T09:00:00", userId: QE.partner),
            dong("c3", nil, 81000, category: "cat-cafe", raw: "2026-11-24T09:00:00", userId: QE.partner),
            dong("c4", nil, 81000, category: "cat-cafe", raw: "2026-11-23T09:00:00", userId: QE.partner),
            // A partner's one-off: never offered.
            dong("q1", "Квиз", 160000, category: "cat-taxi", raw: "2026-11-26T22:00:00", userId: QE.partner),
            // My lunch twice, at about this time of day.
            dong("l1", "Завтрак", 150000, category: "cat-food", raw: "2026-11-20T13:00:00"),
            dong("l2", "Завтрак Вова", 150000, category: "cat-food", raw: "2026-11-18T13:00:00"),
            // A habit from September: stale, it only fills a free slot.
            QE.tx("s1", "Такси", amount: 50000, category: "cat-taxi", raw: "2026-09-01T09:00:00"),
            QE.tx("s2", "Такси", amount: 50000, category: "cat-taxi", raw: "2026-09-02T09:00:00"),
        ])
        let items = QuickEntryPredictor.repeatCandidates(context: context, type: .expense, now: QE.now)
        XCTAssertEqual(items.map(\.sourceTransactionId), ["l1", "c1", "u1", "s2"])
        XCTAssertEqual(items.map(\.useCount), [2, 4, 1, 2])

        let lunch = items[0]
        XCTAssertEqual(lunch.description, "", "the wordings disagree: the category names it")
        XCTAssertEqual(lunch.amount, 150000)
        XCTAssertEqual(lunch.currencyCode, "VND")
        XCTAssertEqual(lunch.categoryId, "cat-food")

        let coffee = items[1]
        XCTAssertEqual(coffee.amount, 81000)
        XCTAssertEqual(coffee.overrides.currencyDefault, .code("VND"))
        let repeated = QuickEntryEngine.draft(repeating: coffee, context: context, now: QE.now)
        XCTAssertEqual(repeated.amount, 81000)
        XCTAssertEqual(repeated.currencyCode, "VND")
        XCTAssertEqual(repeated.categoryId, "cat-cafe")
        XCTAssertEqual(repeated.accountId, "acc-card")
    }

    func testOneHabitWithSeveralWordings() {
        let context = QE.context(transactions: [
            QE.tx("k1", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
            QE.tx("k2", nil, amount: 30000, category: "cat-cafe", raw: "2026-11-25T09:00:00"),
            QE.tx("k3", "кофе!", amount: 30000, category: "cat-cafe", raw: "2026-11-24T09:00:00"),
        ])
        let items = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.description, "Кофе")
        XCTAssertEqual(items.first?.useCount, 3)
        XCTAssertEqual(items.first?.overrides.currencyDefault, .account, "own currency follows the account")
    }

    func testATripsHabitEndsWithTheTrip() {
        let context = QE.context(transactions: [
            dong("u1", "Ужин", 540000, category: "cat-food", raw: "2026-11-27T10:00:00"),
            dong("v1", nil, 81000, category: "cat-cafe", raw: "2026-11-26T09:00:00"),
            dong("v2", nil, 81000, category: "cat-cafe", raw: "2026-11-25T09:00:00"),
            // Sri Lanka in October: rupees, no longer entered on the card.
            QE.tx("l1", "Пиво", amount: 63_000, category: "cat-food", raw: "2026-10-21T17:00:00",
                  foreignAmount: 2600, foreignCurrency: "LKR"),
            QE.tx("l2", "Пиво", amount: 63_000, category: "cat-food", raw: "2026-10-20T17:00:00",
                  foreignAmount: 2600, foreignCurrency: "LKR"),
        ])
        let items = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now)
        XCTAssertEqual(items.map(\.sourceTransactionId), ["v1", "u1", "l1"], "the rupee habit only fills a free slot")
    }

    func testSubscriptionChargesPostedByTheServerAreNotHabits() {
        // `check-subscriptions` posts «Подписка: <service>» every month.
        let context = QE.context(transactions: [
            QE.tx("s1", "Подписка: Railway", amount: 74_683, category: "cat-food", raw: "2026-11-11T00:00:00",
                  foreignAmount: 9, foreignCurrency: "USD"),
            QE.tx("s2", "Подписка: Railway", amount: 74_683, category: "cat-food", raw: "2026-10-11T00:00:00",
                  foreignAmount: 9, foreignCurrency: "USD"),
            QE.tx("k1", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-01T09:00:00"),
        ])
        let items = QuickEntryPredictor.repeatCandidates(context: context, now: QE.now)
        XCTAssertEqual(items.map(\.sourceTransactionId), ["k1"])
        let result = QuickEntryEngine.draft(text: "500", context: context, now: QE.now)
        XCTAssertEqual(result.currencyCode, "RUB", "the charges say nothing about what the user types")
    }

    func testHabitsFollowTheTimeOfDay() {
        let context = QE.context(transactions: [
            QE.tx("m1", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-25T08:00:00"),
            QE.tx("m2", "Кофе", amount: 30000, category: "cat-cafe", raw: "2026-11-24T08:00:00"),
            QE.tx("e1", "Ужин", amount: 200000, category: "cat-food", raw: "2026-11-25T20:00:00"),
            QE.tx("e2", "Ужин", amount: 200000, category: "cat-food", raw: "2026-11-24T20:00:00"),
        ])
        let morning = QuickEntryPredictor.repeatCandidates(context: context, now: QE.date(2026, 11, 27, 9, 0))
        XCTAssertEqual(morning.map(\.description), ["Кофе", "Ужин"])
        let evening = QuickEntryPredictor.repeatCandidates(context: context, now: QE.date(2026, 11, 27, 20, 30))
        XCTAssertEqual(evening.map(\.description), ["Ужин", "Кофе"])
    }
}
