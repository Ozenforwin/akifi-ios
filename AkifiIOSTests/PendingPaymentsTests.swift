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
}

/// The Apple Pay setup steps follow the system: iOS 27 has no
/// «Автоматизация» tab — the trigger lives in the shortcut.
final class ApplePaySetupGuideTests: XCTestCase {
    func testTheStepsFollowTheSystemVersion() {
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 18), .automationTab)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 26), .automationTab)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 27), .triggerInShortcut)
        XCTAssertEqual(ApplePaySetupGuide.forSystem(majorVersion: 28), .triggerInShortcut)
    }

    func testBothGuidesNumberSixStepsInOrder() {
        for guide in [ApplePaySetupGuide.automationTab, .triggerInShortcut] {
            XCTAssertEqual(guide.stepCount, 6, "the status card says «6 шагов»")
            var next = 1
            for group in guide.groups {
                XCTAssertEqual(group.first, next)
                next += group.stepKeys.count
            }
            let keys = guide.groups.flatMap(\.stepKeys) + guide.groups.map(\.titleKey)
            XCTAssertEqual(Set(keys).count, keys.count)
            for key in keys {
                XCTAssertNotEqual(Bundle.main.localizedString(forKey: key, value: "∅", table: nil), "∅", key)
            }
        }
        XCTAssertNotEqual(ApplePaySetupGuide.automationTab.groups.flatMap(\.stepKeys),
                          ApplePaySetupGuide.triggerInShortcut.groups.flatMap(\.stepKeys))
    }

    func testTheReadyShortcutIsOfferedOnlyWhereTheTriggerTravelsWithIt() {
        let link = URL(string: "https://www.icloud.com/shortcuts/0123456789abcdef")
        XCTAssertTrue(ApplePaySetupGuide.triggerInShortcut.offersReadyShortcut(url: link))
        XCTAssertFalse(ApplePaySetupGuide.automationTab.offersReadyShortcut(url: link), "before iOS 27 a shared shortcut has no trigger")
        XCTAssertFalse(ApplePaySetupGuide.triggerInShortcut.offersReadyShortcut(url: nil), "no link yet — no button")
    }
}
