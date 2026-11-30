import SwiftUI

/// «Чек · N позиций» in an operation's form: the items of the receipt the
/// operation was saved from (for a piece of a split receipt, that piece's
/// items). Nothing at all when the operation has no receipt.
struct ReceiptItemsSection: View {
    let transactionId: String
    /// The operation's currency when the receipt doesn't say.
    let fallbackCurrency: Currency
    /// A card of its own (the one-screen operation form) instead of a
    /// `Form` section.
    var inCard = false

    @State private var saved: ReceiptSavedItems?

    var body: some View {
        Group {
            if let saved, !saved.items.isEmpty, inCard {
                card(saved)
            } else if let saved, !saved.items.isEmpty {
                let currency = saved.currencyCode.flatMap { Currency(code: $0) } ?? fallbackCurrency
                Section {
                    ForEach(Array(saved.items.enumerated()), id: \.offset) { _, item in
                        itemRow(item, currency: currency)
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

    private func itemRow(_ item: ReceiptLineItem, currency: Currency) -> some View {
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

    private func card(_ saved: ReceiptSavedItems) -> some View {
        let currency = saved.currencyCode.flatMap { Currency(code: $0) } ?? fallbackCurrency
        return VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "receipt.section.title \(saved.items.count)"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(saved.items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider() }
                itemRow(item, currency: currency)
            }
            if saved.pieceCount > 1 {
                Text(String(localized: "receipt.section.splitFooter \(saved.pieceCount)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .padding(.horizontal, 16)
    }

    private func quantityLine(qty: Double, unit: Double?, amount: Double?, currency: Currency) -> String {
        let qtyDecimal = ReceiptMoney.decimal(qty) ?? 1
        let unitDecimal = ReceiptMoney.decimal(unit)
            ?? ReceiptMoney.decimal(amount).map { $0 / qtyDecimal }
            ?? 0
        return "\(NSDecimalNumber(decimal: qtyDecimal).stringValue) × \(ReceiptMoney.format(unitDecimal, currency: currency))"
    }
}
