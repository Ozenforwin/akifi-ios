import SwiftUI

/// Settings screen listing every shared account the user belongs to and
/// a picker for the personal account they usually pay with. Value selected
/// here pre-selects the "Paid from" picker in `TransactionFormView` next
/// time the user creates an expense on that target.
struct PaymentDefaultsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @State private var viewModel = PaymentDefaultsViewModel()

    private var dataStore: DataStore { appViewModel.dataStore }
    private var currentUserId: String { dataStore.profile?.id ?? "" }

    /// All accounts visible to us where at least one transaction was made
    /// by someone other than the current user — i.e. "shared" accounts.
    private var sharedAccounts: [Account] {
        let uid = currentUserId
        return dataStore.accounts.filter { acc in
            acc.userId != uid ||
            dataStore.transactions.contains { $0.accountId == acc.id && $0.userId != uid }
        }
    }

    /// Own personal accounts (excluding the currently-iterated target).
    /// Currency mismatch is no longer a filter — cross-currency sources
    /// are valid now (RPC 10-arg overload handles FX per-leg).
    private func personalSources(for target: Account) -> [Account] {
        dataStore.accounts.filter { acc in
            acc.userId == currentUserId && acc.id != target.id
        }
    }

    var body: some View {
        List {
            Section {
                Text(String(localized: "settings.paymentDefaults.hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            }

            if sharedAccounts.isEmpty {
                Section {
                    // The accounts come from the app's first load; «нет
                    // общих счетов» only once it is in.
                    if appViewModel.isInitialLoadComplete {
                        Text(String(localized: "settings.paymentDefaults.noShared"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        AkifiSkeletonRows(count: 2)
                    }
                }
            } else {
                ForEach(sharedAccounts) { target in
                    Section(header: Text(iconSet.title(target.icon, target.name))) {
                        let sources = personalSources(for: target)
                        if sources.isEmpty {
                            Text(String(localized: "tx.paymentSource.hint.currencyMismatch"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker(
                                String(localized: "tx.paymentSource"),
                                selection: Binding<String?>(
                                    get: { viewModel.defaults[target.id] },
                                    set: { newValue in
                                        Task { await viewModel.setDefault(accountId: target.id, sourceId: newValue) }
                                    }
                                )
                            ) {
                                Text(String(localized: "tx.paymentSource.none")).tag(nil as String?)
                                ForEach(sources) { src in
                                    EntityLabel(src).tag(src.id as String?)
                                }
                            }
                            // The stored choice isn't known yet: not «Без
                            // источника», and nothing to pick against.
                            .akifiSkeleton(!viewModel.hasLoaded)
                        }
                    }
                }
            }

            if let err = viewModel.errorMessage {
                Section {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.paymentDefaults"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load()
        }
    }
}
