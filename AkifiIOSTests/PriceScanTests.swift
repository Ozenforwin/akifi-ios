import CoreGraphics
import XCTest
@testable import AkifiIOS

/// «Пересчёт цен»: reading price tags, converting, laying out the plates,
/// choosing the currencies and the expense handed to the form.
final class PriceTagReaderTests: XCTestCase {
    private let rates: [String: Double] = ["USD": 1, "RUB": 81.6, "VND": 26_350, "EUR": 0.86, "THB": 32.4, "IDR": 16_600, "SGD": 1.3]

    private func read(_ text: String, _ assumed: String = "VND") -> PriceTagReading? {
        PriceTagReader.read(text, assumed: assumed, rates: rates)
    }

    private func assertPrice(_ text: String, assumed: String = "VND", _ amount: String, _ currency: String, explicit: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let reading = read(text, assumed)
        XCTAssertEqual(reading?.amount, Decimal(string: amount), text, file: file, line: line)
        XCTAssertEqual(reading?.currency, currency, text, file: file, line: line)
        XCTAssertEqual(reading?.isExplicit, explicit, text, file: file, line: line)
    }

    // MARK: Vietnamese tags

    func testDongTagsInEveryCommonForm() {
        assertPrice("29.000đ", assumed: "RUB", "29000", "VND", explicit: true)
        assertPrice("15.000 ₫", assumed: "RUB", "15000", "VND", explicit: true)
        assertPrice("45.000d", assumed: "RUB", "45000", "VND", explicit: true)
        assertPrice("VND 45,000", assumed: "RUB", "45000", "VND", explicit: true)
        assertPrice("45.000 VNĐ", assumed: "RUB", "45000", "VND", explicit: true)
        // No sign: the user's «Цены в».
        assertPrice("45.000", "45000", "VND", explicit: false)
        assertPrice("1.250.000", "1250000", "VND", explicit: false)
    }

    func testThousandsShorthand() {
        assertPrice("25K", "25000", "VND", explicit: false)
        assertPrice("25k", "25000", "VND", explicit: false)
        assertPrice("1,5tr", "1500000", "VND", explicit: false)
        assertPrice("2 triệu", "2000000", "VND", explicit: false)
        assertPrice("25 nghìn", "25000", "VND", explicit: false)
        assertPrice("25kđ", assumed: "RUB", "25000", "VND", explicit: true)
    }

    func testTheTagLineWithNoiseGivesThePrice() {
        assertPrice("Phở bò 45.000 500ml", "45000", "VND", explicit: false)
        assertPrice("Giá: 45.000đ /kg", "45000", "VND", explicit: true)
        // A printed currency beats a bare grouped number.
        assertPrice("45.000đ 50.000", "45000", "VND", explicit: true)
        // Old and new price of equal weight: the later one.
        assertPrice("50.000 45.000", "45000", "VND", explicit: false)
        // A barcode next to the price.
        assertPrice("45.000 8934563138165", "45000", "VND", explicit: false)
    }

    // MARK: Other countries

    func testDollarsFollowTheAssumedDollar() {
        assertPrice("$4.99", "4.99", "USD", explicit: true)
        assertPrice("$12", assumed: "SGD", "12", "SGD", explicit: true)
        assertPrice("S$ 12.50", "12.5", "SGD", explicit: true)
        assertPrice("US$3", assumed: "SGD", "3", "USD", explicit: true)
    }

    func testEuropeanAndRussianSeparators() {
        assertPrice("1.234,50 €", "1234.5", "EUR", explicit: true)
        assertPrice("1,234.50", assumed: "USD", "1234.5", "USD", explicit: false)
        assertPrice("199,99 руб.", "199.99", "RUB", explicit: true)
        assertPrice("45 000 ₽", "45000", "RUB", explicit: true)
        assertPrice("1'250.00 CHF", assumed: "EUR", "1250", "CHF", explicit: true)
    }

    func testAsianMarks() {
        assertPrice("฿120", "120", "THB", explicit: true)
        assertPrice("120.-", assumed: "THB", "120", "THB", explicit: false)
        assertPrice("Rp 15.000", "15000", "IDR", explicit: true)
        assertPrice("Rp15.000", "15000", "IDR", explicit: true)
        assertPrice("49 kr", assumed: "SEK", "49", "SEK", explicit: true)
    }

    // MARK: Not prices

    func testNumbersThatAreNotPrices() {
        for text in [
            "500g", "Tô lớn 500ml", "330ml", "2 kg", "1,5L", "30%", "x2",
            "HSD 12/2026", "29/11/2026", "14:30", "2026", "A4", "#12",
            "8934563138165", "0903", "Cà phê sữa đá", "7",
        ] {
            XCTAssertNil(read(text), text)
        }
    }

    func testAmountsOutsideASaneRangeAreDropped() {
        // «12.50» in dong is half a cent.
        XCTAssertNil(read("12.50"))
        XCTAssertNil(read("30d", "RUB"))
        // Without a rate for the currency the range is not checked.
        XCTAssertEqual(PriceTagReader.read("12.50", assumed: "XAF", rates: rates)?.amount, Decimal(string: "12.5"))
    }

    func testNumberParsing() {
        XCTAssertEqual(PriceTagReader.number("45.000"), 45000)
        XCTAssertEqual(PriceTagReader.number("4,99"), Decimal(string: "4.99"))
        XCTAssertEqual(PriceTagReader.number("1 234,5"), Decimal(string: "1234.5"))
        XCTAssertEqual(PriceTagReader.number("1'000"), 1000)
    }
}

final class PriceScanMathTests: XCTestCase {
    private let rates: [String: Double] = ["USD": 1, "RUB": 81.6, "VND": 26_350]
    private let en = Locale(identifier: "en_US")

    func testConvertGoesThroughTheDollar() throws {
        let rub = try XCTUnwrap(PriceScanMath.convert(45_000, from: "VND", to: "RUB", rates: rates))
        XCTAssertEqual(NSDecimalNumber(decimal: rub).doubleValue, 45_000 / 26_350 * 81.6, accuracy: 0.001)
        let usd = try XCTUnwrap(PriceScanMath.convert(100_000, from: "VND", to: "USD", rates: ["VND": 26_350]))
        XCTAssertEqual(NSDecimalNumber(decimal: usd).doubleValue, 100_000 / 26_350, accuracy: 0.0001)
    }

    func testNoConversionWithoutARateOrForTheSameCurrency() {
        XCTAssertNil(PriceScanMath.convert(100, from: "RUB", to: "RUB", rates: rates))
        XCTAssertNil(PriceScanMath.convert(100, from: "THB", to: "RUB", rates: rates))
        XCTAssertNil(PriceScanMath.rate(from: "VND", to: "THB", rates: rates))
    }

    func testApproxDigits() {
        XCTAssertEqual(PriceScanMath.approx(Decimal(string: "139.35")!, currency: .rub, locale: en), "≈ 139\u{00A0}₽")
        XCTAssertEqual(PriceScanMath.approx(Decimal(string: "3.931")!, currency: .usd, locale: en), "≈ 3.93\u{00A0}$")
        // Roubles show no kopecks…
        XCTAssertEqual(PriceScanMath.approx(Decimal(string: "3.4")!, currency: .rub, locale: en), "≈ 3\u{00A0}₽")
        // …but below one unit the cents are the price.
        XCTAssertEqual(PriceScanMath.approx(Decimal(string: "0.384")!, currency: .rub, locale: en), "≈ 0.38\u{00A0}₽")
    }

    func testRateLineReadsWithTheBiggerNumber() {
        let vnd = Currency(code: "VND")!
        XCTAssertEqual(PriceScanMath.rateLine(from: vnd, to: .rub, rates: rates, locale: en), "1\u{00A0}₽ ≈ 323\u{00A0}₫")
        XCTAssertEqual(PriceScanMath.rateLine(from: .usd, to: .rub, rates: rates, locale: en), "1\u{00A0}$ ≈ 81.6\u{00A0}₽")
        XCTAssertNil(PriceScanMath.rateLine(from: .rub, to: .rub, rates: rates, locale: en))
    }

    func testRateAge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hourAgo = now.addingTimeInterval(-3600)
        let threeDaysAgo = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(PriceScanMath.rateAge(from: "VND", to: "RUB", quotedAt: ["VND": hourAgo, "RUB": hourAgo], now: now), .fresh)
        XCTAssertEqual(PriceScanMath.rateAge(from: "VND", to: "RUB", quotedAt: ["VND": threeDaysAgo, "RUB": hourAgo], now: now), .stale(threeDaysAgo))
        XCTAssertEqual(PriceScanMath.rateAge(from: "VND", to: "RUB", quotedAt: ["RUB": hourAgo], now: now), .approximate)
        // The dollar is the table's base: no quote of its own needed.
        XCTAssertEqual(PriceScanMath.rateAge(from: "VND", to: "USD", quotedAt: ["VND": hourAgo], now: now), .fresh)
    }

    // MARK: Plates

    private func item(_ id: String, _ amount: Decimal, _ rect: CGRect, currency: String = "VND") -> PriceScanItem {
        PriceScanItem(id: id, reading: PriceTagReading(amount: amount, currency: currency, isExplicit: false), rect: rect)
    }

    private let canvas = CGSize(width: 400, height: 800)

    func testPlateGoesUnderItsPriceAndSkipsTheTargetCurrency() throws {
        let plates = PriceScanMath.plates(
            for: [item("a", 45_000, CGRect(x: 100, y: 100, width: 120, height: 40)),
                  item("b", 300, CGRect(x: 100, y: 400, width: 120, height: 40), currency: "RUB")],
            to: "RUB", rates: rates, canvas: canvas, top: 60, bottom: 200
        )
        XCTAssertEqual(plates.map(\.id), ["a"])
        let plate = try XCTUnwrap(plates.first)
        XCTAssertEqual(plate.center.x, 160)
        XCTAssertEqual(plate.center.y, 140 + PriceScanMath.plateGap + PriceScanMath.plateSize.height / 2)
    }

    func testPlateGoesAboveWhenThePanelIsBelow() throws {
        let plates = PriceScanMath.plates(
            for: [item("a", 45_000, CGRect(x: 100, y: 560, width: 120, height: 30))],
            to: "RUB", rates: rates, canvas: canvas, top: 60, bottom: 220
        )
        let plate = try XCTUnwrap(plates.first)
        XCTAssertLessThan(plate.center.y, 560)
    }

    func testPlatesNeverOverlapAndTheBiggestTextWins() {
        let plates = PriceScanMath.plates(
            for: [item("small", 1_000, CGRect(x: 100, y: 100, width: 120, height: 14)),
                  item("big", 45_000, CGRect(x: 100, y: 104, width: 120, height: 40)),
                  item("hidden", 9_000, CGRect(x: 100, y: 700, width: 120, height: 40))],
            to: "RUB", rates: rates, canvas: canvas, top: 60, bottom: 200
        )
        XCTAssertEqual(plates.map(\.id), ["big"])
    }

    func testPlatesStayInsideTheScreenAndRespectTheLimit() {
        let items = (0..<10).map { i in item("p\(i)", 10_000, CGRect(x: -20, y: 80 + CGFloat(i) * 50, width: 60, height: 20)) }
        let plates = PriceScanMath.plates(for: items, to: "RUB", rates: rates, canvas: canvas, top: 60, bottom: 100, limit: 4)
        XCTAssertEqual(plates.count, 4)
        for plate in plates {
            XCTAssertGreaterThanOrEqual(plate.center.x - PriceScanMath.plateSize.width / 2, 0)
        }
    }

    // MARK: Recording

    private func account(_ id: String, _ currency: String, primary: Bool = false, type: AccountType = .checking) -> Account {
        Account(id: id, userId: "u", name: id, icon: "💳", color: "#000000", initialBalance: 0, isPrimary: primary, currency: currency, accountType: type)
    }

    func testRecordGoesToAnAccountInThePriceCurrency() {
        let reading = PriceTagReading(amount: 45_000, currency: "VND", isExplicit: true)
        let prefill = PriceScanMath.recordPrefill(reading, accounts: [
            account("rub", "rub", primary: true), account("cash", "vnd"), account("card", "VND", primary: true),
        ])
        XCTAssertEqual(prefill.type, .expense)
        XCTAssertEqual(prefill.amount, 45_000)
        XCTAssertEqual(prefill.accountId, "card")
        XCTAssertNil(prefill.currencyCode)
    }

    func testRecordWithoutSuchAnAccountKeepsThePriceCurrency() {
        let reading = PriceTagReading(amount: 45_000, currency: "VND", isExplicit: false)
        let prefill = PriceScanMath.recordPrefill(reading, accounts: [
            account("rub", "rub", primary: true), account("debt", "vnd", type: .debt),
        ])
        XCTAssertNil(prefill.accountId)
        XCTAssertEqual(prefill.currencyCode, "VND")
        XCTAssertEqual(prefill.amount, 45_000)
    }
}

final class PriceScanDefaultsTests: XCTestCase {
    func testTimeZones() {
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Asia/Ho_Chi_Minh"), "VND")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Asia/Saigon"), "VND")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Asia/Makassar"), "IDR")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Europe/Moscow"), "RUB")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Europe/Lisbon"), "EUR")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "Australia/Sydney"), "AUD")
        XCTAssertEqual(PriceScanDefaults.currency(forTimeZone: "America/Indiana/Knox"), "USD")
        XCTAssertNil(PriceScanDefaults.currency(forTimeZone: "Asia/Phnom_Penh"))
        XCTAssertNil(PriceScanDefaults.currency(forTimeZone: "Nowhere/Land"))
    }

    func testEveryZoneCurrencyIsInTheCatalog() {
        let zones = ["Asia/Ho_Chi_Minh", "Asia/Bangkok", "Asia/Tbilisi", "Europe/Istanbul", "Asia/Dubai", "Asia/Almaty", "Asia/Tashkent", "Asia/Yerevan"]
        for zone in zones {
            let code = PriceScanDefaults.currency(forTimeZone: zone)
            XCTAssertNotNil(code.flatMap(Currency.init(code:)), zone)
        }
    }

    func testTheUsersPickWinsInTheZoneItWasMadeIn() {
        let code = PriceScanDefaults.fromCurrency(saved: "USD", savedZone: "Asia/Ho_Chi_Minh", zone: "Asia/Ho_Chi_Minh", accountCurrencies: ["RUB"], to: "RUB")
        XCTAssertEqual(code, "USD")
    }

    func testTravellingOnUsesTheNewPlace() {
        let code = PriceScanDefaults.fromCurrency(saved: "VND", savedZone: "Asia/Ho_Chi_Minh", zone: "Asia/Bangkok", accountCurrencies: ["RUB"], to: "RUB")
        XCTAssertEqual(code, "THB")
    }

    func testAtHomeTheLastPickThenAnAccountThenTheDollar() {
        XCTAssertEqual(PriceScanDefaults.fromCurrency(saved: "VND", savedZone: "Asia/Ho_Chi_Minh", zone: "Europe/Moscow", accountCurrencies: ["RUB"], to: "RUB"), "VND")
        XCTAssertEqual(PriceScanDefaults.fromCurrency(saved: nil, savedZone: nil, zone: "Europe/Moscow", accountCurrencies: ["rub", "vnd"], to: "RUB"), "VND")
        XCTAssertEqual(PriceScanDefaults.fromCurrency(saved: nil, savedZone: nil, zone: "Europe/Moscow", accountCurrencies: ["RUB"], to: "RUB"), "USD")
        XCTAssertEqual(PriceScanDefaults.fromCurrency(saved: "USD", savedZone: nil, zone: "America/New_York", accountCurrencies: [], to: "USD"), "EUR")
    }
}

@MainActor
final class PriceScanModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "PriceScanModelTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let rates: [String: Double] = ["USD": 1, "RUB": 81.6, "VND": 26_350, "THB": 32.4]

    private func model(zone: String = "Asia/Ho_Chi_Minh") -> PriceScanModel {
        let model = PriceScanModel()
        model.configure(display: .rub, accounts: [], rates: rates, zone: zone, defaults: defaults)
        return model
    }

    func testOpensWithTheLocalCurrencyAndTheDisplayOne() {
        let model = model()
        XCTAssertEqual(model.from.code, "VND")
        XCTAssertEqual(model.to.code, "RUB")
    }

    func testReadsWhatTheCameraSeesWithTheTagsCurrency() {
        let model = model()
        model.ingest([
            PriceScanRawItem(id: "1", text: "Phở bò", rect: .zero),
            PriceScanRawItem(id: "2", text: "45.000", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
        ])
        XCTAssertEqual(model.items.map(\.id), ["2"])
        XCTAssertEqual(model.items.first?.reading.currency, "VND")

        // Another «Цены в»: the same text, read again.
        model.pickFrom(Currency(code: "THB")!)
        XCTAssertEqual(model.items.first?.reading.currency, "THB")
        XCTAssertEqual(defaults.string(forKey: PriceScanDefaults.fromKey), "THB")
        XCTAssertEqual(defaults.string(forKey: PriceScanDefaults.fromZoneKey), "Asia/Ho_Chi_Minh")
    }

    func testPickingTheOtherSidesCurrencySwaps() {
        let model = model()
        model.pickFrom(.rub)
        XCTAssertEqual(model.from.code, "RUB")
        XCTAssertEqual(model.to.code, "VND")

        model.pickTo(.rub)
        XCTAssertEqual(model.from.code, "VND")
        XCTAssertEqual(model.to.code, "RUB")
    }

    func testTheDisplayCurrencyIsNotStoredAsAPick() {
        let model = model()
        model.pickTo(.usd)
        XCTAssertEqual(defaults.string(forKey: PriceScanDefaults.toKey), "USD")
        model.pickTo(.rub)
        XCTAssertNil(defaults.string(forKey: PriceScanDefaults.toKey))
    }

    func testAPickClearsTheTappedPrice() {
        let model = model()
        model.selected = PriceTagReading(amount: 45_000, currency: "VND", isExplicit: false)
        model.pickFrom(Currency(code: "THB")!)
        XCTAssertNil(model.selected)
    }
}

@MainActor
final class PriceScanInboxTests: XCTestCase {
    func testOpensOnlyItsLinkAndQuickAction() {
        let inbox = PriceScanInbox()
        XCTAssertFalse(inbox.open(URL(string: "akifi://quick-add?mode=expense")!))
        XCTAssertFalse(inbox.handleShortcutItem(type: "ru.akifi.app.quickEntry.expense"))
        XCTAssertNil(inbox.pending)

        XCTAssertTrue(inbox.open(URL(string: "akifi://price-scan")!))
        XCTAssertTrue(inbox.consume())
        XCTAssertFalse(inbox.consume())

        XCTAssertTrue(inbox.handleShortcutItem(type: PriceScanLaunch.shortcutType))
        XCTAssertTrue(inbox.consume())
    }

    func testAnOldRequestIsDropped() {
        let inbox = PriceScanInbox()
        let then = Date(timeIntervalSince1970: 1_800_000_000)
        inbox.request(now: then)
        XCTAssertFalse(inbox.consume(now: then.addingTimeInterval(PriceScanInbox.maxAge + 1)))
        XCTAssertNil(inbox.pending)
    }

    func testTheLinkParsesToNoOtherDeepLink() {
        XCTAssertNil(DeepLink.parse(PriceScanLaunch.url))
    }
}
