import SwiftUI

/// Sectioned list of the user's liabilities grouped by category. Same
/// interaction model as AssetListView (swipe-to-delete, tap-to-edit, +
/// toolbar button).
struct LiabilityListView: View {
    @Bindable var viewModel: NetWorthViewModel
    var initialCategory: LiabilityCategory?

    @Environment(AppViewModel.self) private var appViewModel
    @State private var showForm = false
    @State private var editingLiability: Liability?
    @State private var deleteError: String?
    /// Asked before deleting (a full swipe used to delete at once).
    @State private var pendingDelete: Liability?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    init(viewModel: NetWorthViewModel, initialCategory: LiabilityCategory? = nil) {
        self.viewModel = viewModel
        self.initialCategory = initialCategory
    }

    var body: some View {
        List {
            if AkifiLoadState.showsSkeleton(hasLoaded: viewModel.hasLoaded, hasData: !viewModel.liabilities.isEmpty) {
                // Opened before the first load came back: not the empty state.
                Section {
                    ForEach(0..<3, id: \.self) { _ in
                        AkifiSkeletonRows(count: 1)
                    }
                }
            } else if viewModel.liabilities.isEmpty {
                emptyState
            } else {
                ForEach(groupedSections, id: \.0) { category, items in
                    Section(category.localizedTitle) {
                        ForEach(items) { liability in
                            Button {
                                editingLiability = liability
                            } label: {
                                liabilityRow(liability)
                            }
                            .foregroundStyle(.primary)
                            // No full swipe: deleting money data asks first.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDelete = liability
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(String(localized: "netWorth.liabilities.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "netWorth.liabilities.add"))
            }
        }
        .confirmationDialog(
            String(localized: "netWorth.liabilities.delete.title"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { liability in
            Button(String(localized: "common.delete"), role: .destructive) {
                Task { await delete(liability) }
            }
        } message: { liability in
            Text(String(localized: "netWorth.liabilities.delete.message \(liability.name)"))
        }
        .sheet(isPresented: $showForm) {
            LiabilityFormView(
                initialCategory: initialCategory,
                onSave: { input in
                    try await viewModel.createLiability(input, dataStore: dataStore, currencyManager: cm)
                }
            )
        }
        .sheet(item: $editingLiability) { liability in
            LiabilityFormView(
                editingLiability: liability,
                onSave: { _ in /* unused for edit */ },
                onUpdate: { id, input in
                    try await viewModel.updateLiability(id: id, input, dataStore: dataStore, currencyManager: cm)
                }
            )
        }
        .errorAlert($deleteError)
    }

    private func delete(_ liability: Liability) async {
        do {
            try await viewModel.deleteLiability(id: liability.id, dataStore: dataStore, currencyManager: cm)
            HapticManager.medium()
        } catch {
            HapticManager.error()
            deleteError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func liabilityRow(_ liability: Liability) -> some View {
        HStack(spacing: 12) {
            Image(systemName: liability.icon ?? liability.category.symbol)
                .font(.footnote.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color(hex: liability.color ?? liability.category.defaultHex))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(liability.name)
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 4) {
                    if let rate = liability.interestRate, rate > 0 {
                        Text(String(format: "%.2f%%", rate))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let rate = liability.interestRate, rate > 0,
                       let monthly = liability.monthlyPayment, monthly > 0 {
                        Text("·").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if let monthly = liability.monthlyPayment, monthly > 0 {
                        Text("\(formatLocal(monthly, currency: liability.currency))/\(String(localized: "liability.perMonth"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("-\(formatLocal(liability.currentBalance, currency: liability.currency))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.expense)
                Text(liability.currency.uppercased())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            title: String(localized: "netWorth.liabilities.empty.title"),
            systemImage: "creditcard.fill",
            description: String(localized: "netWorth.liabilities.empty.subtitle"),
            actionTitle: String(localized: "netWorth.liabilities.add")
        ) {
            showForm = true
        }
        .listRowBackground(Color.clear)
    }

    private var groupedSections: [(LiabilityCategory, [Liability])] {
        let grouped = Dictionary(grouping: viewModel.liabilities, by: \.category)
        let order: [LiabilityCategory] = [
            .mortgage, .loan, .creditCard, .personalDebt, .other
        ]
        return order.compactMap { cat in
            guard let items = grouped[cat], !items.isEmpty else { return nil }
            return (cat, items)
        }
    }

    private func formatLocal(_ amount: Int64, currency: String) -> String {
        let code = Currency(code: currency.uppercased()) ?? .rub
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = code.decimals
        formatter.minimumFractionDigits = code.decimals
        let value = amount.displayAmount
        let str = formatter.string(from: value as NSDecimalNumber) ?? "0"
        return "\(str) \(code.symbol)"
    }
}
