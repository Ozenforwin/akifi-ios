import Foundation

/// One editable line of a recognised receipt.
struct ReceiptDraftItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var qty: Decimal?
    var unitPrice: Decimal?
    /// The line total, in the receipt's currency.
    var amount: Decimal
    /// One of the user's expense categories, or nil.
    var categoryId: String?

    init(id: UUID = UUID(), name: String, qty: Decimal? = nil, unitPrice: Decimal? = nil, amount: Decimal, categoryId: String? = nil) {
        self.id = id
        self.name = name
        self.qty = qty
        self.unitPrice = unitPrice
        self.amount = amount
        self.categoryId = categoryId
    }

    /// «2 × 45 000 ₫» when the receipt shows more than one, else nil.
    func quantityLine(currency: Currency, locale: Locale = .current) -> String? {
        guard let qty, qty != 1, qty > 0 else { return nil }
        let qtyText = NSDecimalNumber(decimal: qty).stringValue
        let unit = unitPrice ?? (amount / qty)
        return "\(qtyText) × \(ReceiptMoney.format(unit, currency: currency, locale: locale))"
    }
}

/// What the receipt adds on top of the items (or takes off).
struct ReceiptExtras: Equatable, Sendable {
    var tax: Decimal?
    var serviceCharge: Decimal?
    /// Positive: reduces the total.
    var discount: Decimal?
    var tip: Decimal?

    var isEmpty: Bool { tax == nil && serviceCharge == nil && discount == nil && tip == nil }

    /// Tax + service + tip − discount.
    var net: Decimal { (tax ?? 0) + (serviceCharge ?? 0) + (tip ?? 0) - (discount ?? 0) }
}

/// The receipt as the result screen edits it.
struct ReceiptDraft: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// `analyze-receipt` answered.
        case server
        /// The server failed: the total Apple Vision found on the phone.
        case onDevice
        /// Nothing recognised: the user types it.
        case manual
    }

    var merchant: String
    /// The printed date when it is plausible (not in the future, not
    /// older than a year), else nil → today.
    var purchaseDate: Date?
    var currency: Currency
    var items: [ReceiptDraftItem]
    var extras: ReceiptExtras
    /// The amount paid, in `currency`.
    var total: Decimal
    var source: Source
    var receiptScanId: String?
    var suggestedAccountId: String?
    /// The server's overall category and why (`category_source`).
    var serverCategoryId: String?
    var serverCategorySource: String?

    /// Sum of the items.
    var itemsTotal: Decimal { items.reduce(0) { $0 + $1.amount } }

    /// total − items − extras, rounded to the currency's minor unit; 0
    /// when it adds up. Meaningless without items.
    var mismatch: Decimal {
        ReceiptMoney.rounded(total - itemsTotal - extras.net, currency: currency)
    }

    /// The items (and extras) add up to the total, to the minor unit.
    var isBalanced: Bool { items.isEmpty || mismatch == 0 }

    // MARK: - Building

    /// The result screen's draft from the server's answer. Item categories
    /// the user doesn't have (deleted, another user's) are dropped.
    static func make(
        from response: AnalyzeReceiptResponse,
        fallbackCurrency: Currency,
        knownCategoryIds: Set<String>,
        now: Date = Date()
    ) -> ReceiptDraft? {
        guard let analysis = response.analysis else { return nil }
        let currency = analysis.currency.flatMap { Currency(code: $0) } ?? fallbackCurrency
        func money(_ value: Double?) -> Decimal? {
            guard let decimal = ReceiptMoney.decimal(value) else { return nil }
            let rounded = ReceiptMoney.rounded(abs(decimal), currency: currency)
            return rounded > 0 ? rounded : nil
        }

        let items: [ReceiptDraftItem] = (analysis.items ?? []).compactMap { line in
            let qty = ReceiptMoney.decimal(line.qty).flatMap { $0 > 0 ? $0 : nil }
            let unit = money(line.unitPrice)
            let amount = money(line.amount) ?? {
                guard let qty, let unit else { return nil }
                return ReceiptMoney.rounded(qty * unit, currency: currency)
            }()
            guard let amount else { return nil }
            let category = line.categoryId.flatMap { knownCategoryIds.contains($0) ? $0 : nil }
            return ReceiptDraftItem(name: line.name, qty: qty, unitPrice: unit, amount: amount, categoryId: category)
        }

        let total = money(analysis.totalAmountExact) ?? money(analysis.totalAmount) ?? 0
        let serverCategory = (response.suggestedCategoryId ?? analysis.suggestedCategoryId ?? analysis.categoryId)
            .flatMap { knownCategoryIds.contains($0) ? $0 : nil }
        return ReceiptDraft(
            merchant: analysis.merchantName ?? "",
            purchaseDate: plausibleDate(analysis.purchaseDate, now: now),
            currency: currency,
            items: items,
            extras: ReceiptExtras(
                tax: money(analysis.tax),
                serviceCharge: money(analysis.serviceCharge),
                discount: money(analysis.discount),
                tip: money(analysis.tip)
            ),
            total: total,
            source: .server,
            receiptScanId: response.receiptScanId ?? analysis.receiptScanId,
            suggestedAccountId: response.suggestedAccountId ?? analysis.suggestedAccountId,
            serverCategoryId: serverCategory,
            serverCategorySource: response.categorySource
        )
    }

    /// The server failed: the phone's own total (or nothing — typed by hand).
    static func onDevice(total: ReceiptOnDeviceTotal?, currency: Currency) -> ReceiptDraft {
        ReceiptDraft(
            merchant: "",
            purchaseDate: nil,
            currency: currency,
            items: [],
            extras: ReceiptExtras(),
            total: total.map { ReceiptMoney.rounded($0.amount, currency: currency) } ?? 0,
            source: total == nil ? .manual : .onDevice
        )
    }

    /// `yyyy-MM-dd` when it is within the last year and not in the future.
    static func plausibleDate(_ text: String?, now: Date) -> Date? {
        guard let text, let date = AppDateFormatters.isoDate.date(from: String(text.prefix(10))) else { return nil }
        let age = now.timeIntervalSince(date)
        guard age > -24 * 3600, age < 366 * 24 * 3600 else { return nil }
        return date
    }
}
