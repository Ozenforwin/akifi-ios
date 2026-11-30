import SwiftUI

struct AnalyticsTabView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var showAddTransaction = false

    /// Period / account filters plus every panel's memoized derivation.
    /// Bound to the store at the top of `body`, so it is usable from the
    /// first frame (see `AnalyticsTabState`).
    @State private var tabState = AnalyticsTabState()

    private var dataStore: DataStore { appViewModel.dataStore }

    var body: some View {
        let state = tabState.bind(dataStore)
        // The session's first load runs with nothing in memory (Home's
        // rule): the panels are placeholders, not the new-user demo —
        // «add your first operation» read as real to a returning user
        // (device feedback 2026-11-29).
        let isFirstLoadSkeleton = appViewModel.showsFirstLoadSkeleton
        let isNewUser = state.isDemo && !isFirstLoadSkeleton
        let accountSelected = state.selectedAccount != nil
        NavigationStack {
            ScrollView {
                // Lazy: only on-screen panels compute on first visit;
                // the rest prime as the user scrolls. Every panel has a
                // bounded height so laziness doesn't cause layout jumps.
                LazyVStack(spacing: 12, pinnedViews: [.sectionHeaders]) {
                    Section {
                        panels(state, isNewUser: isNewUser, accountSelected: accountSelected)
                            .akifiSkeleton(isFirstLoadSkeleton)
                    } header: {
                        // The period drives the whole screen, so it is the
                        // first control and stays pinned under the
                        // navigation bar while the panels scroll beneath
                        // it (it sat mid-page and drove only two panels).
                        // A pinned header, not a `safeAreaBar`: on iOS 26
                        // the bar's scroll-edge blur covered the large title.
                        WidgetFilterView(selectedPeriod: Bindable(state).selectedPeriod)
                            .padding(.vertical, 8)
                            .background(Color(.systemGroupedBackground))
                    }
                }
                .padding(.horizontal)
                .padding(.top, 4)
            }
            // The system insets content for the tab bar; this is only the
            // room the floating «+» needs so the last panel can scroll clear.
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
            .background(Color(.systemGroupedBackground))
            .refreshable {
                await appViewModel.dataStore.loadAll()
            }
            .navigationTitle(String(localized: "analytics.title"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // The account scope applies to every panel, so it lives in
                // the navigation bar — reachable and visible at any scroll
                // position (it was a sticky chip row on an opaque bar).
                ToolbarItem(placement: .topBarTrailing) {
                    AnalyticsAccountFilterMenu(
                        accounts: dataStore.accounts,
                        selectedAccountId: Bindable(state).selectedAccountId
                    )
                }
            }
            .sheet(isPresented: $showAddTransaction) {
                TransactionFormView(
                    categories: dataStore.displayCategories,
                    accounts: dataStore.accounts
                ) {
                    await dataStore.loadAll()
                }
            }
        }
    }

    /// The panels, top to bottom.
    @ViewBuilder
    private func panels(_ state: AnalyticsTabState, isNewUser: Bool, accountSelected: Bool) -> some View {
        // 1. Income / expenses / difference of the selected
        //    period, % against its previous same span.
        let summary = state.periodSummary
        let window = state.window
        if isNewUser {
            MonthlySummaryView(summary: summary, window: window)
                .demoBlur(
                    hint: String(localized: "welcome.summaryHint"),
                    buttonTitle: String(localized: "welcome.addTransaction")
                ) { showAddTransaction = true }
        } else {
            MonthlySummaryView(summary: summary, window: window)
                .spotlight(.analyticsChart)
        }

        // 2. Daily Limit Widget — budgets of the account scope.
        //    Hidden for demo-mode users: unlike sibling panels
        //    it has no demoBlur variant, and real zero-ish
        //    numbers next to blurred demo content read as broken.
        let budgets = state.scopedBudgets
        if !isNewUser && !budgets.isEmpty {
            DailyLimitWidgetView(budgets: budgets)
        }

        // 3. Portfolio — a breakdown of all accounts, so it is
        //    hidden while the toolbar scopes the screen to one.
        if !isNewUser && !accountSelected {
            PortfolioChartView()
        }

        // 4. 6-month Trend — fixed window, labelled as such.
        let aggregates = state.monthlyAggregates(months: 6)
        if isNewUser {
            CashflowTrendView(aggregates: aggregates)
                .demoBlur(
                    hint: String(localized: "analytics.trendHint"),
                    buttonTitle: String(localized: "welcome.addTransaction")
                ) { showAddTransaction = true }
        } else {
            CashflowTrendView(aggregates: aggregates)
        }

        // 5. Cashflow Chart — buckets follow the selected
        //    period; memoized in `state`.
        if isNewUser {
            CashflowChartView(state: state)
                .demoBlur(
                    hint: String(localized: "analytics.cashflowHint"),
                    buttonTitle: String(localized: "welcome.addTransaction")
                ) { showAddTransaction = true }
        } else {
            CashflowChartView(state: state)
        }

        // 6. Category Breakdown for the selected period.
        if isNewUser {
            CategoryBreakdownView(state: state)
                .demoBlur(
                    hint: String(localized: "analytics.categoryHint"),
                    buttonTitle: String(localized: "welcome.addTransaction")
                ) { showAddTransaction = true }
        } else {
            CategoryBreakdownView(state: state)

            // «Подробный отчёт» — the Reports screen (filters,
            // transfers, PDF) as the "more" of Analytics.
            detailedReportLink
        }

        // 7. Cash Flow Forecast — parked at the bottom until
        //    the visual polish + content density is improved.
        if !isNewUser {
            CashFlowForecastView(state: state)
        }
    }

    private var detailedReportLink: some View {
        NavigationLink {
            ReportsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                Text(String(localized: "analytics.detailedReport"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .akifiCard(.compact)
    }
}

// MARK: - Account filter

/// Toolbar menu scoping Analytics to one account or all of them. The label
/// names the current scope; the menu is a system inline picker (checkmark
/// on the selected row).
struct AnalyticsAccountFilterMenu: View {
    let accounts: [Account]
    @Binding var selectedAccountId: String?

    /// Title of the current scope: the selected account's name, «All
    /// accounts» when none is selected — or when the selected one is gone
    /// (deleted / left a shared account), so the label never names an
    /// account that no longer filters anything.
    nonisolated static func scopeTitle(selectedAccountId: String?, accounts: [Account], allTitle: String) -> String {
        guard let selectedAccountId,
              let account = accounts.first(where: { $0.id == selectedAccountId })
        else { return allTitle }
        return account.name
    }

    var body: some View {
        let title = Self.scopeTitle(
            selectedAccountId: selectedAccountId,
            accounts: accounts,
            allTitle: String(localized: "budget.allAccounts")
        )
        Menu {
            Picker(String(localized: "common.account"), selection: $selectedAccountId) {
                Text(String(localized: "budget.allAccounts"))
                    .tag(String?.none)
                ForEach(accounts) { account in
                    Text(verbatim: "\(account.icon) \(account.name)")
                        .tag(String?.some(account.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 180)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
        }
        .accessibilityLabel(String(localized: "common.account"))
        .accessibilityValue(Text(verbatim: title))
    }
}
