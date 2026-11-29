import SwiftUI

/// Which item the editor opens with.
struct ReceiptItemEditorRequest: Identifiable {
    let item: ReceiptDraftItem
    let isNew: Bool
    var id: UUID { item.id }
}

/// One receipt line: name, quantity × price, amount, category.
struct ReceiptItemEditor: View {
    let request: ReceiptItemEditorRequest
    let currency: Currency
    let categories: [Category]
    let onSave: (ReceiptDraftItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var qtyText = ""
    @State private var priceText = ""
    @State private var amountText = ""
    @State private var categoryId: String?
    @FocusState private var focusedName: Bool

    private var amount: Decimal? {
        if let typed = ReceiptMoney.parse(amountText), typed > 0 { return typed }
        guard let qty = ReceiptMoney.parse(qtyText), let price = ReceiptMoney.parse(priceText), qty > 0, price > 0 else { return nil }
        return ReceiptMoney.rounded(qty * price, currency: currency)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (amount ?? 0) > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "receipt.item.name"), text: $name)
                        .focused($focusedName)
                }
                Section {
                    HStack {
                        TextField(String(localized: "receipt.item.qty"), text: $qtyText)
                            .keyboardType(.decimalPad)
                            .frame(maxWidth: 80)
                        Text(verbatim: "×").foregroundStyle(.secondary)
                        TextField(String(localized: "receipt.item.price"), text: $priceText)
                            .keyboardType(.decimalPad)
                            .onChange(of: priceText) { _, typed in
                                let grouped = CalculatorDisplay.grouped(typed)
                                if grouped != typed { priceText = grouped }
                            }
                    }
                    HStack {
                        TextField(placeholderAmount, text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                            .onChange(of: amountText) { _, typed in
                                let grouped = CalculatorDisplay.grouped(typed)
                                if grouped != typed { amountText = grouped }
                            }
                            .accessibilityLabel(String(localized: "common.amount"))
                        Text(currency.symbol).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(String(localized: "common.amount"))
                }
                Section(String(localized: "common.category")) {
                    Picker(String(localized: "common.category"), selection: $categoryId) {
                        Text(String(localized: "receipt.item.noCategory")).tag(nil as String?)
                        ForEach(categories) { category in
                            Text("\(category.icon) \(category.name)").tag(category.id as String?)
                        }
                    }
                }
            }
            .navigationTitle(request.isNew ? String(localized: "receipt.items.add") : String(localized: "receipt.item.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.save")) {
                        guard let amount else { return }
                        var item = request.item
                        item.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        item.qty = ReceiptMoney.parse(qtyText).flatMap { $0 > 0 ? $0 : nil }
                        item.unitPrice = ReceiptMoney.parse(priceText).flatMap { $0 > 0 ? $0 : nil }
                        item.amount = ReceiptMoney.rounded(amount, currency: currency)
                        item.categoryId = categoryId
                        HapticManager.success()
                        onSave(item)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .onAppear {
                let item = request.item
                name = item.name
                qtyText = item.qty.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
                priceText = item.unitPrice.map(ReceiptMoney.fieldText) ?? ""
                amountText = item.amount > 0 ? ReceiptMoney.fieldText(item.amount) : ""
                categoryId = item.categoryId
                if request.isNew { focusedName = true }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The computed qty × price shows as the placeholder.
    private var placeholderAmount: String {
        if amountText.isEmpty, let amount { return ReceiptMoney.fieldText(amount) }
        return "0"
    }
}

// MARK: - Split preview

/// «Разделить по категориям»: the operations it will make, before saving.
struct ReceiptSplitPreview: View {
    let model: ReceiptScanViewModel
    let categories: [Category]
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppViewModel.self) private var appViewModel

    var body: some View {
        NavigationStack {
            if let draft = model.draft {
                let pieces = model.splitPieces
                List {
                    Section {
                        ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                            row(piece, draft: draft)
                        }
                    } footer: {
                        Text(draft.extras.isEmpty
                             ? String(localized: "receipt.split.footer")
                             : String(localized: "receipt.split.footerExtras"))
                    }
                    Section {
                        HStack {
                            Text(String(localized: "receipt.total"))
                            Spacer()
                            Text(ReceiptMoney.format(pieces.reduce(0) { $0 + $1.amount }, currency: draft.currency))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .navigationTitle(String(localized: "receipt.split.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "common.cancel")) { dismiss() }
                    }
                }
                .akifiSafeAreaBar(edge: .bottom) {
                    Button(action: onConfirm) {
                        Text(String(localized: "receipt.split.save \(pieces.count)"))
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.akifiPrimary)
                    .controlSize(.large)
                    .disabled(model.isSaving)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func row(_ piece: ReceiptSplitPiece, draft: ReceiptDraft) -> some View {
        let category = categories.first { $0.id == piece.categoryId }
        let names = piece.itemIndexes.compactMap { draft.items.indices.contains($0) ? draft.items[$0].name : nil }
        return HStack(alignment: .top, spacing: 12) {
            Text(category?.icon ?? "🧾")
                .font(.title3)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(category?.name ?? String(localized: "receipt.item.noCategory"))
                    .font(.body.weight(.medium))
                Text(names.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(ReceiptMoney.format(piece.amount, currency: draft.currency))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                if piece.amount != piece.itemsAmount {
                    Text(String(format: String(localized: "receipt.split.itemsOnly"), ReceiptMoney.format(piece.itemsAmount, currency: draft.currency)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
