import Foundation

/// What an operation's form shows of the receipt it was made from.
struct ReceiptSavedItems: Equatable, Sendable {
    let merchant: String?
    let currencyCode: String?
    /// The operation's own items: all of them, or a split piece's share.
    let items: [ReceiptLineItem]
    /// How many operations the receipt was split into (1 = not split).
    let pieceCount: Int
}

extension ReceiptScanRecord {
    /// The items the user saved (`analysis.final`), else the model's; for
    /// a piece of a split receipt only that piece's items.
    func savedItems(forTransaction transactionId: String) -> ReceiptSavedItems {
        let id = transactionId.lowercased()
        let final = analysis?.final
        let all = final?.items ?? analysis?.items ?? []
        let split = final?.split ?? []
        var items = all
        if split.count > 1, let piece = split.first(where: { $0.transactionId.lowercased() == id }) {
            items = piece.itemIndexes.compactMap { all.indices.contains($0) ? all[$0] : nil }
        }
        return ReceiptSavedItems(
            merchant: merchantName,
            currencyCode: final?.currency ?? currency,
            items: items,
            pieceCount: max(1, split.count)
        )
    }
}
