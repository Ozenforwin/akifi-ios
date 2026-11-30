import Foundation

/// Which category a receipt goes under, and how it splits.
enum ReceiptCategoryRules {
    /// The category with the largest share of the items' money; a tie goes
    /// to the one met first. Items without a category don't count.
    static func dominantCategory(_ items: [ReceiptDraftItem]) -> String? {
        var sums: [String: Decimal] = [:]
        var order: [String] = []
        for item in items {
            guard let id = item.categoryId, item.amount > 0 else { continue }
            if sums[id] == nil { order.append(id) }
            sums[id, default: 0] += item.amount
        }
        var best: String?
        var bestSum: Decimal = 0
        for id in order where (sums[id] ?? 0) > bestSum {
            best = id
            bestSum = sums[id] ?? 0
        }
        return best
    }

    /// «Авто» for the whole receipt: what the user asked for before at this
    /// merchant (server `merchant` / `requested`), else the items' dominant
    /// category, else the server's pick unless it is only its «Другое»
    /// fallback.
    static func autoCategory(items: [ReceiptDraftItem], serverCategoryId: String?, serverSource: String?) -> String? {
        if let serverCategoryId, serverSource == "merchant" || serverSource == "requested" {
            return serverCategoryId
        }
        if let dominant = dominantCategory(items) { return dominant }
        return serverSource == "fallback" ? nil : serverCategoryId
    }

    /// An item's category on its own operation: its own, else the overall one.
    static func effectiveCategory(of item: ReceiptDraftItem, overall: String?) -> String? {
        item.categoryId ?? overall
    }

    /// How many different categories the items use (an item without one
    /// counts as the overall category). «Разделить» is offered from 2.
    static func distinctCategoryCount(_ items: [ReceiptDraftItem], overall: String?) -> Int {
        Set(items.filter { $0.amount > 0 }.compactMap { effectiveCategory(of: $0, overall: overall) }).count
    }
}

/// One operation of a receipt split by category.
struct ReceiptSplitPiece: Equatable, Sendable {
    let categoryId: String?
    /// In the receipt's currency; the pieces sum to the total exactly.
    let amount: Decimal
    /// What the piece's own items add up to (before the extras).
    let itemsAmount: Decimal
    /// Indexes into the draft's items.
    let itemIndexes: [Int]
}

/// Splits a receipt into one operation per category. Tax, service charge,
/// tip and discount — and any rounding — are spread in proportion to each
/// category's items: the TOTAL is allocated by the items' weights with the
/// largest-remainder method, so the pieces add up to the total exactly, in
/// minor units (VND: whole dong, RUB: kopecks).
enum ReceiptSplitPlanner {
    /// `total` divided in proportion to `weights`, each part rounded to
    /// `scale` fraction digits, the parts summing to `total` (rounded to
    /// `scale`) exactly. Leftover minor units go to the largest remainders
    /// (ties: the bigger weight, then the earlier part). Nil when no
    /// weight is positive.
    static func allocate(_ total: Decimal, weights: [Decimal], scale: Int) -> [Decimal]? {
        let positive = weights.map { max($0, 0) }
        let weightSum = positive.reduce(0, +)
        guard weightSum > 0 else { return nil }

        let unit = pow(Decimal(10), scale)
        let totalUnits = MoneyRounding.rounded(abs(total) * unit, scale: 0)
        var floors: [Decimal] = []
        var remainders: [(index: Int, fraction: Decimal, weight: Decimal)] = []
        for (index, weight) in positive.enumerated() {
            let exact = totalUnits * weight / weightSum
            var source = exact
            var floored = Decimal()
            NSDecimalRound(&floored, &source, 0, .down)
            floors.append(floored)
            remainders.append((index, exact - floored, weight))
        }
        var left = totalUnits - floors.reduce(0, +)
        let order = remainders.sorted {
            if $0.fraction != $1.fraction { return $0.fraction > $1.fraction }
            if $0.weight != $1.weight { return $0.weight > $1.weight }
            return $0.index < $1.index
        }
        var cursor = 0
        while left > 0, !order.isEmpty {
            floors[order[cursor % order.count].index] += 1
            left -= 1
            cursor += 1
        }
        let sign: Decimal = total < 0 ? -1 : 1
        return floors.map { sign * $0 / unit }
    }

    /// The receipt's pieces, biggest first. Items without a category join
    /// the overall one (`overallCategoryId`, may be nil).
    static func plan(
        items: [ReceiptDraftItem],
        overallCategoryId: String?,
        total: Decimal,
        currency: Currency
    ) -> [ReceiptSplitPiece] {
        var groups: [(category: String?, indexes: [Int], sum: Decimal)] = []
        for (index, item) in items.enumerated() where item.amount > 0 {
            let category = ReceiptCategoryRules.effectiveCategory(of: item, overall: overallCategoryId)
            if let at = groups.firstIndex(where: { $0.category == category }) {
                groups[at].indexes.append(index)
                groups[at].sum += item.amount
            } else {
                groups.append((category, [index], item.amount))
            }
        }
        guard let amounts = allocate(total, weights: groups.map(\.sum), scale: ReceiptMoney.scale(for: currency)) else {
            return []
        }
        let pieces = zip(groups, amounts).map { group, amount in
            ReceiptSplitPiece(categoryId: group.category, amount: amount, itemsAmount: group.sum, itemIndexes: group.indexes)
        }
        // Stable: equal pieces keep the receipt's order.
        return pieces.enumerated()
            .sorted { $0.element.amount != $1.element.amount ? $0.element.amount > $1.element.amount : $0.offset < $1.offset }
            .map(\.element)
    }
}

/// One operation to write for a receipt, in both currencies.
struct ReceiptPlannedOperation: Equatable, Sendable {
    let categoryId: String?
    /// In the receipt's currency.
    let receiptAmount: Decimal
    /// ADR-001: in the ACCOUNT's currency (`amount_native`).
    let nativeAmount: Decimal
    /// Set when the receipt's currency differs from the account's.
    let foreignAmount: Decimal?
    let foreignCurrency: String?
    let fxRate: Decimal?
    let itemIndexes: [Int]
}

/// The operations «Сохранить» writes: one, or one per category.
enum ReceiptSavePlanner {
    struct EmptyAmountError: Error, Equatable {}

    /// The total goes through the full form's conversion
    /// (`TransactionFormView.entryAmounts`: real, fresh rates only, a
    /// missing rate throws), so a VND receipt on a RUB account converts
    /// exactly as a typed expense does. Split pieces then share that native
    /// total by the same largest-remainder rule — their `amount_native`
    /// values add up to what the single operation would have stored.
    static func operations(
        draft: ReceiptDraft,
        overallCategoryId: String?,
        split: Bool,
        accountCurrency: String,
        rates: [String: Double]
    ) throws -> [ReceiptPlannedOperation] {
        let total = ReceiptMoney.rounded(draft.total, currency: draft.currency)
        guard total > 0 else { throw EmptyAmountError() }
        let entry = try TransactionFormView.entryAmounts(
            amount: total,
            entryCurrency: draft.currency.code,
            accountCurrency: accountCurrency,
            rates: rates
        )
        let isForeign = entry.foreignCurrency != nil

        let pieces: [ReceiptSplitPiece]
        if split {
            pieces = ReceiptSplitPlanner.plan(items: draft.items, overallCategoryId: overallCategoryId, total: total, currency: draft.currency)
        } else {
            pieces = []
        }
        guard pieces.count > 1 else {
            return [ReceiptPlannedOperation(
                categoryId: overallCategoryId,
                receiptAmount: total,
                nativeAmount: entry.native,
                foreignAmount: entry.foreignAmount,
                foreignCurrency: entry.foreignCurrency,
                fxRate: entry.fxRate,
                itemIndexes: Array(draft.items.indices)
            )]
        }

        let natives: [Decimal]
        if isForeign {
            natives = ReceiptSplitPlanner.allocate(
                entry.native,
                weights: pieces.map(\.amount),
                scale: MoneyRounding.storageScale(forCurrency: accountCurrency)
            ) ?? pieces.map(\.amount)
        } else {
            natives = pieces.map(\.amount)
        }
        return zip(pieces, natives).map { piece, native in
            ReceiptPlannedOperation(
                categoryId: piece.categoryId,
                receiptAmount: piece.amount,
                nativeAmount: native,
                foreignAmount: isForeign ? piece.amount : nil,
                foreignCurrency: isForeign ? entry.foreignCurrency : nil,
                fxRate: isForeign && piece.amount != 0 ? native / piece.amount : nil,
                itemIndexes: piece.itemIndexes
            )
        }
    }

    /// The operation's date as the forms write it: the receipt's day at
    /// the current time when it is today, else that day at noon (a
    /// date-only row would sort at midnight).
    static func writeDate(
        day: Date,
        now: Date = Date(),
        calendar: Calendar = AppDateFormatters.localCalendar,
        timeZone: TimeZone = .current
    ) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return TransactionFormDates.string(from: now, timeZone: timeZone)
        }
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = 12
        components.minute = 0
        return TransactionFormDates.string(from: calendar.date(from: components) ?? day, timeZone: timeZone)
    }

    /// `finalize-receipt` (link mode) for what was saved: the edited items,
    /// the extras, and for a split receipt which items went to which
    /// operation.
    static func finalizeRequest(
        receiptScanId: String,
        draft: ReceiptDraft,
        operations: [ReceiptPlannedOperation],
        transactionIds: [String],
        accountId: String?,
        overallCategoryId: String?,
        day: Date
    ) -> FinalizeReceiptRequest {
        let merchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let split: [FinalizeReceiptRequest.Piece]? = operations.count > 1
            ? zip(operations, transactionIds).map { operation, id in
                FinalizeReceiptRequest.Piece(
                    transaction_id: id,
                    category_id: operation.categoryId,
                    amount: operation.receiptAmount,
                    item_indexes: operation.itemIndexes
                )
            }
            : nil
        return FinalizeReceiptRequest(
            receipt_scan_id: receiptScanId,
            transaction_ids: transactionIds,
            account_id: accountId,
            category_id: overallCategoryId,
            transaction_date: AppDateFormatters.isoDate.string(from: day),
            merchant_name: merchant.isEmpty ? nil : merchant,
            currency: draft.currency.code,
            total_amount: draft.total,
            tax: draft.extras.tax,
            service_charge: draft.extras.serviceCharge,
            discount: draft.extras.discount,
            tip: draft.extras.tip,
            items: draft.items.map {
                FinalizeReceiptRequest.Item(name: $0.name, qty: $0.qty, unit_price: $0.unitPrice, amount: $0.amount, category_id: $0.categoryId)
            },
            split: split
        )
    }
}
