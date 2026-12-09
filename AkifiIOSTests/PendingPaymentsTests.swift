import XCTest
@testable import AkifiIOS

/// «Новые оплаты»: Apple Pay payments from the Shortcuts automation.
final class PendingPaymentsTests: XCTestCase {

    // MARK: Amount text

    private func parse(_ text: String) -> (Decimal, String?)? {
        PaymentAmountParser.parse(text).map { ($0.amount, $0.currency) }
    }

    func testAmountsAsShortcutsFormatsThem() {
        let cases: [(String, Decimal, String?)] = [
            ("$5.00", 5, "USD"),
            ("5,00 €", 5, "EUR"),
            ("€1.234,56", Decimal(string: "1234.56")!, "EUR"),
            ("1 250,00 ₽", 1250, "RUB"),
            ("1\u{00A0}250,50\u{00A0}₽", Decimal(string: "1250.5")!, "RUB"),
            ("₫81,000", 81000, "VND"),
            ("81.000 ₫", 81000, "VND"),
            ("LKR 15,000.00", 15000, "LKR"),
            ("15 000,00 LKR", 15000, "LKR"),
            ("US$12.5", Decimal(string: "12.5")!, "USD"),
            ("£3.20", Decimal(string: "3.2")!, "GBP"),
            ("1,250,000", 1250000, nil),
            ("12.5", Decimal(string: "12.5")!, nil),
            ("2 300 ₸", 2300, "KZT"),
            ("-$4.99", Decimal(string: "4.99")!, "USD"),
        ]
        for (text, amount, currency) in cases {
            let result = parse(text)
            XCTAssertEqual(result?.0, amount, text)
            XCTAssertEqual(result?.1, currency, text)
        }
    }

    func testUnreadableAmountsAreRejected() {
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("Сумма"))
        XCTAssertNil(parse("$0.00"))
        XCTAssertNil(parse("12a34"))
    }

    // MARK: Store

    @MainActor
    func testTheStoreKeepsPaymentsNewestFirstAcrossLaunches() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PendingPayments-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("payments.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = PendingPaymentsStore(fileURL: url)
        XCTAssertEqual(store.count, 0)
        let old = PendingPayment(amount: 5, currencyCode: "USD", merchant: "Starbucks", card: "Freedom", date: Date(timeIntervalSince1970: 1_000), rawAmount: "$5.00")
        let new = PendingPayment(amount: 7, currencyCode: "USD", merchant: "Uber", card: "Freedom", date: Date(timeIntervalSince1970: 2_000), rawAmount: "$7.00")
        store.add(old)
        store.add(new)
        XCTAssertEqual(store.items.map(\.merchant), ["Uber", "Starbucks"])

        let relaunched = PendingPaymentsStore(fileURL: url)
        XCTAssertEqual(relaunched.items, store.items)
        relaunched.remove(new.id)
        XCTAssertEqual(PendingPaymentsStore(fileURL: url).items.map(\.merchant), ["Starbucks"])
        relaunched.removeAll()
        XCTAssertEqual(PendingPaymentsStore(fileURL: url).count, 0)
    }

    // MARK: Intent

    func testTheIntentQueuesWhatTheAutomationPassed() {
        let now = Date(timeIntervalSince1970: 5_000)
        let payment = PaymentIntentSupport.payment(amount: " $5.00 ", merchant: "  Starbucks ", card: "", now: now)
        XCTAssertEqual(payment?.amount, 5)
        XCTAssertEqual(payment?.currencyCode, "USD")
        XCTAssertEqual(payment?.merchant, "Starbucks")
        XCTAssertNil(payment?.card)
        XCTAssertEqual(payment?.date, now)
        XCTAssertNil(PaymentIntentSupport.payment(amount: "—", merchant: nil, card: nil, now: now))
    }

    // MARK: Filing

    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "PendingPaymentsTests")
        defaults.removePersistentDomain(forName: "PendingPaymentsTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "PendingPaymentsTests")
        super.tearDown()
    }

    private var context: QuickEntryContext {
        QE.context(transactions: [
            QE.tx("s1", "Starbucks", amount: 30000, category: "cat-cafe", raw: "2026-11-20T09:00:00"),
            QE.tx("s2", "Starbucks", amount: 30000, category: "cat-cafe", raw: "2026-11-21T09:00:00"),
        ])
    }

    func testAPaymentBecomesAnExpenseWhereItsMerchantGoes() {
        let paid = QE.date(2026, 11, 26, 18, 40)
        let payment = PendingPayment(amount: 5, currencyCode: "USD", merchant: "Starbucks", card: nil, date: paid, rawAmount: "$5.00")
        let draft = PendingPaymentPlanner.draft(for: payment, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(draft.type, .expense)
        XCTAssertEqual(draft.amount, 5)
        XCTAssertEqual(draft.currencyCode, "USD", "the card's currency, converted on save")
        XCTAssertEqual(draft.categoryId, "cat-cafe", "Starbucks went to Кафе before")
        XCTAssertEqual(draft.description, "Starbucks")
        XCTAssertEqual(draft.date, paid, "booked when it was paid, not when filed")
        XCTAssertTrue(draft.isReadyToSave)

        let unknown = PendingPayment(amount: 1250, currencyCode: nil, merchant: nil, card: nil, date: paid, rawAmount: "1250")
        let plain = PendingPaymentPlanner.draft(for: unknown, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(plain.currencyCode, "RUB", "no currency in the text: the account's own")
        XCTAssertEqual(plain.description, "")
    }

    func testTheCardBooksToTheAccountChosenForItLastTime() {
        let payment = PendingPayment(amount: 5, currencyCode: "USD", merchant: "Uber", card: "Visa Freedom", date: QE.now, rawAmount: "$5")
        XCTAssertNotEqual(PendingPaymentPlanner.draft(for: payment, context: context, defaults: defaults, now: QE.now).accountId, "acc-sber")

        CardAccountMemory.remember(card: " VISA Freedom ", accountId: "acc-sber", defaults: defaults)
        XCTAssertEqual(PendingPaymentPlanner.draft(for: payment, context: context, defaults: defaults, now: QE.now).accountId, "acc-sber")

        // A remembered account that is gone is forgotten.
        CardAccountMemory.remember(card: "Visa Freedom", accountId: "acc-gone", defaults: defaults)
        XCTAssertNotEqual(CardAccountMemory.accountId(for: "Visa Freedom", context: context, defaults: defaults), "acc-gone")
    }

    func testACardNamedLikeAnAccountBooksToIt() {
        XCTAssertEqual(CardAccountMemory.accountId(for: "Тинькофф Black", context: context, defaults: defaults), "acc-card")
        XCTAssertNil(CardAccountMemory.accountId(for: "Amex Gold", context: context, defaults: defaults))
        XCTAssertNil(CardAccountMemory.accountId(for: nil, context: context, defaults: defaults))
    }

    func testTheFormGetsTheSamePrefill() {
        let paid = QE.date(2026, 11, 26, 18, 40)
        let payment = PendingPayment(amount: 5, currencyCode: "USD", merchant: "Starbucks", card: nil, date: paid, rawAmount: "$5.00")
        let prefill = PendingPaymentPlanner.formPrefill(for: payment, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(prefill.amount, 5)
        XCTAssertEqual(prefill.currencyCode, "USD")
        XCTAssertEqual(prefill.categoryId, "cat-cafe")
        XCTAssertEqual(prefill.date, paid)
        XCTAssertEqual(prefill.description, "Starbucks")
    }

    // MARK: Category origin (device feedback 2026-11-29)

    func testTheInboxKnowsWhereEachCategoryCameFrom() {
        // Filed before: the user's own entries.
        let starbucks = PendingPayment(amount: 5, currencyCode: "USD", merchant: "Starbucks", card: nil, date: QE.now, rawAmount: "$5.00")
        let known = PendingPaymentPlanner.plan(for: starbucks, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(known.categoryOrigin, .records)
        XCTAssertEqual(known.draft.categoryId, "cat-cafe")

        // Never filed, but a supermarket: «Продукты».
        let lotte = PendingPayment(amount: 3_697_432, currencyCode: "VND", merchant: "Lotte Mart Da Nang", card: "Visa Platinum",
                                   date: QE.now, rawAmount: "3 697 432 ₫")
        let guessed = PendingPaymentPlanner.plan(for: lotte, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(guessed.categoryOrigin, .merchantKind)
        XCTAssertEqual(guessed.draft.categoryId, "cat-food")
        XCTAssertTrue(guessed.draft.isReadyToSave)
        XCTAssertEqual(PendingPaymentPlanner.formPrefill(for: lotte, context: context, defaults: defaults, now: QE.now).categoryId, "cat-food",
                       "«Изменить» opens with the same guess")

        // Nothing says what it is: no category, the user picks one.
        let stranger = PendingPayment(amount: 120_000, currencyCode: "VND", merchant: "Nguyen Van A", card: nil, date: QE.now, rawAmount: "120 000 ₫")
        let open = PendingPaymentPlanner.plan(for: stranger, context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(open.categoryOrigin, .none)
        XCTAssertNil(open.draft.categoryId)
    }

    func testTheUsersOwnFilingBeatsTheMerchantsKind() {
        // «Lotte Mart» once went to «Кафе» (its food court): that sticks.
        let ctx = QE.context(transactions: [
            QE.tx("l1", "Lotte Mart Da Nang", amount: 300000, category: "cat-cafe", raw: "2026-11-25T12:00:00"),
        ])
        let lotte = PendingPayment(amount: 150_000, currencyCode: "VND", merchant: "Lotte Mart Da Nang", card: nil, date: QE.now, rawAmount: "150 000 ₫")
        let plan = PendingPaymentPlanner.plan(for: lotte, context: ctx, defaults: defaults, now: QE.now)
        XCTAssertEqual(plan.categoryOrigin, .records)
        XCTAssertEqual(plan.draft.categoryId, "cat-cafe")
    }

    // MARK: «Оплачено с» per card (device feedback 2026-11-29)

    func testTheCardRepeatsThePaymentSourceItWasFiledWith() {
        let shared: Set<String> = ["acc-card"]
        let payment = PendingPayment(amount: 3_697_432, currencyCode: "VND", merchant: "Lotte Mart Da Nang", card: "Visa Platinum",
                                     date: QE.now, rawAmount: "3 697 432 ₫")
        XCTAssertNil(PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: shared, defaults: defaults, now: QE.now).paymentSourceId,
                     "nothing remembered yet: a plain expense")

        // Filed once on the shared card account, paid from the own «Сбер».
        CardAccountMemory.remember(card: "Visa Platinum", accountId: "acc-card", paymentSourceId: "acc-sber", defaults: defaults)
        let plan = PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: shared, defaults: defaults, now: QE.now)
        XCTAssertEqual(plan.draft.accountId, "acc-card")
        XCTAssertEqual(plan.paymentSourceId, "acc-sber")
        XCTAssertEqual(PendingPaymentPlanner.formPrefill(for: payment, context: context, sharedAccountIds: shared, defaults: defaults, now: QE.now).paymentSourceId,
                       "acc-sber", "«Изменить» opens with it too")

        // Not shared (any more): no «Оплачено с», as in the form.
        XCTAssertNil(PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: [], defaults: defaults, now: QE.now).paymentSourceId)

        // The last filing wins: a plain expense forgets the source.
        CardAccountMemory.remember(card: "Visa Platinum", accountId: "acc-card", paymentSourceId: nil, defaults: defaults)
        XCTAssertNil(PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: shared, defaults: defaults, now: QE.now).paymentSourceId)
    }

    func testARememberedSourceOnlyGoesWithItsOwnTargetAndOwner() {
        let shared: Set<String> = ["acc-card", "acc-cash"]
        let ctx = QE.context(accounts: [QE.card, QE.cash, QE.sber, QE.account("acc-partner", "Партнёр", userId: QE.partner)])
        CardAccountMemory.remember(card: "Visa", accountId: "acc-card", paymentSourceId: "acc-sber", defaults: defaults)
        // Another target than the one it was remembered for.
        XCTAssertNil(CardAccountMemory.paymentSourceId(for: "Visa", accountId: "acc-cash", context: ctx, sharedAccountIds: shared, defaults: defaults))
        XCTAssertEqual(CardAccountMemory.paymentSourceId(for: " visa ", accountId: "acc-card", context: ctx, sharedAccountIds: shared, defaults: defaults), "acc-sber")
        // A partner's account is never «my» source; a gone one is dropped.
        CardAccountMemory.remember(card: "Visa", accountId: "acc-card", paymentSourceId: "acc-partner", defaults: defaults)
        XCTAssertNil(CardAccountMemory.paymentSourceId(for: "Visa", accountId: "acc-card", context: ctx, sharedAccountIds: shared, defaults: defaults))
        CardAccountMemory.remember(card: "Visa", accountId: "acc-card", paymentSourceId: "acc-gone", defaults: defaults)
        XCTAssertNil(CardAccountMemory.paymentSourceId(for: "Visa", accountId: "acc-card", context: ctx, sharedAccountIds: shared, defaults: defaults))
        // The account itself is not a source.
        CardAccountMemory.remember(card: "Visa", accountId: "acc-card", paymentSourceId: "acc-card", defaults: defaults)
        XCTAssertNil(CardAccountMemory.paymentSourceId(for: "Visa", accountId: "acc-card", context: ctx, sharedAccountIds: shared, defaults: defaults))
    }

    func testAPickedCategoryFilesThePaymentThere() {
        let stranger = PendingPayment(amount: 120_000, currencyCode: "VND", merchant: "Nguyen Van A", card: nil, date: QE.now, rawAmount: "120 000 ₫")
        let draft = PendingPaymentPlanner.draft(for: stranger, categoryId: "cat-taxi", context: context, defaults: defaults, now: QE.now)
        XCTAssertEqual(draft.categoryId, "cat-taxi")
        XCTAssertEqual(draft.amount, 120_000)
        XCTAssertEqual(draft.currencyCode, "VND")
        XCTAssertEqual(draft.description, "Nguyen Van A")
        XCTAssertTrue(draft.isReadyToSave)
    }

    // MARK: Picked in the row (device feedback 2026-12-08)

    /// «Lighthouse», a new merchant: the category picked in the row fills
    /// it — nothing is filed until «Записать» — and the account picked
    /// there wins over the card's guess, «Оплачено с» following it.
    func testWhatTheRowPicksIsWhatGetsFiled() {
        let shared: Set<String> = ["acc-card"]
        let payment = PendingPayment(amount: 220_000, currencyCode: "VND", merchant: "Lighthouse", card: "Visa Platinum",
                                     date: QE.now, rawAmount: "220 000 ₫")
        CardAccountMemory.remember(card: "Visa Platinum", accountId: "acc-card", paymentSourceId: "acc-sber", defaults: defaults)
        let guessed = PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: shared, defaults: defaults, now: QE.now)
        XCTAssertEqual(guessed.categoryOrigin, .none)
        XCTAssertEqual(guessed.draft.accountId, "acc-card")
        XCTAssertEqual(guessed.paymentSourceId, "acc-sber")

        let picked = PendingPaymentPlanner.plan(
            for: payment, context: context, sharedAccountIds: shared,
            choice: .init(categoryId: "cat-cafe", accountId: "acc-cash"), defaults: defaults, now: QE.now
        )
        XCTAssertEqual(picked.categoryOrigin, .chosen)
        XCTAssertEqual(picked.draft.categoryId, "cat-cafe")
        XCTAssertEqual(picked.draft.accountId, "acc-cash")
        XCTAssertNil(picked.paymentSourceId, "the source was remembered for the card's other account")
        XCTAssertEqual(picked.draft.amount, 220_000)
        XCTAssertEqual(picked.draft.currencyCode, "VND")
        XCTAssertTrue(picked.draft.isReadyToSave)

        // Only the account picked: the category is still guessed.
        let accountOnly = PendingPaymentPlanner.plan(for: payment, context: context, choice: .init(accountId: "acc-cash"), defaults: defaults, now: QE.now)
        XCTAssertEqual(accountOnly.draft.accountId, "acc-cash")
        XCTAssertNil(accountOnly.draft.categoryId)

        // «Изменить» opens with the picks.
        let prefill = PendingPaymentPlanner.formPrefill(for: payment, context: context, choice: .init(categoryId: "cat-cafe", accountId: "acc-cash"), defaults: defaults, now: QE.now)
        XCTAssertEqual(prefill.categoryId, "cat-cafe")
        XCTAssertEqual(prefill.accountId, "acc-cash")

        // A picked account or category that is gone falls back to the guess.
        let gone = PendingPaymentPlanner.plan(for: payment, context: context, choice: .init(categoryId: "cat-gone", accountId: "acc-gone"), defaults: defaults, now: QE.now)
        XCTAssertEqual(gone.draft.accountId, "acc-card")
        XCTAssertEqual(gone.categoryOrigin, .none)
    }

    /// The account was wrong and was fixed in the operation afterwards:
    /// the card books to the fixed one from then on (it kept the wrong one).
    func testMovingAFiledPaymentTeachesItsCard() {
        let payment = PendingPayment(amount: 220_000, currencyCode: "VND", merchant: "Lighthouse", card: "Visa Platinum",
                                     date: QE.now, rawAmount: "220 000 ₫")
        CardAccountMemory.remember(card: "Visa Platinum", accountId: "acc-card", defaults: defaults)
        CardAccountMemory.noteFiled(transactionId: "TX-1", card: "Visa Platinum", defaults: defaults)
        XCTAssertEqual(CardAccountMemory.filedCard(transactionId: "tx-1", defaults: defaults), "visa platinum")

        CardAccountMemory.corrected(transactionId: "tx-1", accountId: "acc-cash", paymentSourceId: nil, defaults: defaults)
        XCTAssertEqual(PendingPaymentPlanner.plan(for: payment, context: context, defaults: defaults, now: QE.now).draft.accountId, "acc-cash")

        // An operation that never came from the inbox teaches nothing.
        CardAccountMemory.corrected(transactionId: "tx-other", accountId: "acc-sber", paymentSourceId: nil, defaults: defaults)
        XCTAssertEqual(CardAccountMemory.accountId(for: "Visa Platinum", context: context, defaults: defaults), "acc-cash")

        // The list stays small.
        for index in 0..<(CardAccountMemory.filedLimit + 5) {
            CardAccountMemory.noteFiled(transactionId: "t\(index)", card: "Visa", defaults: defaults)
        }
        XCTAssertEqual((defaults.array(forKey: CardAccountMemory.filedKey) as? [[String]])?.count, CardAccountMemory.filedLimit)
        XCTAssertNil(CardAccountMemory.filedCard(transactionId: "tx-1", defaults: defaults), "the oldest went first")
    }
}

/// The Apple Pay setup steps follow the system: iOS 27 has no
/// «Автоматизация» tab — the trigger lives in the shortcut, and a shared
/// shortcut carries it, so the ready one is three taps.
final class ApplePaySetupGuideTests: XCTestCase {
    private let link = URL(string: "https://www.icloud.com/shortcuts/0123456789abcdef")!
    private let guides: [ApplePaySetupGuide] = [.automationTab, .triggerInShortcut]

    func testTheStepsFollowTheSystemVersion() {
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 18), .automationTab)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 26), .automationTab)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 27), .triggerInShortcut)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 28), .triggerInShortcut)
    }

    func testEveryWayNumbersItsStepsInOrderAndSaysThemInEveryLanguage() throws {
        var tables: [String: [String: String]] = [:]
        for language in ["ru", "en", "es"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
            tables[language] = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        }
        for guide in guides {
            for ready in [link, nil] as [URL?] {
                let groups = guide.groups(ready: ready)
                var next = 1
                for group in groups {
                    XCTAssertEqual(group.first, next)
                    XCTAssertFalse(group.steps.isEmpty)
                    next += group.steps.count
                }
                let keys = groups.flatMap { $0.steps.map(\.key) } + groups.map(\.titleKey)
                XCTAssertEqual(Set(keys).count, keys.count, "\(guide)")
                for (language, table) in tables {
                    for key in keys {
                        XCTAssertFalse((table[key] ?? "").isEmpty, "\(key) in \(language)")
                    }
                }
            }
        }
    }

    /// The ready shortcut's link is the first step's button and nowhere else;
    /// by hand, the first step opens «Команды».
    func testTheReadyShortcutIsTheFirstStep() {
        func adds(_ step: ApplePaySetupGuide.Step) -> Bool {
            if case .addReadyShortcut = step.action { return true }
            return false
        }
        for guide in guides {
            let ready = guide.groups(ready: link).flatMap(\.steps)
            XCTAssertEqual(ready.first?.action, .addReadyShortcut(link))
            XCTAssertEqual(ready.filter(adds).count, 1)
            let manual = guide.groups(ready: nil).flatMap(\.steps)
            XCTAssertEqual(manual.first?.action, .openShortcuts)
            XCTAssertFalse(manual.contains(where: adds))
        }
        // The automation that runs the shortcut is the same either way.
        let withLink = ApplePaySetupGuide.automationTab.groups(ready: link).last
        let byHand = ApplePaySetupGuide.automationTab.groups(ready: nil).last
        XCTAssertEqual(withLink?.titleKey, byHand?.titleKey)
        XCTAssertEqual(withLink?.steps, byHand?.steps)
    }

    func testIOS27HasItsReadyShortcutAndTheHandBuiltWayBehindIt() throws {
        let guide = ApplePaySetupGuide.triggerInShortcut
        let url = try XCTUnwrap(guide.readyShortcutURL)
        XCTAssertEqual(url.host, "www.icloud.com")
        XCTAssertEqual(guide.stepCount, 4, "add, allow, open, turn «Автоматизация» on")
        XCTAssertEqual(guide.groups, guide.groups(ready: url))
        XCTAssertEqual(guide.manualGroups, guide.groups(ready: nil))
    }

    /// A shortcut shared from iOS 27 reads «Unknown Variable» on iOS 26: that
    /// system has its own link, then the automation that runs it.
    func testIOS26HasItsOwnReadyShortcut() throws {
        let guide = ApplePaySetupGuide.automationTab
        let url = try XCTUnwrap(guide.readyShortcutURL)
        XCTAssertNotEqual(url, ApplePaySetupGuide.readyShortcut27)
        XCTAssertEqual(url.host, "www.icloud.com")
        XCTAssertEqual(guide.stepCount, 7, "add, allow, then five for the automation")
        XCTAssertEqual(guide.manualGroups, guide.groups(ready: nil))
    }

    /// The first run asks to allow Akifi's actions; the steps do it by hand,
    /// right after adding, so the first payment doesn't wait on it.
    func testTheReadyShortcutIsAllowedRightAfterItIsAdded() {
        for guide in guides {
            let steps = guide.groups(ready: link).flatMap(\.steps)
            XCTAssertEqual(steps.dropFirst().first?.key.hasSuffix(".allow"), true, "\(guide)")
            XCTAssertFalse(guide.groups(ready: nil).flatMap(\.steps).contains { $0.key.hasSuffix(".allow") })
        }
    }

    func testEveryPictureShipsInEveryLanguage() {
        var names: Set<String> = []
        for guide in guides {
            for ready in [link, nil] as [URL?] {
                names.formUnion(guide.groups(ready: ready).flatMap(\.steps).compactMap(\.image))
            }
        }
        XCTAssertFalse(names.isEmpty)
        for name in names {
            for language in ApplePaySetupGuide.imageLanguages {
                let asset = ApplePaySetupGuide.imageName(name, language: language)
                XCTAssertNotNil(UIImage(named: asset), asset)
            }
        }
        XCTAssertEqual(ApplePaySetupGuide.imageName("applepay-26-tab", language: "de"), "applepay-26-tab-en")
    }
}
