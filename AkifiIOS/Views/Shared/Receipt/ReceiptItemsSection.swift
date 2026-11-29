import SwiftUI

/// «Чек · N позиций» in an operation's form: the items of the receipt the
/// operation was saved from (for a piece of a split receipt, that piece's
/// items). Nothing at all when the operation has no receipt.
struct ReceiptItemsSection: View {
    let transactionId: String
    /// The operation's currency when the receipt doesn't say.
    let fallbackCurrency: Currency

    @State private var saved: ReceiptSavedItems?

    var body: some View {
        Group {
            if let saved, !saved.items.isEmpty {
                let currency = saved.currencyCode.flatMap { Currency(code: $0) } ?? fallbackCurrency
                Section {
                    ForEach(Array(saved.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                if let qty = item.qty, qty != 1, qty > 0 {
                                    Text(quantityLine(qty: qty, unit: item.unitPrice, amount: item.amount, currency: currency))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            Spacer(minLength: 8)
                            if let amount = ReceiptMoney.decimal(item.amount) {
                                Text(ReceiptMoney.format(amount, currency: currency))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(String(localized: "receipt.section.title \(saved.items.count)"))
                } footer: {
                    if saved.pieceCount > 1 {
                        Text(String(localized: "receipt.section.splitFooter \(saved.pieceCount)"))
                    }
                }
            } else {
                // An empty Group never appears, and its `.task` never runs:
                // a zero-height row carries the load.
                Color.clear
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
                    .environment(\.defaultMinListRowHeight, 0)
            }
        }
        .task(id: transactionId) {
            saved = try? await ReceiptScanRepository().scan(forTransaction: transactionId)?
                .savedItems(forTransaction: transactionId)
        }
    }

    private func quantityLine(qty: Double, unit: Double?, amount: Double?, currency: Currency) -> String {
        let qtyDecimal = ReceiptMoney.decimal(qty) ?? 1
        let unitDecimal = ReceiptMoney.decimal(unit)
            ?? ReceiptMoney.decimal(amount).map { $0 / qtyDecimal }
            ?? 0
        return "\(NSDecimalNumber(decimal: qtyDecimal).stringValue) × \(ReceiptMoney.format(unitDecimal, currency: currency))"
    }
}
