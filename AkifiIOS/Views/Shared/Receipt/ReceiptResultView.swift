import SwiftUI
import UIKit

/// The recognised receipt, editable: header (photo, merchant, date,
/// currency), the items with a category each, the extras, whether it adds
/// up, the account, the overall category and the total. Saves one
/// operation, or one per category («Разделить по категориям»).
struct ReceiptResultView: View {
    @Bindable var model: ReceiptScanViewModel
    let onSaved: () async -> Void

    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var totalText = ""
    @State private var editingItem: ReceiptItemEditorRequest?
    @State private var showSplitPreview = false
    /// Where the photo is (global), so the items fly out of it.
    @State private var photoCenter: CGPoint?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var categories: [Category] { dataStore.displayCategories.filter { $0.type == .expense } }

    var body: some View {
        if let draft = model.draft {
            List {
                header(draft)
                if draft.source != .server { recognitionNote(draft) }
                totalSection(draft)
                itemsSection(draft)
                if !draft.extras.isEmpty { extrasSection(draft) }
                accountSection
                categorySection(draft)
                if typeSize.isAccessibilitySize, model.splitPieces.count >= 2 {
                    Section { splitButton }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .akifiSafeAreaBar(edge: .bottom, hardEdge: model.splitPieces.count >= 2 && !typeSize.isAccessibilitySize) { saveBar(draft) }
            .sheet(item: $editingItem) { request in
                ReceiptItemEditor(request: request, currency: draft.currency, categories: categories) { item in
                    model.upsert(item)
                }
            }
            .sheet(isPresented: $showSplitPreview) {
                ReceiptSplitPreview(model: model, categories: categories) {
                    showSplitPreview = false
                    Task {
                        if await model.save(split: true, dataStore: dataStore, currencyManager: appViewModel.currencyManager) {
                            await onSaved()
                        }
                    }
                }
            }
            .onAppear {
                if totalText.isEmpty, draft.total > 0 { totalText = ReceiptMoney.fieldText(draft.total) }
                #if DEBUG
                if model.harnessShowsSplitPreview {
                    Task {
                        try? await Task.sleep(for: .seconds(0.6))
                        showSplitPreview = true
                    }
                }
                #endif
                if model.playsItemsFlyIn {
                    // Rows scrolled to later just appear.
                    let landing = 0.7 + Double(min(draft.items.count, 12)) * 0.06
                    Task {
                        try? await Task.sleep(for: .seconds(landing))
                        model.playsItemsFlyIn = false
                    }
                }
            }
        }
    }

    // MARK: Header

    private func header(_ draft: ReceiptDraft) -> some View {
        Section {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            layout {
                if let image = model.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .onGeometryChange(for: CGPoint.self) { proxy in
                            let frame = proxy.frame(in: .global)
                            return CGPoint(x: frame.midX, y: frame.midY)
                        } action: { photoCenter = $0 }
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField(String(localized: "receipt.merchant"), text: merchantBinding)
                        .font(.headline)
                        .textInputAutocapitalization(.words)
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        DatePicker(String(localized: "common.date"), selection: $model.date, in: ...Date(), displayedComponents: .date)
                            .labelsHidden()
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        ActiveCurrencyPicker(selection: currencyBinding)
                    }
                }
            }
            .padding(.vertical, 4)
            // The compact date picker can't shrink: past AX1 it overflowed
            // the row.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private func recognitionNote(_ draft: ReceiptDraft) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.source == .onDevice
                         ? String(localized: "receipt.note.onDevice")
                         : String(localized: "receipt.note.manual"))
                        .font(.subheadline.weight(.semibold))
                    if let error = model.serverError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: draft.source == .onDevice ? "iphone.gen3" : "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: Items

    private func itemsSection(_ draft: ReceiptDraft) -> some View {
        Section {
            ForEach(Array(draft.items.enumerated()), id: \.element.id) { index, item in
                ReceiptItemRow(
                    item: item,
                    currency: draft.currency,
                    categories: categories,
                    overallCategoryId: model.overallCategoryId,
                    onEdit: { editingItem = ReceiptItemEditorRequest(item: item, isNew: false) },
                    onCategory: { model.setCategory($0, forItem: item.id) }
                )
                .modifier(ReceiptFlyIn(
                    index: index,
                    isActive: model.playsItemsFlyIn,
                    origin: photoCenter,
                    reduceMotion: reduceMotion
                ))
            }
            .onDelete { offsets in
                HapticManager.medium()
                model.deleteItems(at: offsets)
            }
            Button {
                editingItem = ReceiptItemEditorRequest(
                    item: ReceiptDraftItem(name: "", amount: 0, categoryId: nil),
                    isNew: true
                )
            } label: {
                Label(String(localized: "receipt.items.add"), systemImage: "plus")
            }
        } header: {
            Text(draft.items.isEmpty
                 ? String(localized: "receipt.items")
                 : String(localized: "receipt.items.count \(draft.items.count)"))
        }
    }

    private func extrasSection(_ draft: ReceiptDraft) -> some View {
        let rows: [(title: String, amount: Decimal, sign: String, key: WritableKeyPath<ReceiptExtras, Decimal?>)] = [
            (String(localized: "receipt.extras.tax"), draft.extras.tax, "+", \.tax),
            (String(localized: "receipt.extras.service"), draft.extras.serviceCharge, "+", \.serviceCharge),
            (String(localized: "receipt.extras.tip"), draft.extras.tip, "+", \.tip),
            (String(localized: "receipt.extras.discount"), draft.extras.discount, "−", \.discount),
        ].compactMap { row in row.1.map { (row.0, $0, row.2, row.3) } }
        return Section {
            ForEach(rows, id: \.title) { row in
                HStack {
                    Text(row.title)
                    Spacer()
                    Text(row.sign + ReceiptMoney.format(row.amount, currency: draft.currency))
                        .monospacedDigit()
                        .foregroundStyle(row.sign == "−" ? Color.income : .primary)
                }
                .accessibilityElement(children: .combine)
            }
            .onDelete { offsets in
                for index in offsets { model.removeExtra(rows[index].key) }
            }
        }
    }

    /// «Сумма позиций 210 000 ₫ = итог ✓» or «Не сходится на 9 000 ₫».
    @ViewBuilder
    private func checkRow(_ draft: ReceiptDraft) -> some View {
            if draft.isBalanced {
                Label {
                    Text(String(
                        format: String(localized: draft.extras.isEmpty ? "receipt.check.ok" : "receipt.check.okExtras"),
                        ReceiptMoney.format(draft.itemsTotal + draft.extras.net, currency: draft.currency)
                    ))
                } icon: {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.income)
                }
                .font(.subheadline)
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(
                            format: String(localized: "receipt.check.mismatch"),
                            ReceiptMoney.format(abs(draft.mismatch), currency: draft.currency)
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                        Text(String(
                            format: String(localized: "receipt.check.detail"),
                            ReceiptMoney.format(draft.itemsTotal + draft.extras.net, currency: draft.currency),
                            ReceiptMoney.format(draft.total, currency: draft.currency)
                        ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
    }

    // MARK: Account, category, total

    private var accountSection: some View {
        Section {
            Picker(String(localized: "common.account"), selection: $model.selectedAccountId) {
                Text(String(localized: "transaction.noAccount")).tag(nil as String?)
                ForEach(dataStore.accounts) { account in
                    EntityLabel(account).tag(account.id as String?)
                }
            }
        }
    }

    private func categorySection(_ draft: ReceiptDraft) -> some View {
        Section {
            Picker(String(localized: "common.category"), selection: $model.overallCategoryOverride) {
                Text(autoLabel).tag(nil as String?)
                ForEach(categories) { category in
                    EntityLabel(category).tag(category.id as String?)
                }
            }
        } footer: {
            if !draft.items.isEmpty {
                Text(String(localized: "receipt.category.footer"))
            }
        }
    }

    private var autoLabel: String {
        guard let id = model.autoCategoryId, let category = categories.first(where: { $0.id == id }) else {
            return String(localized: "receipt.category.autoNone")
        }
        return String(format: String(localized: "receipt.category.auto"), iconSet.title(category.icon, category.name))
    }

    private func totalSection(_ draft: ReceiptDraft) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", text: $totalText)
                    .keyboardType(.decimalPad)
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                    .onChange(of: totalText) { _, typed in
                        let grouped = CalculatorDisplay.grouped(typed)
                        if grouped != typed { totalText = grouped; return }
                        model.draft?.total = ReceiptMoney.parse(typed) ?? 0
                    }
                    .accessibilityLabel(String(localized: "receipt.total"))
                Text(draft.currency.symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if let hint = conversionHint(draft) {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !draft.items.isEmpty { checkRow(draft) }
        } header: {
            Text(String(localized: "receipt.total"))
        }
    }

    /// «≈ 1 312 ₽ на счёте» when the account keeps another currency.
    private func conversionHint(_ draft: ReceiptDraft) -> String? {
        guard draft.total > 0,
              let account = dataStore.accounts.first(where: { $0.id == model.selectedAccountId }),
              account.currencyCode != draft.currency
        else { return nil }
        let cm = appViewModel.currencyManager
        let converted = TransactionFormView.crossConvert(amount: draft.total, from: draft.currency, to: account.currencyCode, using: cm)
        guard converted != draft.total else { return nil }
        return String(format: String(localized: "receipt.total.converted"), cm.formatInCurrency(converted, currency: account.currencyCode))
    }

    // MARK: Save

    private func saveBar(_ draft: ReceiptDraft) -> some View {
        let pieces = model.splitPieces
        return VStack(spacing: 8) {
            if let error = model.saveError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Task {
                    if await model.save(split: false, dataStore: dataStore, currencyManager: appViewModel.currencyManager) {
                        await onSaved()
                    }
                }
            } label: {
                Group {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Text(String(localized: "receipt.saveTransaction"))
                            .fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.akifiPrimary)
            .disabled(model.isSaving || draft.total <= 0)

            // At accessibility sizes it is a row of the list: two big
            // buttons would cover half the screen.
            if pieces.count >= 2, !typeSize.isAccessibilitySize {
                splitButton
                    .buttonStyle(.akifiSecondary)
            }
        }
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var splitButton: some View {
        Button {
            HapticManager.light()
            showSplitPreview = true
        } label: {
            Text(String(localized: "receipt.split.button \(model.splitPieces.count)"))
                .frame(maxWidth: .infinity)
        }
        .disabled(model.isSaving || (model.draft?.total ?? 0) <= 0)
    }

    // MARK: Bindings

    private var merchantBinding: Binding<String> {
        Binding(get: { model.draft?.merchant ?? "" }, set: { model.draft?.merchant = $0 })
    }

    private var currencyBinding: Binding<Currency> {
        Binding(get: { model.draft?.currency ?? .rub }, set: { model.draft?.currency = $0 })
    }
}

// MARK: - Item row

struct ReceiptItemRow: View {
    let item: ReceiptDraftItem
    let currency: Currency
    let categories: [Category]
    let overallCategoryId: String?
    let onEdit: () -> Void
    let onCategory: (String?) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.iconSet) private var iconSet

    private var category: Category? { categories.first { $0.id == item.categoryId } }

    var body: some View {
        let accessible = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onEdit) {
                let layout = accessible
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                layout {
                    Text(item.name)
                        .lineLimit(3)
                    if !accessible { Spacer(minLength: 8) }
                    Text(ReceiptMoney.format(item.amount, currency: currency))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "receipt.item.editHint"))

            let second = accessible
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 8))
            second {
                if let quantity = item.quantityLine(currency: currency) {
                    Text(quantity)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if !accessible { Spacer(minLength: 0) }
                categoryMenu
            }
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 8, trailing: 16))
    }

    private var categoryMenu: some View {
        Menu {
            Button {
                onCategory(nil)
            } label: {
                if item.categoryId == nil {
                    Label(String(localized: "receipt.item.noCategory"), systemImage: "checkmark")
                } else {
                    Text(String(localized: "receipt.item.noCategory"))
                }
            }
            ForEach(categories) { option in
                Button {
                    HapticManager.selection()
                    onCategory(option.id)
                } label: {
                    if option.id == item.categoryId {
                        Label(iconSet.title(option.icon, option.name), systemImage: "checkmark")
                    } else {
                        EntityLabel(option)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                if let category {
                    EntityIcon(category.icon, hex: category.color, .subheadline)
                    Text(category.name).lineLimit(1)
                } else {
                    Image(systemName: "tag")
                    Text(String(localized: "receipt.item.noCategory")).lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .foregroundStyle(category == nil ? .secondary : .primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
            // 44 pt to tap, a small chip to see: the row lays out 32 pt.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .padding(.vertical, -6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: String(localized: "receipt.item.categoryLabel"), category?.name ?? String(localized: "receipt.item.noCategory")))
    }
}

// MARK: - Fly-in

/// The items fly out of the photo into their rows, one after another.
/// Reduce Motion: they fade in where they are.
struct ReceiptFlyIn: ViewModifier {
    let index: Int
    let isActive: Bool
    let origin: CGPoint?
    let reduceMotion: Bool

    @State private var landed = false
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        let away = isActive && !landed
        content
            .offset(away && !reduceMotion ? startOffset : .zero)
            .scaleEffect(away && !reduceMotion ? 0.35 : 1, anchor: .center)
            .opacity(away ? 0 : 1)
            .zIndex(away ? 1 : 0)
            // Measured OUTSIDE the offset: a frame read inside it moves
            // with the offset it feeds (a layout loop that hung the app).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { newFrame in
                guard !landed, abs(newFrame.midY - frame.midY) > 0.5 || abs(newFrame.midX - frame.midX) > 0.5 else { return }
                frame = newFrame
            }
            .task(id: isActive) {
                guard isActive, !landed else { return }
                // One layout pass first: the row must know where it is.
                try? await Task.sleep(for: .milliseconds(40))
                let delay = 0.05 + Double(min(index, 12)) * 0.06
                withAnimation(reduceMotion
                              ? .easeInOut(duration: 0.25).delay(delay)
                              : .spring(response: 0.55, dampingFraction: 0.8).delay(delay)) {
                    landed = true
                }
            }
    }

    private var startOffset: CGSize {
        guard let origin, frame != .zero else { return CGSize(width: 0, height: -60) }
        return CGSize(width: origin.x - frame.midX, height: origin.y - frame.midY)
    }
}
