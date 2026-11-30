import SwiftUI

/// Sectioned list of the user's assets grouped by category. Swipe-to-
/// delete, tap-to-edit, FAB for new. Can be reached via:
/// - NetWorthDashboardView → "All" or category row
/// - SettingsView → Finance → Активы
struct AssetListView: View {
    @Bindable var viewModel: NetWorthViewModel
    var initialCategory: AssetCategory?

    @Environment(AppViewModel.self) private var appViewModel
    @State private var showForm = false
    @State private var editingAsset: Asset?
    /// Asked before deleting (a full swipe used to delete at once).
    @State private var pendingDelete: Asset?
    @State private var deleteError: String?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    init(viewModel: NetWorthViewModel, initialCategory: AssetCategory? = nil) {
        self.viewModel = viewModel
        self.initialCategory = initialCategory
    }

    var body: some View {
        List {
            if AkifiLoadState.showsSkeleton(hasLoaded: viewModel.hasLoaded, hasData: !viewModel.assets.isEmpty) {
                // Opened before the first load came back: not the empty state.
                Section {
                    ForEach(0..<3, id: \.self) { _ in
                        AkifiSkeletonRows(count: 1)
                    }
                }
            } else if viewModel.assets.isEmpty {
                emptyState
            } else {
                ForEach(groupedSections, id: \.0) { category, items in
                    Section(category.localizedTitle) {
                        ForEach(items) { asset in
                            // A button, not a tap gesture: VoiceOver and
                            // the row highlight know it opens the asset.
                            Button {
                                editingAsset = asset
                            } label: {
                                assetRow(asset)
                            }
                            .foregroundStyle(.primary)
                            // No full swipe: deleting money data asks first.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDelete = asset
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(String(localized: "netWorth.assets.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "netWorth.assets.add"))
            }
        }
        .confirmationDialog(
            String(localized: "netWorth.assets.delete.title"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { asset in
            Button(String(localized: "common.delete"), role: .destructive) {
                Task { await delete(asset) }
            }
        } message: { asset in
            Text(String(localized: "netWorth.assets.delete.message \(asset.name)"))
        }
        .errorAlert($deleteError)
        .sheet(isPresented: $showForm) {
            AssetFormView(
                initialCategory: initialCategory,
                onSave: { input in
                    try await viewModel.createAsset(input, dataStore: dataStore, currencyManager: cm)
                }
            )
        }
        .sheet(item: $editingAsset) { asset in
            AssetFormView(
                editingAsset: asset,
                onSave: { _ in /* unused for edit */ },
                onUpdate: { id, input in
                    try await viewModel.updateAsset(id: id, input, dataStore: dataStore, currencyManager: cm)
                }
            )
        }
    }

    private func delete(_ asset: Asset) async {
        do {
            try await viewModel.deleteAsset(id: asset.id, dataStore: dataStore, currencyManager: cm)
            HapticManager.medium()
        } catch {
            HapticManager.error()
            deleteError = error.localizedDescription
        }
    }

    // MARK: - Rows & Sections

    @ViewBuilder
    private func assetRow(_ asset: Asset) -> some View {
        HStack(spacing: 12) {
            Image(systemName: asset.icon ?? asset.category.symbol)
                .font(.footnote.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color(hex: asset.color ?? asset.category.defaultHex))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(asset.name)
                    .font(.subheadline.weight(.medium))
                if let notes = asset.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(formatLocal(asset.currentValue, currency: asset.currency))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(asset.currency.uppercased())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            title: String(localized: "netWorth.assets.empty.title"),
            systemImage: "building.2.fill",
            description: String(localized: "netWorth.assets.empty.subtitle"),
            actionTitle: String(localized: "netWorth.assets.add")
        ) {
            showForm = true
        }
        .listRowBackground(Color.clear)
    }

    private var groupedSections: [(AssetCategory, [Asset])] {
        let grouped = Dictionary(grouping: viewModel.assets, by: \.category)
        // Stable, eye-pleasing order roughly matching enum definition order.
        let order: [AssetCategory] = [
            .realEstate, .vehicle, .investment, .crypto, .cash, .collectible, .other
        ]
        return order.compactMap { cat in
            guard let items = grouped[cat], !items.isEmpty else { return nil }
            return (cat, items)
        }
    }

    /// Show the amount in the asset's native currency for per-row display
    /// (so the user always sees what they actually entered). Dashboard
    /// sums convert to base currency separately.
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
