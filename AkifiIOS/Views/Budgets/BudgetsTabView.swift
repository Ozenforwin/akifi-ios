import SwiftUI

/// The «Бюджеты» tab: two sections behind a segmented control right under
/// the title — «Бюджеты | Подписки» (Vladimir, 2026-11-28). The toolbar «+»
/// adds whatever is shown.
struct BudgetsTabView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case budgets, subscriptions
        var id: String { rawValue }
        var title: String {
            switch self {
            case .budgets: String(localized: "budget.title")
            case .subscriptions: String(localized: "subscriptions.title")
            }
        }
    }

    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = BudgetsViewModel()
    @State private var segment: Segment = .budgets
    /// The tour: its budgets / subscriptions steps open their segment.
    @Environment(SpotlightManager.self) private var spotlight: SpotlightManager?
    @State private var showSubscriptionForm = false
    @State private var editingSubscription: SubscriptionTracker?
    @State private var subscriptionsVM = SubscriptionsViewModel()
    @State private var sharingBudget: Budget?
    @State private var historyBudget: BudgetHistoryTarget?
    /// Asked before archiving — a full swipe used to archive at once, and
    /// an archived budget can't be brought back from the app.
    @State private var pendingArchive: Budget?
    /// Asked before moving a subscription to the archive.
    @State private var pendingArchiveSubscription: SubscriptionTracker?
    /// A failed archive (it used to be swallowed by `try?`).
    @State private var actionError: String?
    @ScaledMetric(relativeTo: .body) private var subscriptionIconSize: CGFloat = 40

    /// Metrics travel with the budget so the sheet's header matches the
    /// card that was tapped without recomputing them.
    struct BudgetHistoryTarget: Identifiable {
        let budget: Budget
        let resolved: ResolvedBudgetMetrics
        var id: String { budget.id }
    }

    private var dataStore: DataStore { appViewModel.dataStore }

    /// What each segment shows — its OWN items decide (the demo used to
    /// cover real budgets until the first operation, BudgetOverview).
    /// «Loading» only until the session's first answer: a cold start showed
    /// the demo or «Создайте первый бюджет» before it, and a pull on an
    /// empty segment replaced it with a spinner (device feedback
    /// 2026-11-29).
    private var budgetsContent: BudgetOverview.Content {
        BudgetOverview.content(
            hasItems: !dataStore.budgets.isEmpty,
            hasTransactions: !dataStore.transactions.isEmpty,
            isLoading: appViewModel.isWaitingForFirstAnswer
        )
    }

    private var subscriptionsContent: BudgetOverview.Content {
        BudgetOverview.content(
            hasItems: !dataStore.subscriptions.isEmpty,
            hasTransactions: !dataStore.transactions.isEmpty,
            isLoading: appViewModel.isWaitingForFirstAnswer
        )
    }

    /// Monthly-equivalent commitment of the active subscriptions, in base
    /// currency kopecks (the display currency conversion happens in
    /// `formatAmount`). Mixed-currency lists must be FX-normalized before
    /// summing — see `BudgetMath.activeSubscriptionsMonthlyTotalInBase`.
    private var activeSubscriptionsMonthlyTotal: Int64 {
        BudgetMath.activeSubscriptionsMonthlyTotalInBase(
            subscriptions: subscriptionsContent == .demo ? DemoData.subscriptions : dataStore.subscriptions,
            currencyContext: dataStore.currencyContext
        )
    }

    var body: some View {
        // Server numbers when available (identical for every member of a
        // shared budget), local BudgetMath otherwise — memoized in
        // BudgetMetricsStore, shared with the widget and «Доступно сегодня».
        let budgetsWithMetrics = viewModel.sortedBudgets(dataStore: dataStore)

        return NavigationStack {
            List {
                // «Бюджеты | Подписки» right under the large title (a pinned
                // bar blurred the title with its scroll-edge effect).
                Picker(String(localized: "budget.title"), selection: $segment.animation(.snappy).withHaptic()) {
                    ForEach(Segment.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

                // MARK: - Budgets
                if segment == .budgets {
                    budgetsSection(budgetsWithMetrics)
                }

                // MARK: - Subscriptions
                if segment == .subscriptions {
                    subscriptionsSection
                }
            }
            .listStyle(.plain)
            // Rows are cards and caption-sized group titles — let each be
            // as tall as its content (the 44 pt default padded the titles).
            .environment(\.defaultMinListRowHeight, 0)
            // Cards on the grouped background, like Home and Analytics.
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            // The system insets content for the tab bar; this is only the
            // room the floating «+» needs so the last row can scroll clear.
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
            .refreshable {
                await dataStore.loadAll()
                // An explicit pull always asks the server (Y2): a partner's
                // spending may have changed nothing this phone can see.
                await viewModel.loadMetrics(dataStore: dataStore, force: true)
            }
            // No-op when nothing changed since the last fetch; data changes
            // also refresh via SharedSnapshotWriter after every DataStore load.
            .task { await viewModel.loadMetrics(dataStore: dataStore) }
            // The tour's budgets / subscriptions steps show their segment
            // (device, 2026-11-29: the subscriptions step only pointed at the
            // segmented control).
            .onChange(of: spotlight?.currentStep?.target, initial: true) { _, target in
                switch target {
                case .subscriptions where segment != .subscriptions:
                    withAnimation(.snappy) { segment = .subscriptions }
                case .budgetCard where segment != .budgets:
                    withAnimation(.snappy) { segment = .budgets }
                default:
                    break
                }
            }
            .navigationTitle(String(localized: "budget.title"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Adds what the segmented control shows.
                    Button {
                        switch segment {
                        case .budgets: viewModel.showForm = true
                        case .subscriptions: showSubscriptionForm = true
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(segment == .budgets ? String(localized: "budget.newBudget") : String(localized: "subscriptions.add"))
                }
            }
            .sheet(isPresented: $viewModel.showForm) {
                BudgetFormView(
                    categories: dataStore.displayCategories,
                    accounts: dataStore.accounts
                ) {
                    await dataStore.loadAll()
                    AchievementCenter.shared.requestCheck(dataStore: dataStore)
                }
            }
            .sheet(item: $viewModel.editingBudget) { budget in
                BudgetFormView(
                    categories: dataStore.displayCategories,
                    accounts: dataStore.accounts,
                    editingBudget: budget
                ) {
                    await dataStore.loadAll()
                }
            }
            .sheet(item: $historyBudget) { target in
                BudgetTransactionsSheet(budget: target.budget, resolved: target.resolved)
            }
            // One form for adding and editing a subscription (they used to
            // be two forms with different labels).
            .sheet(isPresented: $showSubscriptionForm) {
                SubscriptionFormView {
                    await dataStore.loadAll()
                }
            }
            .sheet(item: $editingSubscription) { sub in
                SubscriptionFormView(subscription: sub) {
                    await dataStore.loadAll()
                }
            }
            .sheet(item: $sharingBudget) { budget in
                ShareBudgetView(budget: budget)
            }
            .confirmationDialog(
                String(localized: "budget.archive.title"),
                isPresented: Binding(
                    get: { pendingArchive != nil },
                    set: { if !$0 { pendingArchive = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingArchive
            ) { budget in
                Button(String(localized: "budget.archive"), role: .destructive) {
                    Task { await archive(budget) }
                }
            } message: { budget in
                Text(String(localized: "budget.archive.message \(budget.name)"))
            }
            .confirmationDialog(
                String(localized: "subscriptions.archive.title"),
                isPresented: Binding(
                    get: { pendingArchiveSubscription != nil },
                    set: { if !$0 { pendingArchiveSubscription = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingArchiveSubscription
            ) { sub in
                Button(String(localized: "subscriptions.archive.action"), role: .destructive) {
                    Task { await archive(sub) }
                }
            } message: { sub in
                Text(String(localized: "subscriptions.archive.message \(sub.serviceName)"))
            }
            .errorAlert($actionError)
        }
    }

    // MARK: - Budgets segment

    @ViewBuilder
    private func budgetsSection(_ budgetsWithMetrics: [(budget: Budget, resolved: ResolvedBudgetMetrics)]) -> some View {
        switch budgetsContent {
        case .demo:
            // Demo budget with blur — a brand-new user with nothing yet.
            Section {
                let metrics = BudgetMath.compute(budget: DemoData.budget, transactions: DemoData.transactions, subscriptions: DemoData.subscriptions, categories: DemoData.categories, currencyContext: dataStore.currencyContext)
                BudgetCardView(budget: DemoData.budget, metrics: metrics, categories: DemoData.categories)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .demoBlur(
                        hint: String(localized: "welcome.budgetHint"),
                        buttonTitle: String(localized: "common.create")
                    ) { viewModel.showForm = true }
            }
        case .loading:
            // A budget card in its real shape, redacted, until the first
            // answer (it was a spinner). Nothing spent: no coloured
            // progress that could read as a number.
            Section {
                let metrics = BudgetMath.compute(budget: DemoData.budget, transactions: [], subscriptions: [], categories: DemoData.categories, currencyContext: dataStore.currencyContext)
                BudgetCardView(budget: DemoData.budget, metrics: metrics, categories: DemoData.categories)
                    .akifiSkeleton(true)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
            }
        case .empty:
            Section {
                EmptyStateView(
                    title: String(localized: "budget.noBudgets"),
                    systemImage: "wallet.bifold.fill",
                    description: String(localized: "budget.noBudgets.description"),
                    actionTitle: String(localized: "common.create")
                ) { viewModel.showForm = true }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        case .list:
            // «Осталось X из Y · N дней до конца месяца» — one line over
            // two or more budgets.
            if let summary = BudgetOverview.summary(
                budgets: budgetsWithMetrics.map(\.budget),
                metrics: budgetsWithMetrics.map(\.resolved.metrics),
                currencyContext: dataStore.currencyContext
            ) {
                Text(summaryLine(summary))
                    // One line at the default size; wraps, never clips, on
                    // larger text.
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
            }

            // Health summary
            if budgetsWithMetrics.count > 1 {
                Section {
                    BudgetHealthSummaryView(
                        budgets: budgetsWithMetrics.map(\.budget),
                        allMetrics: budgetsWithMetrics.map(\.resolved.metrics)
                    )
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach(Array(budgetsWithMetrics.enumerated()), id: \.element.budget.id) { index, item in
                    budgetRow(item.budget, resolved: item.resolved, isFirst: index == 0)
                }
            }
        }
    }

    private func budgetRow(_ budget: Budget, resolved: ResolvedBudgetMetrics, isFirst: Bool) -> some View {
        // A button, not a tap gesture: VoiceOver announces it and the
        // spending history it opens.
        Button {
            historyBudget = BudgetHistoryTarget(budget: budget, resolved: resolved)
        } label: {
            BudgetCardView(
                budget: budget,
                metrics: resolved.metrics,
                categories: dataStore.categories,
                serverCategories: resolved.server?.categories ?? [],
                isPartial: resolved.isPartial
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .spotlight(isFirst ? .budgetCard : nil)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        // The long-press preview lifts the card itself.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous))
        // No full swipe: archiving asks first.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingArchive = budget
            } label: {
                Label(String(localized: "budget.archive"), systemImage: "archivebox.fill")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                viewModel.editingBudget = budget
            } label: {
                Label(String(localized: "common.edit"), systemImage: "pencil")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button {
                viewModel.editingBudget = budget
            } label: {
                Label(String(localized: "common.edit"), systemImage: "pencil")
            }
            Button {
                sharingBudget = budget
            } label: {
                Label(String(localized: "common.share"), systemImage: "person.badge.plus")
            }
            Button(role: .destructive) {
                pendingArchive = budget
            } label: {
                Label(String(localized: "budget.archive"), systemImage: "archivebox")
            }
        }
    }

    private func summaryLine(_ summary: BudgetOverview.Summary) -> String {
        let fmt = appViewModel.currencyManager
        // Non-breaking: large text broke «17 536 / ₽» across lines.
        func money(_ kopecks: Int64) -> String {
            fmt.formatAmount(kopecks.displayAmount, wholeUnits: true).replacingOccurrences(of: " ", with: "\u{00A0}")
        }
        let remaining = String(localized: "budget.overview.remaining \(money(summary.remaining)) \(money(summary.limit))")
        guard let days = summary.daysLeft else { return remaining }
        let daysText = summary.isMonthly
            ? String(localized: "budget.overview.daysToMonthEnd \(days)")
            : String(localized: "budget.overview.daysToPeriodEnd \(days)")
        return "\(remaining) · \(daysText)"
    }

    private func archive(_ budget: Budget) async {
        viewModel.error = nil
        await viewModel.deleteBudget(budget)
        if let error = viewModel.error {
            HapticManager.error()
            actionError = error
        } else {
            HapticManager.medium()
        }
        await dataStore.loadAll()
    }

    // MARK: - Subscriptions segment

    @ViewBuilder
    private var subscriptionsSection: some View {
        Section {
            if activeSubscriptionsMonthlyTotal > 0 {
                Text(String(localized: "subscriptions.monthlyTotal.\(appViewModel.currencyManager.formatAmount(activeSubscriptionsMonthlyTotal.displayAmount, wholeUnits: true))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            switch subscriptionsContent {
            case .demo:
                // Demo subscriptions with single blur overlay
                VStack(spacing: 8) {
                    ForEach(DemoData.subscriptions) { sub in
                        subscriptionRow(sub)
                    }
                }
                .demoBlur(
                    hint: String(localized: "welcome.subscriptionHint"),
                    buttonTitle: String(localized: "subscriptions.add")
                ) { showSubscriptionForm = true }
                .spotlight(.subscriptions)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            case .loading:
                // Subscription rows in their real shape, redacted, until the
                // first answer (it was a spinner).
                VStack(spacing: 8) {
                    ForEach(DemoData.subscriptions) { sub in
                        subscriptionRow(sub)
                    }
                }
                .akifiSkeleton(true)
                .spotlight(.subscriptions)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            case .empty:
                EmptyStateView(
                    title: String(localized: "subscriptions.empty.title"),
                    systemImage: "repeat.circle",
                    description: String(localized: "subscriptions.empty.description"),
                    actionTitle: String(localized: "subscriptions.add")
                ) { showSubscriptionForm = true }
                .spotlight(.subscriptions)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            case .list:
                // The tour points at the first subscription.
                let firstSubscriptionId = subscriptionsByStatus.first { !$0.items.isEmpty }?.items.first?.id
                ForEach(subscriptionsByStatus, id: \.status) { group in
                    if !group.items.isEmpty {
                        Text(group.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                            .accessibilityAddTraits(.isHeader)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 16))
                        ForEach(group.items) { sub in
                            subscriptionListRow(sub, isFirst: sub.id == firstSubscriptionId)
                        }
                    }
                }
            }
        }
    }

    private func subscriptionListRow(_ sub: SubscriptionTracker, isFirst: Bool) -> some View {
        Button {
            editingSubscription = sub
        } label: {
            subscriptionRow(sub)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .spotlight(isFirst ? .subscriptions : nil)
        .opacity(sub.status == .cancelled ? 0.55 : 1.0)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .listRowBackground(Color.clear)
        // «Удалить» only ever moved a subscription to the archive (soft
        // delete) — now it says so, asks first, and an archived one has
        // nothing to swipe.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if sub.status != .cancelled {
                Button(role: .destructive) {
                    pendingArchiveSubscription = sub
                } label: {
                    Label(String(localized: "subscriptions.archive.action"), systemImage: "archivebox.fill")
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                editingSubscription = sub
            } label: {
                Label(String(localized: "common.edit"), systemImage: "pencil")
            }
            .tint(.blue)
        }
    }

    private func archive(_ sub: SubscriptionTracker) async {
        subscriptionsVM.error = nil
        await subscriptionsVM.delete(sub)
        if let error = subscriptionsVM.error {
            HapticManager.error()
            actionError = error
        } else {
            HapticManager.medium()
        }
        await dataStore.loadAll()
    }

    // MARK: - Subscription grouping by status

    private struct SubscriptionGroup {
        let status: SubscriptionTrackerStatus
        let title: String
        let items: [SubscriptionTracker]
    }

    private var subscriptionsByStatus: [SubscriptionGroup] {
        let active = dataStore.subscriptions.filter { $0.status == .active }
        let paused = dataStore.subscriptions.filter { $0.status == .paused }
        let archive = dataStore.subscriptions.filter { $0.status == .cancelled }
        return [
            SubscriptionGroup(status: .active, title: String(localized: "subscriptions.section.active"), items: active),
            SubscriptionGroup(status: .paused, title: String(localized: "subscriptions.section.paused"), items: paused),
            SubscriptionGroup(status: .cancelled, title: String(localized: "subscriptions.section.archive"), items: archive)
        ]
    }

    // MARK: - Subscription row

    private func subscriptionRow(_ sub: SubscriptionTracker) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(hex: sub.iconColor ?? "#60A5FA"))
                    .frame(width: subscriptionIconSize, height: subscriptionIconSize)
                    .overlay {
                        Text(String(sub.serviceName.prefix(1)).uppercased())
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(sub.serviceName)
                            .font(.subheadline.weight(.medium))
                        if sub.status != .active {
                            Image(systemName: sub.status.systemImage)
                                .font(.caption2)
                                .foregroundStyle(sub.status == .paused ? Color.warning : .secondary)
                        }
                    }
                    Text(periodLabel(sub.billingPeriod))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatSubscriptionAmount(sub))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    let days = sub.daysRemaining
                    Text(subscriptionDueLabel(sub))
                        .font(.caption)
                        .foregroundStyle(days <= 3 ? Color.expense : .secondary)
                }
            }

            // Billing-cycle progress: the system bar, solid colour (was a
            // hand-made gradient bar).
            ProgressView(value: min(max(sub.cycleProgress, 0), 1))
                .tint(progressColor(daysRemaining: sub.daysRemaining))
                .accessibilityHidden(true)
        }
        .akifiCard(.compact)
        .accessibilityElement(children: .combine)
    }

    private func progressColor(daysRemaining: Int) -> Color {
        if daysRemaining <= 2 { return Color.expense }
        if daysRemaining <= 7 { return Color.warning }
        return Color.accent
    }

    // One formatter per precision, not one per subscription row per render (P5).
    private static let wholeAmountFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.minimumFractionDigits = 0
        return f
    }()

    private static let centsAmountFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 2
        return f
    }()

    private func formatSubscriptionAmount(_ sub: SubscriptionTracker) -> String {
        let amount = sub.amount.displayAmount
        let cur = sub.currency?.uppercased() ?? "RUB"
        let symbol: String = switch cur {
        case "USD": "$"; case "EUR": "€"; case "RUB": "₽"
        case "VND": "₫"; case "THB": "฿"; case "IDR": "Rp"
        default: cur
        }
        let whole = cur == "RUB" || cur == "VND" || cur == "THB" || cur == "IDR"
        let formatter = whole ? Self.wholeAmountFormatter : Self.centsAmountFormatter
        let formatted = formatter.string(from: amount as NSDecimalNumber) ?? "0"
        return "\(formatted) \(symbol)"
    }

    private func subscriptionDueLabel(_ sub: SubscriptionTracker) -> String {
        if sub.isOverdue {
            return String(localized: "subscriptions.overdue.\(sub.daysOverdue)")
        }
        let days = sub.daysRemaining
        return days == 0
            ? String(localized: "subscriptions.today")
            : String(localized: "subscriptions.inDays.\(days)")
    }

    private func periodLabel(_ period: BillingPeriod) -> String {
        switch period {
        case .weekly: String(localized: "period.weekly")
        case .monthly: String(localized: "period.monthly")
        case .quarterly: String(localized: "period.quarterly")
        case .yearly: String(localized: "period.yearly")
        case .custom: String(localized: "period.custom")
        }
    }
}
