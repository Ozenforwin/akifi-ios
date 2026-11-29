import CoreGraphics
import XCTest
@testable import AkifiIOS

// Receipt scanner (stream S8, 2026-11-29): decoding old and new server
// payloads, per-currency money, the split math, the overall category, the
// on-device total and the stage pacing.

private enum ReceiptFixtures {
    static let rates: [String: Double] = ["USD": 1.0, "RUB": 92.5, "VND": 26_200]

    /// `analyze-receipt` before 2026-11: no items worth the name, the
    /// suggestion at the top level only.
    static let oldPayload = """
    {"ok":true,"analysis":{"merchant_name":"Пятёрочка","purchase_date":"2026-11-28","total_amount":413,
     "total_amount_rub":413,"currency":"RUB","category_hint":"groceries","summary":"Продукты",
     "items":[{"name":"Хлеб","qty":1,"amount":45},{"name":"Пакет","qty":null,"amount":null}],"confidence":0.8},
     "category":{"id":"cat-food","name":"Продукты"},"suggested_account_id":"acc-1",
     "suggested_category_id":"cat-food","transaction":null,"receipt_scan_id":"scan-1"}
    """

    /// The owner's receipt (Seed Eats, Đà Nẵng) as the 2026-11 server answers.
    static let seedEatsPayload = """
    {"ok":true,"analysis":{"merchant_name":"Seed Eats","purchase_date":"2026-11-29","total_amount":380000,
     "total_amount_exact":380000,"currency":"VND","category_hint":"restaurant","summary":"Brunch",
     "confidence":0.93,"subtotal":380000,"tax":null,"service_charge":null,"discount":null,"tip":null,
     "items":[
       {"name":"La Donna","qty":1,"unit_price":145000,"amount":145000,"category_name":"Кафе","category_id":"cat-cafe"},
       {"name":"Power Omelette","qty":1,"unit_price":125000,"amount":125000,"category_name":"Кафе","category_id":"cat-cafe"},
       {"name":"Coffee - Latte","qty":1,"unit_price":65000,"amount":65000,"category_name":"Кафе","category_id":"cat-cafe"},
       {"name":"Coffee - Americano","qty":1,"unit_price":45000,"amount":45000,"category_name":"Кафе","category_id":"cat-gone"}],
     "items_total":380000,"items_mismatch":0,"schema_version":2,"suggested_category_id":"cat-cafe"},
     "category":{"id":"cat-cafe","name":"Кафе"},"suggested_account_id":"acc-1","suggested_category_id":"cat-cafe",
     "category_source":"items","transaction":null,"receipt_scan_id":"scan-2"}
    """

    static let known: Set<String> = ["cat-food", "cat-cafe", "cat-home", "cat-health"]

    static func decode(_ json: String) throws -> AnalyzeReceiptResponse {
        try JSONDecoder().decode(AnalyzeReceiptResponse.self, from: Data(json.utf8))
    }

    static func now() -> Date {
        AppDateFormatters.isoDate.date(from: "2026-11-29")!.addingTimeInterval(15 * 3600)
    }

    /// The «Green Mart» harness receipt: 210 000 ₫ of items, −10 000, +16 000 VAT.
    static func greenMart(total: Decimal = 216_000) -> ReceiptDraft {
        ReceiptDraft(
            merchant: "Green Mart",
            purchaseDate: nil,
            currency: .vnd,
            items: [
                ReceiptDraftItem(name: "Sữa tươi", amount: 32_000, categoryId: "cat-food"),
                ReceiptDraftItem(name: "Bánh mì", amount: 15_000, categoryId: "cat-food"),
                ReceiptDraftItem(name: "Trứng gà", amount: 38_000, categoryId: "cat-food"),
                ReceiptDraftItem(name: "Nước giặt", amount: 59_000, categoryId: "cat-home"),
                ReceiptDraftItem(name: "Kem đánh răng", amount: 42_000, categoryId: "cat-health"),
                ReceiptDraftItem(name: "Cà phê lon", qty: 2, unitPrice: 12_000, amount: 24_000, categoryId: "cat-cafe"),
            ],
            extras: ReceiptExtras(tax: 16_000, discount: 10_000),
            total: total,
            source: .server,
            receiptScanId: "scan-3"
        )
    }

    /// Vision's lines for the Seed Eats receipt (top-left boxes).
    static let seedEatsLines: [ReceiptTextLine] = [
        line("deedeats", 0.2106, 0.0825, 0.5747, 0.0537),
        line("TEMPORARY INVOICE", 0.2457, 0.2000, 0.5086, 0.0375),
        line("Bill number: 290043", 0.2954, 0.2384, 0.4012, 0.0276),
        line("Code: #503MU", 0.0776, 0.2993, 0.2540, 0.0271),
        line("CS: SeedEats", 0.4910, 0.2994, 0.2295, 0.0247),
        line("Table: M9 - Main", 0.0739, 0.3341, 0.2774, 0.0278),
        line("Date: 29/11/2026", 0.4910, 0.3328, 0.3034, 0.0276),
        line("Time In: : 14:24", 0.0719, 0.3705, 0.2555, 0.0263),
        line("Time out: 15:04", 0.4887, 0.3701, 0.2720, 0.0293),
        line("Number person: 2", 0.0659, 0.4068, 0.3054, 0.0292),
        line("No", 0.0818, 0.4491, 0.0539, 0.0262),
        line("Item Name", 0.2849, 0.4491, 0.1986, 0.0286),
        line("Qty", 0.6336, 0.4486, 0.0722, 0.0355),
        line("Amount", 0.7516, 0.4515, 0.1435, 0.0285),
        line("La Donna", 0.1716, 0.4954, 0.1638, 0.0266),
        line("145,000", 0.7764, 0.4971, 0.1417, 0.0334),
        line("2", 0.0938, 0.5363, 0.0240, 0.0247),
        line("Power Omelette", 0.1732, 0.5361, 0.2744, 0.0279),
        line("125,000", 0.7763, 0.5390, 0.1400, 0.0325),
        line("Coffee - Latle", 0.1736, 0.5803, 0.2298, 0.0251),
        line("65,000", 0.7963, 0.5826, 0.1181, 0.0325),
        line("4", 0.0938, 0.6221, 0.0259, 0.0247),
        line("Coffee - Americano", 0.1756, 0.6221, 0.3273, 0.0247),
        line("45,000", 0.7943, 0.6248, 0.1179, 0.0308),
        line("Amount:", 0.0654, 0.6743, 0.1466, 0.0247),
        line("380,000", 0.7724, 0.6757, 0.1458, 0.0323),
        line("Total Amount:", 0.0679, 0.7209, 0.2395, 0.0234),
        line("380,000", 0.7703, 0.7204, 0.1441, 0.0330),
        line("SEED EATS", 0.3951, 0.7482, 0.1898, 0.0254),
        line("Address: 139 Chính Hữu, Son Trà, Đà Nắng", 0.1296, 0.7746, 0.6989, 0.0351),
        line("Thank you", 0.4085, 0.8844, 0.1670, 0.0245),
        line("Powered by IPOS vn", 0.3352, 0.9091, 0.3138, 0.0272),
    ]

    static func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> ReceiptTextLine {
        ReceiptTextLine(text: text, box: CGRect(x: x, y: y, width: w, height: h))
    }

    /// One printed row: label left, number right, at `y`.
    static func row(_ label: String, _ value: String?, y: CGFloat) -> [ReceiptTextLine] {
        var out = [line(label, 0.05, y, 0.4, 0.03)]
        if let value { out.append(line(value, 0.7, y + 0.002, 0.25, 0.03)) }
        return out
    }
}

private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
}

// MARK: - Decoding

final class ReceiptDecodingTests: XCTestCase {
    func test_oldServerPayload_decodesAndBuildsADraft() throws {
        let response = try ReceiptFixtures.decode(ReceiptFixtures.oldPayload)
        XCTAssertTrue(response.ok)
        // Top-level keys (1.6.0 looked for them inside `analysis`).
        XCTAssertEqual(response.receiptScanId, "scan-1")
        XCTAssertEqual(response.suggestedCategoryId, "cat-food")
        XCTAssertNil(response.categorySource)
        XCTAssertEqual(response.analysis?.items?.count, 2)
        XCTAssertNil(response.analysis?.items?[1].amount)
        XCTAssertNil(response.analysis?.totalAmountExact)

        let draft = try XCTUnwrap(ReceiptDraft.make(
            from: response, fallbackCurrency: .usd, knownCategoryIds: ReceiptFixtures.known, now: ReceiptFixtures.now()
        ))
        XCTAssertEqual(draft.currency, .rub)
        XCTAssertEqual(draft.total, 413)
        XCTAssertEqual(draft.items.map(\.name), ["Хлеб"])        // the line without an amount is dropped
        XCTAssertEqual(draft.receiptScanId, "scan-1")
        XCTAssertEqual(draft.serverCategoryId, "cat-food")
        XCTAssertNotNil(draft.purchaseDate)
        XCTAssertEqual(
            ReceiptCategoryRules.autoCategory(items: draft.items, serverCategoryId: draft.serverCategoryId, serverSource: draft.serverCategorySource),
            "cat-food"
        )
    }

    func test_seedEats_newPayload_hasItemsCategoriesAndAddsUp() throws {
        let response = try ReceiptFixtures.decode(ReceiptFixtures.seedEatsPayload)
        XCTAssertEqual(response.categorySource, "items")
        let analysis = try XCTUnwrap(response.analysis)
        XCTAssertEqual(analysis.items?.count, 4)
        XCTAssertEqual(analysis.items?.first?.unitPrice, 145_000)
        XCTAssertEqual(analysis.itemsMismatch, 0)

        let draft = try XCTUnwrap(ReceiptDraft.make(
            from: response, fallbackCurrency: .rub, knownCategoryIds: ReceiptFixtures.known, now: ReceiptFixtures.now()
        ))
        XCTAssertEqual(draft.currency, .vnd)
        XCTAssertEqual(draft.total, 380_000)
        XCTAssertEqual(draft.items.map(\.amount), [145_000, 125_000, 65_000, 45_000])
        // A category the user no longer has is dropped.
        XCTAssertEqual(draft.items.map(\.categoryId), ["cat-cafe", "cat-cafe", "cat-cafe", nil])
        XCTAssertEqual(draft.itemsTotal, 380_000)
        XCTAssertEqual(draft.mismatch, 0)
        XCTAssertTrue(draft.isBalanced)
        XCTAssertEqual(ReceiptCategoryRules.dominantCategory(draft.items), "cat-cafe")
    }

    func test_malformedFields_areSkippedNotFatal() throws {
        let json = """
        {"ok":true,"analysis":{"total_amount":"12.5","currency":"usd","tax":"oops",
         "items":[{"amount":5},"junk",{"name":"Tea","amount":"12.5","qty":"1"},7,null,[1,2]]},
         "suggested_category_id":42}
        """
        let response = try ReceiptFixtures.decode(json)
        XCTAssertEqual(response.analysis?.totalAmount, 12.5)
        XCTAssertNil(response.analysis?.tax)
        XCTAssertEqual(response.analysis?.items, [ReceiptLineItem(name: "Tea", qty: 1, amount: 12.5)])
        XCTAssertNil(response.suggestedCategoryId)
        let draft = try XCTUnwrap(ReceiptDraft.make(from: response, fallbackCurrency: .rub, knownCategoryIds: []))
        XCTAssertEqual(draft.currency, .usd)
        XCTAssertEqual(draft.total, Decimal(string: "12.5"))
    }

    func test_errorPayload_decodes() throws {
        let response = try ReceiptFixtures.decode(#"{"error":"daily_limit","detail":"limit"}"#)
        XCTAssertFalse(response.ok)
        XCTAssertNil(response.analysis)
        XCTAssertEqual(response.error, "daily_limit")
    }

    func test_plausibleDate() {
        let now = ReceiptFixtures.now()
        XCTAssertNotNil(ReceiptDraft.plausibleDate("2026-11-28", now: now))
        XCTAssertNotNil(ReceiptDraft.plausibleDate("2026-11-29T10:00:00", now: now))
        XCTAssertNil(ReceiptDraft.plausibleDate("2024-01-01", now: now))
        XCTAssertNil(ReceiptDraft.plausibleDate("2026-12-05", now: now))
        XCTAssertNil(ReceiptDraft.plausibleDate("29/11/2026", now: now))
        XCTAssertNil(ReceiptDraft.plausibleDate(nil, now: now))
    }

    func test_savedItems_singleAndSplitPiece() {
        let items = [
            ReceiptLineItem(name: "A", amount: 1), ReceiptLineItem(name: "B", amount: 2), ReceiptLineItem(name: "C", amount: 3),
        ]
        let split = """
        [{"transaction_id":"aaaa","item_indexes":[0,2,9]},{"transaction_id":"bbbb","item_indexes":[1]}]
        """
        let pieces = try! JSONDecoder().decode([ReceiptScanRecord.Piece].self, from: Data(split.utf8))
        let record = ReceiptScanRecord(
            id: "s", transactionId: "aaaa", merchantName: "M", currency: "VND",
            analysis: .init(items: nil, final: .init(items: items, currency: "VND", split: pieces), transactionIds: ["aaaa", "bbbb"])
        )
        XCTAssertEqual(record.savedItems(forTransaction: "AAAA").items.map(\.name), ["A", "C"])
        XCTAssertEqual(record.savedItems(forTransaction: "bbbb").items.map(\.name), ["B"])
        XCTAssertEqual(record.savedItems(forTransaction: "bbbb").pieceCount, 2)

        let modelOnly = ReceiptScanRecord(
            id: "s", transactionId: "t", merchantName: nil, currency: "RUB",
            analysis: .init(items: items, final: nil, transactionIds: nil)
        )
        let saved = modelOnly.savedItems(forTransaction: "t")
        XCTAssertEqual(saved.items.count, 3)
        XCTAssertEqual(saved.pieceCount, 1)
        XCTAssertEqual(saved.currencyCode, "RUB")
    }

    func test_storedAnalysis_decodesFinalAndIds() throws {
        let json = """
        {"id":"s1","transaction_id":"t1","merchant_name":"Seed Eats","currency":"VND",
         "analysis":{"total_amount":380000,"items":[{"name":"La Donna","amount":145000}],
         "transaction_ids":["t1","t2"],
         "final":{"items":[{"name":"La Donna","qty":1,"unit_price":145000,"amount":145000,"category_id":null}],
                  "currency":"VND","split":null,"saved_at":"2026-11-29T08:00:00Z"}}}
        """
        let record = try JSONDecoder().decode(ReceiptScanRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.analysis?.transactionIds, ["t1", "t2"])
        XCTAssertEqual(record.analysis?.final?.items.first?.unitPrice, 145_000)
        XCTAssertEqual(record.savedItems(forTransaction: "t1").items.count, 1)
    }
}

// MARK: - Money

final class ReceiptMoneyTests: XCTestCase {
    private let ru = Locale(identifier: "ru_RU")

    func test_formatsByTheCurrencysDecimals() {
        XCTAssertEqual(plain(ReceiptMoney.format(380_000, currency: .vnd, locale: ru)), "380 000 ₫")
        XCTAssertEqual(plain(ReceiptMoney.format(400, currency: .rub, locale: ru)), "400 ₽")
        // Kopecks on a receipt are kept, though roubles usually show none.
        XCTAssertEqual(plain(ReceiptMoney.format(Decimal(string: "412.5")!, currency: .rub, locale: ru)), "412,50 ₽")
        XCTAssertEqual(plain(ReceiptMoney.format(12, currency: .usd, locale: ru)), "12,00 $")
        XCTAssertEqual(ReceiptMoney.format(380_000, currency: .vnd, locale: Locale(identifier: "en_US")), "380,000\u{00A0}₫")
        XCTAssertFalse(ReceiptMoney.format(380_000, currency: .vnd, locale: ru).contains(".00"))
    }

    func test_scaleIsTheStoredMinorUnit() {
        XCTAssertEqual(ReceiptMoney.scale(for: .vnd), 0)
        XCTAssertEqual(ReceiptMoney.scale(for: .rub), 2)
        XCTAssertEqual(ReceiptMoney.rounded(Decimal(string: "380000.4")!, currency: .vnd), 380_000)
        XCTAssertEqual(ReceiptMoney.rounded(Decimal(string: "412.505")!, currency: .rub), Decimal(string: "412.51"))
    }

    func test_parseTypedAmounts() {
        XCTAssertEqual(ReceiptMoney.parse("380 000"), 380_000)
        XCTAssertEqual(ReceiptMoney.parse("412,50"), Decimal(string: "412.5"))
        XCTAssertNil(ReceiptMoney.parse(" "))
    }

    func test_quantityLine() {
        let item = ReceiptDraftItem(name: "Cà phê", qty: 2, unitPrice: 12_000, amount: 24_000)
        XCTAssertEqual(item.quantityLine(currency: .vnd, locale: ru).map(plain), "2 × 12 000 ₫")
        XCTAssertNil(ReceiptDraftItem(name: "x", qty: 1, amount: 5).quantityLine(currency: .vnd))
    }
}

// MARK: - Split

final class ReceiptSplitTests: XCTestCase {
    func test_allocate_sumsExactly_largestRemainder() {
        // RUB: kopecks.
        XCTAssertEqual(ReceiptSplitPlanner.allocate(1000, weights: [1, 1, 1], scale: 2),
                       [Decimal(string: "333.34")!, Decimal(string: "333.33")!, Decimal(string: "333.33")!])
        // VND: whole dong.
        XCTAssertEqual(ReceiptSplitPlanner.allocate(100_000, weights: [1, 1, 1], scale: 0), [33_334, 33_333, 33_333])
        XCTAssertNil(ReceiptSplitPlanner.allocate(100, weights: [0, -1], scale: 0))
        XCTAssertEqual(ReceiptSplitPlanner.allocate(10, weights: [0, 3], scale: 0), [0, 10])
    }

    func test_greenMart_extrasSpreadInProportion() {
        let draft = ReceiptFixtures.greenMart()
        XCTAssertEqual(draft.extras.net, 6_000)
        XCTAssertTrue(draft.isBalanced)
        let pieces = ReceiptSplitPlanner.plan(items: draft.items, overallCategoryId: nil, total: draft.total, currency: .vnd)
        XCTAssertEqual(pieces.map(\.categoryId), ["cat-food", "cat-home", "cat-health", "cat-cafe"])
        // 216 000 × 85/210, 59/210, 42/210, 24/210; two leftover dong to
        // the largest remainders (tie → the bigger weight).
        XCTAssertEqual(pieces.map(\.amount), [87_428, 60_686, 43_200, 24_686])
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.amount }, 216_000)
        XCTAssertEqual(pieces.first?.itemIndexes, [0, 1, 2])
        XCTAssertEqual(pieces.first?.itemsAmount, 85_000)
    }

    func test_uncategorizedItemsJoinTheOverallCategory() {
        var draft = ReceiptFixtures.greenMart()
        draft.items[3].categoryId = nil
        let pieces = ReceiptSplitPlanner.plan(items: draft.items, overallCategoryId: "cat-food", total: draft.total, currency: .vnd)
        XCTAssertEqual(pieces.count, 3)
        XCTAssertEqual(pieces.first?.itemIndexes, [0, 1, 2, 3])
        XCTAssertEqual(ReceiptCategoryRules.distinctCategoryCount(draft.items, overall: "cat-food"), 3)
        // No overall category: the uncategorized item is a piece of its own
        // («Без категории»), but doesn't count as a category.
        XCTAssertEqual(ReceiptCategoryRules.distinctCategoryCount(draft.items, overall: nil), 3)
        let withoutOverall = ReceiptSplitPlanner.plan(items: draft.items, overallCategoryId: nil, total: draft.total, currency: .vnd)
        XCTAssertEqual(withoutOverall.count, 4)
        XCTAssertTrue(withoutOverall.contains { $0.categoryId == nil && $0.itemIndexes == [3] })
    }

    func test_rubleReceipt_kopecksAddUp() {
        let draft = ReceiptDraft(
            merchant: "", purchaseDate: nil, currency: .rub,
            items: [
                ReceiptDraftItem(name: "a", amount: Decimal(string: "99.99")!, categoryId: "x"),
                ReceiptDraftItem(name: "b", amount: Decimal(string: "0.01")!, categoryId: "y"),
                ReceiptDraftItem(name: "c", amount: Decimal(string: "33.33")!, categoryId: "z"),
            ],
            extras: ReceiptExtras(serviceCharge: Decimal(string: "13.33")!),
            total: Decimal(string: "146.66")!, source: .server
        )
        XCTAssertTrue(draft.isBalanced)
        let pieces = ReceiptSplitPlanner.plan(items: draft.items, overallCategoryId: nil, total: draft.total, currency: .rub)
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.amount }, Decimal(string: "146.66"))
        for piece in pieces { XCTAssertEqual(MoneyRounding.rounded(piece.amount, scale: 2), piece.amount) }
    }

    func test_mismatch() {
        let off = ReceiptFixtures.greenMart(total: 225_000)
        XCTAssertEqual(off.mismatch, 9_000)
        XCTAssertFalse(off.isBalanced)
        // The pieces still add up to the TOTAL (the gap is spread too).
        let pieces = ReceiptSplitPlanner.plan(items: off.items, overallCategoryId: nil, total: off.total, currency: .vnd)
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.amount }, 225_000)
    }
}

// MARK: - Saving

final class ReceiptSavePlannerTests: XCTestCase {
    func test_vndReceiptOnRubAccount_convertsLikeTheForm() throws {
        let draft = ReceiptFixtures.greenMart()
        let single = try ReceiptSavePlanner.operations(
            draft: draft, overallCategoryId: "cat-food", split: false, accountCurrency: "RUB", rates: ReceiptFixtures.rates
        )
        let form = try TransactionFormView.entryAmounts(amount: 216_000, entryCurrency: "VND", accountCurrency: "RUB", rates: ReceiptFixtures.rates)
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single[0].nativeAmount, form.native)
        XCTAssertEqual(single[0].nativeAmount, Decimal(string: "762.6"))
        XCTAssertEqual(single[0].foreignAmount, 216_000)
        XCTAssertEqual(single[0].foreignCurrency, "VND")
        XCTAssertEqual(single[0].fxRate, form.fxRate)
        XCTAssertEqual(single[0].categoryId, "cat-food")
        XCTAssertEqual(single[0].itemIndexes, Array(0..<6))

        let split = try ReceiptSavePlanner.operations(
            draft: draft, overallCategoryId: "cat-food", split: true, accountCurrency: "RUB", rates: ReceiptFixtures.rates
        )
        XCTAssertEqual(split.count, 4)
        // Every piece in both currencies; both sums exact.
        XCTAssertEqual(split.reduce(0) { $0 + $1.receiptAmount }, 216_000)
        XCTAssertEqual(split.reduce(0) { $0 + $1.nativeAmount }, form.native)
        for piece in split {
            XCTAssertEqual(piece.foreignAmount, piece.receiptAmount)
            XCTAssertEqual(piece.fxRate, piece.nativeAmount / piece.receiptAmount)
            XCTAssertEqual(MoneyRounding.rounded(piece.nativeAmount, scale: 2), piece.nativeAmount)
        }
    }

    func test_sameCurrency_noForeignFields() throws {
        let ops = try ReceiptSavePlanner.operations(
            draft: ReceiptFixtures.greenMart(), overallCategoryId: nil, split: true, accountCurrency: "VND", rates: [:]
        )
        XCTAssertEqual(ops.map(\.nativeAmount), [87_428, 60_686, 43_200, 24_686])
        XCTAssertTrue(ops.allSatisfy { $0.foreignAmount == nil && $0.fxRate == nil && $0.foreignCurrency == nil })
    }

    func test_refusesWithoutRateOrAmount() {
        XCTAssertThrowsError(try ReceiptSavePlanner.operations(
            draft: ReceiptFixtures.greenMart(), overallCategoryId: nil, split: false, accountCurrency: "KZT", rates: ReceiptFixtures.rates
        )) { XCTAssertTrue($0 is MissingFXRateError) }
        XCTAssertThrowsError(try ReceiptSavePlanner.operations(
            draft: ReceiptFixtures.greenMart(total: 0), overallCategoryId: nil, split: false, accountCurrency: "VND", rates: [:]
        )) { XCTAssertEqual($0 as? ReceiptSavePlanner.EmptyAmountError, ReceiptSavePlanner.EmptyAmountError()) }
    }

    func test_splitWithOneCategory_isOneOperation() throws {
        var draft = ReceiptFixtures.greenMart()
        for index in draft.items.indices { draft.items[index].categoryId = "cat-food" }
        let ops = try ReceiptSavePlanner.operations(draft: draft, overallCategoryId: "cat-food", split: true, accountCurrency: "VND", rates: [:])
        XCTAssertEqual(ops.count, 1)
    }

    func test_finalizeRequest_carriesItemsAndPieces() throws {
        let draft = ReceiptFixtures.greenMart()
        let ops = try ReceiptSavePlanner.operations(draft: draft, overallCategoryId: nil, split: true, accountCurrency: "VND", rates: [:])
        let request = ReceiptSavePlanner.finalizeRequest(
            receiptScanId: "scan-3", draft: draft, operations: ops, transactionIds: ["t1", "t2", "t3", "t4"],
            accountId: "acc", overallCategoryId: "cat-food", day: ReceiptFixtures.now()
        )
        XCTAssertEqual(request.transaction_ids, ["t1", "t2", "t3", "t4"])
        XCTAssertEqual(request.items.count, 6)
        XCTAssertEqual(request.split?.map(\.transaction_id), ["t1", "t2", "t3", "t4"])
        XCTAssertEqual(request.split?.first?.item_indexes, [0, 1, 2])
        XCTAssertEqual(request.transaction_date, "2026-11-29")
        XCTAssertEqual(request.discount, 10_000)

        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        XCTAssertEqual(json?["receipt_scan_id"] as? String, "scan-3")
        XCTAssertEqual((json?["total_amount"] as? NSNumber)?.intValue, 216_000)
        XCTAssertNil(json?["tip"])

        let single = ReceiptSavePlanner.finalizeRequest(
            receiptScanId: "scan-3", draft: draft, operations: [ops[0]], transactionIds: ["t1"],
            accountId: nil, overallCategoryId: nil, day: ReceiptFixtures.now()
        )
        XCTAssertNil(single.split)
    }

    func test_writeDate_todayKeepsTheTime_otherDaysNoon() {
        var calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(identifier: "UTC")!
        calendar.timeZone = utc
        let now = ReceiptFixtures.now()
        let earlier = calendar.date(byAdding: .day, value: -9, to: now)!
        XCTAssertTrue(ReceiptSavePlanner.writeDate(day: earlier, now: now, calendar: calendar, timeZone: utc).hasSuffix("T12:00:00"))
        XCTAssertEqual(
            ReceiptSavePlanner.writeDate(day: now, now: now, calendar: calendar, timeZone: utc),
            TransactionFormDates.string(from: now, timeZone: utc)
        )
    }
}

// MARK: - Category rules

final class ReceiptCategoryRulesTests: XCTestCase {
    private func item(_ amount: Decimal, _ category: String?) -> ReceiptDraftItem {
        ReceiptDraftItem(name: "x", amount: amount, categoryId: category)
    }

    func test_dominantByAmount_tieToFirst() {
        XCTAssertEqual(ReceiptCategoryRules.dominantCategory([item(30, "a"), item(50, "b"), item(40, "a"), item(500, nil)]), "a")
        XCTAssertEqual(ReceiptCategoryRules.dominantCategory([item(50, "b"), item(50, "a")]), "b")
        XCTAssertNil(ReceiptCategoryRules.dominantCategory([item(10, nil)]))
    }

    func test_autoCategory() {
        let items = [item(100, "cafe"), item(20, "food")]
        // The merchant's last category beats the items.
        XCTAssertEqual(ReceiptCategoryRules.autoCategory(items: items, serverCategoryId: "food", serverSource: "merchant"), "food")
        XCTAssertEqual(ReceiptCategoryRules.autoCategory(items: items, serverCategoryId: "food", serverSource: "hint"), "cafe")
        // Without items: the server's pick, unless it is only the fallback.
        XCTAssertEqual(ReceiptCategoryRules.autoCategory(items: [], serverCategoryId: "food", serverSource: "hint"), "food")
        XCTAssertNil(ReceiptCategoryRules.autoCategory(items: [], serverCategoryId: "other", serverSource: "fallback"))
    }
}

// MARK: - On-device total

final class ReceiptOnDeviceReaderTests: XCTestCase {
    func test_amounts() {
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "145,000"), [145_000])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "216.000 đ"), [216_000])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "ИТОГ =1 234,50"), [Decimal(string: "1234.5")!])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "$12.99"), [Decimal(string: "12.99")!])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "Time In: : 14:24"), [])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "Date: 29/11/2026"), [])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "VAT 8%"), [])
        XCTAssertEqual(ReceiptOnDeviceReader.amounts(in: "Cà phê lon  2 x 12.000"), [2, 12_000])
    }

    func test_rowsJoinALabelAndItsPrice() {
        let rows = ReceiptOnDeviceReader.rows(ReceiptFixtures.seedEatsLines)
        XCTAssertTrue(rows.contains { $0.text == "Total Amount:  380,000" })
        XCTAssertTrue(rows.contains { $0.text == "La Donna  145,000" })
    }

    func test_seedEats_totalIsConfidentAndVND() throws {
        let total = try XCTUnwrap(ReceiptOnDeviceReader.total(in: ReceiptFixtures.seedEatsLines))
        XCTAssertEqual(total.amount, 380_000)
        XCTAssertTrue(total.isConfident)
        XCTAssertEqual(total.currencyCode, "VND")      // no «₫» printed: the address says Vietnam
    }

    func test_russianReceipt_subtotalCashAndChangeAreNotTheTotal() throws {
        var lines: [ReceiptTextLine] = []
        lines += ReceiptFixtures.row("ООО «Ромашка»", nil, y: 0.05)
        lines += ReceiptFixtures.row("Хлеб", "45,00", y: 0.20)
        lines += ReceiptFixtures.row("Молоко 2 x 89,90", "179,80", y: 0.25)
        lines += ReceiptFixtures.row("ПОДЫТОГ", "224,80", y: 0.35)
        lines += ReceiptFixtures.row("СКИДКА", "-10,00", y: 0.40)
        lines += ReceiptFixtures.row("ИТОГ", "=214,80", y: 0.45)
        lines += ReceiptFixtures.row("в т.ч. НДС 20%", "35,80", y: 0.50)
        lines += ReceiptFixtures.row("НАЛИЧНЫМИ", "=500,00", y: 0.55)
        lines += ReceiptFixtures.row("СДАЧА", "=285,20", y: 0.60)
        lines += ReceiptFixtures.row("Сумма в руб.", nil, y: 0.70)
        let total = try XCTUnwrap(ReceiptOnDeviceReader.total(in: lines))
        XCTAssertEqual(total.amount, Decimal(string: "214.8"))
        XCTAssertTrue(total.isConfident)
        XCTAssertEqual(total.currencyCode, "RUB")
    }

    func test_weakTotal_labelOnItsOwnRow_andCurrency() throws {
        var lines: [ReceiptTextLine] = []
        lines += ReceiptFixtures.row("COFFEE", "$4.50", y: 0.2)
        lines += ReceiptFixtures.row("TOTAL", nil, y: 0.3)
        lines += ReceiptFixtures.row("12.99", nil, y: 0.34)
        lines += ReceiptFixtures.row("CASH", "20.00", y: 0.4)
        let total = try XCTUnwrap(ReceiptOnDeviceReader.total(in: lines))
        XCTAssertEqual(total.amount, Decimal(string: "12.99"))
        XCTAssertTrue(total.isConfident)                 // the only candidate
        XCTAssertEqual(total.currencyCode, "USD")
    }

    func test_noTotalLabel_noTotal() {
        let lines = ReceiptFixtures.row("Bill number: 290043", nil, y: 0.1) + ReceiptFixtures.row("Amount:", "380,000", y: 0.2)
        XCTAssertNil(ReceiptOnDeviceReader.total(in: lines))
        XCTAssertNil(ReceiptOnDeviceReader.total(in: []))
    }

    func test_vietnameseTotal() throws {
        var lines: [ReceiptTextLine] = []
        lines += ReceiptFixtures.row("Tạm tính", "210.000", y: 0.5)
        lines += ReceiptFixtures.row("Giảm giá", "-10.000", y: 0.55)
        lines += ReceiptFixtures.row("TỔNG CỘNG", "216.000 đ", y: 0.6)
        let total = try XCTUnwrap(ReceiptOnDeviceReader.total(in: lines))
        XCTAssertEqual(total.amount, 216_000)
        XCTAssertEqual(total.currencyCode, "VND")
    }

    func test_onDeviceDraft() {
        let total = ReceiptOnDeviceTotal(amount: 380_000, isConfident: true, currencyCode: "VND")
        let draft = ReceiptDraft.onDevice(total: total, currency: .vnd)
        XCTAssertEqual(draft.source, .onDevice)
        XCTAssertEqual(draft.total, 380_000)
        XCTAssertTrue(draft.items.isEmpty)
        XCTAssertEqual(ReceiptDraft.onDevice(total: nil, currency: .rub).source, .manual)
    }
}

// MARK: - Stage pacing

final class ReceiptStagePacerTests: XCTestCase {
    private func times(_ pacer: ReceiptStagePacer) -> [ReceiptScanStage: TimeInterval] {
        Dictionary(uniqueKeysWithValues: pacer.schedule().map { ($0.stage, $0.time) })
    }

    func test_spacedEvents_showWhenTheyHappen_finalSqueezed() {
        var pacer = ReceiptStagePacer(minimumStep: 0.35, maximumFinalDelay: 0.4)
        pacer.record(.prepared, at: 0)
        pacer.record(.sent, at: 0.1)
        pacer.record(.read, at: 1.0)
        pacer.record(.total, at: 1.0)
        for stage in [ReceiptScanStage.parsed, .categories, .done] { pacer.record(stage, at: 5) }
        let t = times(pacer)
        XCTAssertEqual(t[.prepared], 0)
        XCTAssertEqual(t[.read], 1.0)
        XCTAssertEqual(t[.total] ?? 0, 1.35, accuracy: 1e-9)    // no flash: 0.35 after «Читаю»
        XCTAssertEqual(t[.sent] ?? 0, 1.7, accuracy: 1e-9)      // sent early, ticked in order
        XCTAssertEqual(t[.parsed], 5)
        XCTAssertEqual(t[.categories] ?? 0, 5.2, accuracy: 1e-9)
        XCTAssertEqual(t[.done] ?? 0, 5.4, accuracy: 1e-9)      // ≤ answer + 0.4
    }

    func test_burst_neverHoldsTheResultBack() {
        var pacer = ReceiptStagePacer(minimumStep: 0.35, maximumFinalDelay: 0.4)
        for stage in ReceiptScanStage.allCases { pacer.record(stage, at: 0) }
        let schedule = pacer.schedule()
        XCTAssertEqual(schedule.count, 7)
        XCTAssertEqual(schedule.last?.time ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(schedule.map(\.time), schedule.map(\.time).sorted())
    }

    func test_skippedStage_takesNoTime_unresolvedBlocks() {
        var pacer = ReceiptStagePacer(minimumStep: 0.35, maximumFinalDelay: 0.4)
        pacer.record(.prepared, at: 0)
        pacer.record(.sent, at: 0.1)
        XCTAssertEqual(pacer.schedule().map(\.stage), [.prepared])     // waits for Vision
        pacer.record(.read, at: 1)
        pacer.skip(.total, at: 1)
        XCTAssertEqual(pacer.schedule().map(\.stage), [.prepared, .read, .sent])
        XCTAssertEqual(times(pacer)[.sent] ?? 0, 1.35, accuracy: 1e-9)
        XCTAssertEqual(pacer.visibleCount(at: 1.2), 2)
        XCTAssertEqual(pacer.nextChange(after: 1.2) ?? 0, 1.35, accuracy: 1e-9)
        XCTAssertNil(pacer.nextChange(after: 2))
    }

    func test_serverBeforeVision_skipsVisionStages() {
        var pacer = ReceiptStagePacer(minimumStep: 0.35, maximumFinalDelay: 0.4)
        pacer.record(.prepared, at: 0)
        pacer.record(.sent, at: 0.1)
        pacer.skip(.read, at: 2)
        pacer.skip(.total, at: 2)
        for stage in [ReceiptScanStage.parsed, .categories, .done] { pacer.record(stage, at: 2) }
        // A late Vision report changes nothing.
        pacer.record(.read, at: 3)
        let t = times(pacer)
        XCTAssertNil(t[.read])
        XCTAssertEqual(t[.sent] ?? 0, 0.35, accuracy: 1e-9)
        XCTAssertEqual(t[.done] ?? 0, 2.4, accuracy: 1e-9)
    }
}
