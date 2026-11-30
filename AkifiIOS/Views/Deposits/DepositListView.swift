import SwiftUI

/// Top-level deposits screen. Sectioned by status (Active / Matured /
/// Closed). Tap → detail, swipe for delete or early-close actions.
///
/// Entry points: Home shortcut, Settings → Finance → Вклады.
struct DepositListView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = DepositsViewModel()
    @State private var showForm = false
    @State private var pendingClose: Deposit?
    @State private var pendingDelete: Deposit?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    private var activeDeposits: [Deposit] { viewModel.deposits.filter { $0.status == .active } }
    private var maturedDeposits: [Deposit] { viewModel.deposits.filter { $0.status == .matured } }
    private var closedDeposits: [Deposit] { viewModel.deposits.filter { $0.status == .closedEarly } }

    var body: some View {
        // First load: the deposits arrive before their contributions (a
        // row would read 0 ₽), so the whole list waits for both — rows in
        // its shape, not «нет вкладов» or a spinner.
        let isSkeleton = !viewModel.hasLoaded
        List {
            if isSkeleton {
                Section(String(localized: "deposit.section.active")) {
                    ForEach(0..<3, id: \.self) { _ in
                        AkifiSkeletonRows(count: 1)
                    }
                }
            } else if viewModel.deposits.isEmpty {
                Section {
                    emptyState
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            if !isSkeleton, !activeDeposits.isEmpty {
                Section(String(localized: "deposit.section.active")) {
                    ForEach(activeDeposits) { deposit in
                        rowLink(for: deposit)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    pendingClose = deposit
                                } label: {
                                    Label(String(localized: "deposit.closeEarly"), systemImage: "xmark.seal.fill")
                                }
                                .tint(.orange)
                                .disabled(viewModel.isClosing(deposit))
                                Button(role: .destructive) {
                                    pendingDelete = deposit
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                    }
                }
            }

            if !isSkeleton, !maturedDeposits.isEmpty {
                Section(String(localized: "deposit.section.matured")) {
                    ForEach(maturedDeposits) { deposit in
                        rowLink(for: deposit)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDelete = deposit
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                    }
                }
            }

            if !isSkeleton, !closedDeposits.isEmpty {
                Section(String(localized: "deposit.section.closed")) {
                    ForEach(closedDeposits) { deposit in
                        rowLink(for: deposit)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDelete = deposit
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "deposit.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "deposit.form.title"))
            }
        }
        .task {
            await viewModel.load(dataStore: dataStore)
        }
        .refreshable {
            await viewModel.load(dataStore: dataStore)
        }
        .sheet(isPresented: $showForm) {
            DepositFormView(viewModel: viewModel)
        }
        .alert(
            String(localized: "deposit.closeEarly.confirmTitle"),
            isPresented: .init(
                get: { pendingClose != nil },
                set: { if !$0 { pendingClose = nil } }
            )
        ) {
            Button(String(localized: "common.cancel"), role: .cancel) { pendingClose = nil }
            Button(String(localized: "deposit.closeEarly"), role: .destructive) {
                if let d = pendingClose {
                    Task { await closeEarly(d) }
                }
                pendingClose = nil
            }
        } message: {
            Text(String(localized: "deposit.closeEarly.confirmMessage"))
        }
        .alert(
            String(localized: "deposit.delete.confirmTitle"),
            isPresented: .init(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button(String(localized: "common.cancel"), role: .cancel) { pendingDelete = nil }
            Button(String(localized: "common.delete"), role: .destructive) {
                if let d = pendingDelete {
                    Task { await viewModel.delete(d, dataStore: dataStore, covers: appViewModel.accountCovers) }
                }
                pendingDelete = nil
            }
        } message: {
            Text(String(localized: "deposit.delete.confirmMessage"))
        }
        // Load / auto-maturity / close / delete errors (V1): they were
        // written to `errorMessage` and never shown.
        .errorAlert($viewModel.errorMessage)
    }

    @ViewBuilder
    private func rowLink(for deposit: Deposit) -> some View {
        NavigationLink {
            DepositDetailView(deposit: deposit, viewModel: viewModel)
        } label: {
            row(for: deposit)
        }
    }

    @ViewBuilder
    private func row(for deposit: Deposit) -> some View {
        let account = dataStore.accounts.first(where: { $0.id == deposit.accountId })
        let ccy = account.map { Currency(code: $0.currency.uppercased()) ?? .rub } ?? .rub
        let total = viewModel.liveTotalValue(for: deposit)
        let accrued = viewModel.liveAccruedInterest(for: deposit)
        let days = daysLeft(for: deposit)

        DepositCardView(
            deposit: deposit,
            title: account?.name,
            totalValue: total,
            accrued: accrued,
            currency: ccy,
            daysToMaturity: days
        )
    }

    private var emptyState: some View {
        EmptyStateView(
            title: String(localized: "deposit.empty.title"),
            systemImage: "percent",
            description: String(localized: "deposit.empty.subtitle"),
            actionTitle: String(localized: "deposit.empty.cta")
        ) {
            showForm = true
        }
    }

    private func closeEarly(_ deposit: Deposit) async {
        guard let depositAccount = dataStore.accounts.first(where: { $0.id == deposit.accountId }) else {
            return
        }
        let returnTo = dataStore.accounts.first { $0.id == deposit.returnToAccountId }
            ?? dataStore.accounts.first { $0.id != deposit.accountId }
        guard let returnTo else { return }
        do {
            try await viewModel.closeEarly(
                deposit,
                depositAccount: depositAccount,
                returnTo: returnTo,
                dataStore: dataStore
            )
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func daysLeft(for deposit: Deposit) -> Int? {
        guard let endStr = deposit.endDate,
              let end = DepositsViewModel.parseDate(endStr) else { return nil }
        let cal = InterestCalculator.defaultCalendar
        let today = cal.startOfDay(for: Date())
        return cal.dateComponents([.day], from: today, to: end).day
    }
}
