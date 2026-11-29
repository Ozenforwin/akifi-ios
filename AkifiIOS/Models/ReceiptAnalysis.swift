import Foundation

// The receipt scanner's wire types (`analyze-receipt`, `finalize-receipt`,
// `receipt_scans`). Every key added in 2026-11 (items, extras, the overall
// suggestion at the top level) is optional and decoded leniently: an older
// server, a payload without items or one malformed field must never fail
// the whole receipt.

/// `analyze-receipt`'s answer.
struct AnalyzeReceiptResponse: Decodable, Sendable {
    let ok: Bool
    let error: String?
    let detail: String?
    let analysis: ReceiptAnalysis?
    /// The scan row to finalize (top level; never inside `analysis`).
    let receiptScanId: String?
    let suggestedAccountId: String?
    /// The server's overall category: the request, the merchant's last
    /// one, the hint, the items' dominant category or the «Другое»
    /// fallback — `categorySource` says which.
    let suggestedCategoryId: String?
    let categorySource: String?

    enum CodingKeys: String, CodingKey {
        case ok, error, detail, analysis
        case receiptScanId = "receipt_scan_id"
        case suggestedAccountId = "suggested_account_id"
        case suggestedCategoryId = "suggested_category_id"
        case categorySource = "category_source"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        error = c.lenientString(.error)
        detail = c.lenientString(.detail)
        analysis = try c.decodeIfPresent(ReceiptAnalysis.self, forKey: .analysis)
        receiptScanId = c.lenientString(.receiptScanId)
        suggestedAccountId = c.lenientString(.suggestedAccountId)
        suggestedCategoryId = c.lenientString(.suggestedCategoryId)
        categorySource = c.lenientString(.categorySource)
    }

    init(
        ok: Bool, analysis: ReceiptAnalysis?, receiptScanId: String? = nil,
        suggestedAccountId: String? = nil, suggestedCategoryId: String? = nil,
        categorySource: String? = nil, error: String? = nil, detail: String? = nil
    ) {
        self.ok = ok
        self.analysis = analysis
        self.receiptScanId = receiptScanId
        self.suggestedAccountId = suggestedAccountId
        self.suggestedCategoryId = suggestedCategoryId
        self.categorySource = categorySource
        self.error = error
        self.detail = detail
    }
}

struct ReceiptAnalysis: Decodable, Sendable {
    let merchantName: String?
    let purchaseDate: String?
    /// Whole units (the server rounds it; the bigint column).
    let totalAmount: Double
    /// The printed total with its cents (server 2026-11+).
    let totalAmountExact: Double?
    let totalAmountRub: Double?
    let currency: String?
    let categoryHint: String?
    let summary: String?
    let confidence: Double?
    let categoryId: String?
    let receiptScanId: String?
    let suggestedAccountId: String?
    let suggestedCategoryId: String?
    let subtotal: Double?
    /// Added on top of the items (not VAT inside the prices).
    let tax: Double?
    let serviceCharge: Double?
    /// Positive; reduces the total.
    let discount: Double?
    let tip: Double?
    let items: [ReceiptLineItem]?
    let itemsTotal: Double?
    let itemsMismatch: Double?

    enum CodingKeys: String, CodingKey {
        case merchantName = "merchant_name"
        case purchaseDate = "purchase_date"
        case totalAmount = "total_amount"
        case totalAmountExact = "total_amount_exact"
        case totalAmountRub = "total_amount_rub"
        case currency
        case categoryHint = "category_hint"
        case summary, confidence
        case categoryId = "category_id"
        case receiptScanId = "receipt_scan_id"
        case suggestedAccountId = "suggested_account_id"
        case suggestedCategoryId = "suggested_category_id"
        case subtotal, tax
        case serviceCharge = "service_charge"
        case discount, tip, items
        case itemsTotal = "items_total"
        case itemsMismatch = "items_mismatch"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        merchantName = c.lenientString(.merchantName)
        purchaseDate = c.lenientString(.purchaseDate)
        totalAmount = c.lenientNumber(.totalAmount) ?? 0
        totalAmountExact = c.lenientNumber(.totalAmountExact)
        totalAmountRub = c.lenientNumber(.totalAmountRub)
        currency = c.lenientString(.currency)
        categoryHint = c.lenientString(.categoryHint)
        summary = c.lenientString(.summary)
        confidence = c.lenientNumber(.confidence)
        categoryId = c.lenientString(.categoryId)
        receiptScanId = c.lenientString(.receiptScanId)
        suggestedAccountId = c.lenientString(.suggestedAccountId)
        suggestedCategoryId = c.lenientString(.suggestedCategoryId)
        subtotal = c.lenientNumber(.subtotal)
        tax = c.lenientNumber(.tax)
        serviceCharge = c.lenientNumber(.serviceCharge)
        discount = c.lenientNumber(.discount)
        tip = c.lenientNumber(.tip)
        items = (try? c.decodeIfPresent(LossyArray<ReceiptLineItem>.self, forKey: .items))?.map(\.elements)
        itemsTotal = c.lenientNumber(.itemsTotal)
        itemsMismatch = c.lenientNumber(.itemsMismatch)
    }

    init(
        merchantName: String?, purchaseDate: String?, totalAmount: Double, totalAmountExact: Double? = nil,
        currency: String?, confidence: Double? = nil, subtotal: Double? = nil, tax: Double? = nil,
        serviceCharge: Double? = nil, discount: Double? = nil, tip: Double? = nil,
        items: [ReceiptLineItem]? = nil, summary: String? = nil
    ) {
        self.merchantName = merchantName
        self.purchaseDate = purchaseDate
        self.totalAmount = totalAmount
        self.totalAmountExact = totalAmountExact
        self.totalAmountRub = nil
        self.currency = currency
        self.categoryHint = nil
        self.summary = summary
        self.confidence = confidence
        self.categoryId = nil
        self.receiptScanId = nil
        self.suggestedAccountId = nil
        self.suggestedCategoryId = nil
        self.subtotal = subtotal
        self.tax = tax
        self.serviceCharge = serviceCharge
        self.discount = discount
        self.tip = tip
        self.items = items
        self.itemsTotal = nil
        self.itemsMismatch = nil
    }
}

/// One line of the receipt. Before 2026-11 the server sent only
/// `{name, qty, amount}` (amount could be null).
struct ReceiptLineItem: Decodable, Sendable, Equatable {
    let name: String
    let qty: Double?
    let unitPrice: Double?
    let amount: Double?
    let categoryName: String?
    let categoryId: String?

    enum CodingKeys: String, CodingKey {
        case name, qty, amount
        case unitPrice = "unit_price"
        case categoryName = "category_name"
        case categoryId = "category_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let name = c.lenientString(.name)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "item without a name")
        }
        self.name = name
        qty = c.lenientNumber(.qty)
        unitPrice = c.lenientNumber(.unitPrice)
        amount = c.lenientNumber(.amount)
        categoryName = c.lenientString(.categoryName)
        categoryId = c.lenientString(.categoryId)
    }

    init(name: String, qty: Double? = nil, unitPrice: Double? = nil, amount: Double?, categoryName: String? = nil, categoryId: String? = nil) {
        self.name = name
        self.qty = qty
        self.unitPrice = unitPrice
        self.amount = amount
        self.categoryName = categoryName
        self.categoryId = categoryId
    }
}

// MARK: - finalize-receipt

/// Link mode of `finalize-receipt`: the operations are saved already (by
/// the app, through its own ADR-001 path); the server links them to the
/// scan and keeps the edited items. A split receipt sends every piece's id
/// — the first is the one `receipt_scans.transaction_id` points at.
struct FinalizeReceiptRequest: Encodable, Sendable, Equatable {
    struct Item: Encodable, Sendable, Equatable {
        let name: String
        let qty: Decimal?
        let unit_price: Decimal?
        let amount: Decimal
        let category_id: String?
    }

    struct Piece: Encodable, Sendable, Equatable {
        let transaction_id: String
        let category_id: String?
        let amount: Decimal
        let item_indexes: [Int]
    }

    let receipt_scan_id: String
    let transaction_ids: [String]
    let account_id: String?
    let category_id: String?
    let transaction_date: String?
    let merchant_name: String?
    let currency: String
    let total_amount: Decimal
    let tax: Decimal?
    let service_charge: Decimal?
    let discount: Decimal?
    let tip: Decimal?
    let items: [Item]
    let split: [Piece]?
}

struct FinalizeReceiptResponse: Decodable, Sendable {
    let ok: Bool
    let receiptScanId: String?
    let duplicate: Bool?
    let linked: Bool?

    enum CodingKeys: String, CodingKey {
        case ok
        case receiptScanId = "receipt_scan_id"
        case duplicate, linked
    }
}

// MARK: - receipt_scans (the saved receipt of an operation)

/// The columns the operation's form reads: `receipt_scans` by
/// `transaction_id`, or by `analysis.transaction_ids` for the second and
/// later pieces of a split receipt.
struct ReceiptScanRecord: Decodable, Sendable {
    let id: String
    let transactionId: String?
    let merchantName: String?
    let currency: String?
    let analysis: Stored?

    static let columns = "id,transaction_id,merchant_name,currency,analysis"

    enum CodingKeys: String, CodingKey {
        case id
        case transactionId = "transaction_id"
        case merchantName = "merchant_name"
        case currency, analysis
    }

    init(id: String, transactionId: String?, merchantName: String?, currency: String?, analysis: Stored?) {
        self.id = id
        self.transactionId = transactionId
        self.merchantName = merchantName
        self.currency = currency
        self.analysis = analysis
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        transactionId = c.lenientString(.transactionId)
        merchantName = c.lenientString(.merchantName)
        currency = c.lenientString(.currency)
        analysis = try? c.decodeIfPresent(Stored.self, forKey: .analysis)
    }

    /// `receipt_scans.analysis`: the model's output plus what was saved.
    struct Stored: Decodable, Sendable {
        let items: [ReceiptLineItem]?
        let final: Final?
        let transactionIds: [String]?

        enum CodingKeys: String, CodingKey {
            case items, final
            case transactionIds = "transaction_ids"
        }

        init(items: [ReceiptLineItem]?, final: Final?, transactionIds: [String]?) {
            self.items = items
            self.final = final
            self.transactionIds = transactionIds
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            items = (try? c.decodeIfPresent(LossyArray<ReceiptLineItem>.self, forKey: .items))?.map(\.elements)
            final = try? c.decodeIfPresent(Final.self, forKey: .final)
            transactionIds = try? c.decodeIfPresent([String].self, forKey: .transactionIds)
        }
    }

    struct Final: Decodable, Sendable {
        let items: [ReceiptLineItem]
        let currency: String?
        let split: [Piece]?

        init(items: [ReceiptLineItem], currency: String?, split: [Piece]?) {
            self.items = items
            self.currency = currency
            self.split = split
        }

        enum CodingKeys: String, CodingKey { case items, currency, split }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            items = (try? c.decodeIfPresent(LossyArray<ReceiptLineItem>.self, forKey: .items))?.elements ?? []
            currency = c.lenientString(.currency)
            split = try? c.decodeIfPresent([Piece].self, forKey: .split)
        }
    }

    struct Piece: Decodable, Sendable {
        let transactionId: String
        let itemIndexes: [Int]

        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case itemIndexes = "item_indexes"
        }
    }
}

// MARK: - Lenient decoding

/// An array that skips the elements it can't decode.
struct LossyArray<Element: Decodable & Sendable>: Decodable, Sendable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            // `superDecoder()` always moves on, whatever the value is.
            guard let element = try? container.superDecoder() else { break }
            if let decoded = try? Element(from: element) { out.append(decoded) }
        }
        elements = out
    }
}

extension KeyedDecodingContainer {
    /// A string, or nil for a missing / null / non-string value.
    func lenientString(_ key: Key) -> String? {
        guard let value = try? decodeIfPresent(String.self, forKey: key) else { return nil }
        return value.isEmpty ? nil : value
    }

    /// A number sent as a number or as text ("145000"); nil otherwise.
    func lenientNumber(_ key: Key) -> Double? {
        if let number = try? decodeIfPresent(Double.self, forKey: key) { return number.isFinite ? number : nil }
        if let text = try? decodeIfPresent(String.self, forKey: key) {
            return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }
}
