import SwiftUI

struct TransactionsTabView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewModel = TransactionsViewModel()
    @State private var editingTransaction: Transaction?
    @State private var showFilters = false
    /// Type, period, accounts, categories — applied as they change.
    @State private var filters = Self.initialFilters
    @State private var showReports = false
    /// `.searchable` text (1.6: the system search field replaced the
    /// search sheet). Narrows the list on top of the filters.
    @State private var searchQuery = ""
    @State private var searchHistory: [String] = []
    private let searchHistoryStore = TransactionSearchHistory()

    private var dataStore: DataStore { appViewModel.dataStore }

    private static var isoDF: DateFormatter { AppDateFormatters.isoDate }

    private static var initialFilters: TransactionFilterState {
        #if DEBUG
        if let seeded = UIHarnessSweepScreen.seededTransactionFilters { return seeded }
        #endif
        return TransactionFilterState()
    }

    private var isSearching: Bool { !searchQuery.isEmpty }

    private var displayedTransactions: [Transaction] {
        let base = viewModel.filteredTransactions(from: dataStore.transactions)
        let query = searchQuery
        let df = Self.isoDF
        let cal = Calendar.current
        let range = filters.dateRange(calendar: cal)
        let fromDate = range.from.map { cal.startOfDay(for: $0) }
        let toDate = range.to.map { cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: $0))! }
        let filterAccountIds = filters.accountIds
        // A swiped-away row is gone at once; its delete waits for the
        // «Удалено · Отменить» toast.
        let hidden = UndoToastCenter.shared.hiddenTransactionIds
        // B6: chips are `displayCategories` (one per name + type), so a chip
        // must match every member's same-named category, not just the id it
        // happens to carry — otherwise each member of a shared account got
        // a different list and different totals for «Продукты».
        let categoryFilter = TransactionCategoryFilter(
            selectedIds: filters.categoryIds,
            categories: dataStore.categories
        )

        var dayDates: [String: Date?] = [:]
        // Single-pass filter for all criteria
        let matched = base.filter { tx in
            if hidden.contains(tx.id) { return false }
            // Type
            switch filters.type {
            case .all: break
            case .expense: guard tx.type == .expense && !tx.isTransfer else { return false }
            case .income: guard tx.type == .income && !tx.isTransfer else { return false }
            case .transfer: guard tx.isTransfer else { return false }
            }
            // Account (multi-select)
            if !filterAccountIds.isEmpty, let accId = tx.accountId, !filterAccountIds.contains(accId) { return false }
            // Category (multi-select)
            let category = dataStore.category(for: tx)
            if !categoryFilter.matches(tx, category: category) { return false }
            // Search text
            if !TransactionSearch.matches(tx, query: query, categoryName: category?.name) { return false }
            // Date range — each day parsed once (rows share their days).
            if fromDate != nil || toDate != nil {
                let parsed: Date?
                if let cached = dayDates[tx.date] {
                    parsed = cached
                } else {
                    parsed = df.date(from: tx.date)
                    dayDates[tx.date] = parsed
                }
                guard let d = parsed else { return true }
                if let from = fromDate, d < from { return false }
                if let to = toDate, d > to { return false }
            }
            return true
        }
        // One row per transfer — AFTER the account filter: deduplicating
        // first dropped a transfer whose first leg was on another account.
        var seenTransferGroups: Set<String> = []
        let deduped = matched.filter { tx in
            guard let groupId = tx.transferGroupId else { return true }
            return seenTransferGroups.insert(groupId).inserted
        }
        // «Доставка · из IBT BANK» says it all: its transfer legs go.
        return TransactionDayGrouping.hidingCoveredAutoTransferLegs(deduped)
    }

    /// Exactly one account filtered: rows don't repeat its name, and the
    /// day totals are that account's.
    private var singleFilteredAccountId: String? {
        filters.accountIds.count == 1 ? filters.accountIds.first : nil
    }

    private var hasActiveFilters: Bool { filters.isActive }

    /// M7: the filtered list spans accounts in different currencies, so
    /// every row is FX-normalised into base before summing — `$50 + 3 000 ₽`
    /// used to read «3 050 ₽». `formatAmount` then converts base → display.
    static func summaryTotals(
        _ transactions: [Transaction],
        amountInBase: (Transaction) -> Int64
    ) -> (income: Int64, expense: Int64, transfer: Int64) {
        var inc: Int64 = 0
        var exp: Int64 = 0
        var trf: Int64 = 0
        var seenGroups: Set<String> = []
        for tx in transactions {
            if let gid = tx.transferGroupId {
                if !seenGroups.contains(gid) {
                    seenGroups.insert(gid)
                    trf += abs(amountInBase(tx))
                }
                continue
            }
            if tx.isTransfer { trf += abs(amountInBase(tx)); continue }
            if tx.type == .income { inc += amountInBase(tx) }
            else if tx.type == .expense { exp += amountInBase(tx) }
        }
        return (inc, exp, trf)
    }

    var body: some View {
        // The session's first load runs with nothing in memory (Home's
        // rule): the dashboard and the day cards are placeholders — the
        // zero totals and «Нет операций» read as real (device feedback
        // 2026-11-29).
        let isFirstLoadSkeleton = appViewModel.showsFirstLoadSkeleton
        // The filtered history once per render: the list, its emptiness and
        // the filter totals all read it (it was filtered up to five times).
        let rows = displayedTransactions
        let summaryTotals = hasActiveFilters
            ? Self.summaryTotals(rows, amountInBase: dataStore.amountInBase)
            : (income: Int64(0), expense: Int64(0), transfer: Int64(0))
        return NavigationStack {
            List {
                // Mini dashboard (hidden while filtering or searching — the
                // list then shows only the matching rows)
                if !hasActiveFilters && !isSearching {
                    TransactionsMiniDashboardView(
                        transactions: dataStore.transactions
                    ) {
                        showReports = true
                    }
                    .akifiSkeleton(isFirstLoadSkeleton)
                    .spotlight(.transactionsList)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                }

                if hasActiveFilters {
                    // The active filters, each removable on its own.
                    TransactionFilterChipsRow(
                        chips: filters.chips(
                            categoryOrder: dataStore.displayCategories.map(\.id),
                            accountOrder: dataStore.accounts.map(\.id)
                        ),
                        label: chipLabel,
                        onRemove: { chip in withAnimation(chipAnimation) { filters.remove(chip) } },
                        onReset: { withAnimation(chipAnimation) { filters.reset() } }
                    )
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)

                    // Summary cells: income / expense / transfer
                    HStack(spacing: 8) {
                        summaryCellView(
                            label: String(localized: "common.income"),
                            amount: summaryTotals.income,
                            color: Color.income,
                            icon: "arrow.up.right",
                            isActive: filters.type == .income
                        ) { filters.type = filters.type == .income ? .all : .income }

                        summaryCellView(
                            label: String(localized: "common.expense"),
                            amount: summaryTotals.expense,
                            color: Color.expense,
                            icon: "arrow.down.left",
                            isActive: filters.type == .expense
                        ) { filters.type = filters.type == .expense ? .all : .expense }

                        summaryCellView(
                            label: String(localized: "common.transfer"),
                            amount: summaryTotals.transfer,
                            color: Color.transfer,
                            icon: "arrow.left.arrow.right",
                            isActive: filters.type == .transfer
                        ) { filters.type = filters.type == .transfer ? .all : .transfer }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                if isFirstLoadSkeleton {
                    // Day cards in their real shape over sample rows.
                    ForEach(TransactionDayGrouping.groups(Array(DemoData.transactions.prefix(6)))) { group in
                        Section {
                            ForEach(group.transactions) { transaction in
                                TransactionRowView(
                                    transaction: transaction,
                                    category: DemoData.categories.first { $0.id == transaction.categoryId },
                                    showsAccount: false
                                )
                                .akifiSkeleton(true)
                                .transactionSectionRow()
                            }
                        } header: {
                            TransactionDayHeader(title: TransactionDayGrouping.title(for: group.day), total: nil)
                                .akifiSkeleton(true)
                                .transactionSectionHeader()
                        }
                    }
                } else if rows.isEmpty {
                    if isSearching {
                        ContentUnavailableView.search(text: searchQuery)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    } else if hasActiveFilters {
                        // The filters match nothing — say so, one tap back.
                        ContentUnavailableView {
                            Label(String(localized: "transactions.filters.noResults.title"), systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text(String(localized: "transactions.filters.noResults.body"))
                        } actions: {
                            Button(String(localized: "transactions.filters.reset")) {
                                withAnimation(chipAnimation) { filters.reset() }
                            }
                            .buttonStyle(.akifiSecondary)
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else {
                        EmptyStateView(
                            title: String(localized: "transactions.empty.title"),
                            systemImage: "tray.fill",
                            description: String(localized: "transactions.empty.description"),
                            actionTitle: String(localized: "welcome.addTransaction")
                        ) {
                            // Quick entry, like «+» — on the primary account,
                            // not the full form on «Без счёта».
                            QuickEntryInbox.shared.submit(QuickEntryRequest(mode: .expense, source: .addButton))
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }

                ForEach(TransactionDayGrouping.groups(rows)) { group in
                    Section {
                        ForEach(group.transactions) { transaction in
                            TransactionRowView(
                                transaction: transaction,
                                category: dataStore.category(for: transaction),
                                showsAccount: singleFilteredAccountId == nil
                            )
                            .transactionSectionRow(
                                onTap: {
                                    // Opening a result is a search worth remembering.
                                    if isSearching { rememberSearch(searchQuery) }
                                    editingTransaction = transaction
                                },
                                onEdit: { editingTransaction = transaction },
                                // An auto-transfer the other member paid from
                                // their card can only be deleted by them
                                // (server 42501).
                                // Gone at once, «Удалено · Отменить»; the
                                // delete is sent when the toast goes.
                                onDelete: dataStore.canModifyAutoTransfer(transaction)
                                    ? {
                                        UndoToastCenter.shared.deleteRow(
                                            transaction, dataStore: dataStore, currencyManager: appViewModel.currencyManager
                                        )
                                    }
                                    : nil
                            )
                        }
                    } header: {
                        TransactionDayHeader(
                            title: TransactionDayGrouping.title(for: group.day),
                            total: dataStore.dayTotalText(group.transactions, scopeAccountId: singleFilteredAccountId, currencyManager: appViewModel.currencyManager)
                        )
                        .transactionSectionHeader()
                    }
                }
            }
            // Day sections as system cards (inset grouped): the swipe is
            // the system's, as in Mail.
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            // The system insets the list for the tab bar; this keeps the
            // last row clear of the floating «+».
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
            .refreshable {
                await dataStore.loadAll()
            }
            .navigationTitle(String(localized: "transactions.title"))
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchQuery, prompt: String(localized: "search.prompt"))
            .searchSuggestions {
                if searchQuery.isEmpty {
                    TransactionSearchSuggestions(
                        suggestions: TransactionSearch.suggestions(from: dataStore.transactions),
                        history: searchHistory,
                        onPick: { term in
                            searchQuery = term
                            rememberSearch(term)
                        },
                        onRemove: { term in
                            searchHistory.removeAll { $0 == term }
                            searchHistoryStore.save(searchHistory)
                        },
                        onClearHistory: {
                            searchHistory = []
                            searchHistoryStore.save([])
                        }
                    )
                }
            }
            .onSubmit(of: .search) { rememberSearch(searchQuery) }
            // iOS 26: a search button in the toolbar that expands into the
            // glass field. (A bottom-bar field isn't shown inside a tab — the
            // tab bar's search role belongs to the Assistant.)
            .akifiSearchToolbarMinimize()
            .onAppear { searchHistory = searchHistoryStore.load() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilters = true
                    } label: {
                        Image(systemName: filterSymbol)
                    }
                    .accessibilityLabel(String(localized: "transactions.filters"))
                    .accessibilityValue(hasActiveFilters ? String(localized: "transactions.filtersActive") : "")
                }
            }
            .navigationDestination(isPresented: $showReports) {
                ReportsView()
            }
            .sheet(item: $editingTransaction) { tx in
                // M2: an auto-transfer leg is edited through its main
                // expense (TransferFormView would re-price two of the three
                // rows). TransferFormView repeats this routing for the other
                // entry points and shows a read-only note when the expense
                // is not visible.
                if tx.isAutoTransferLeg, let main = dataStore.mainExpense(forAutoTransferLeg: tx) {
                    TransactionFormView(
                        categories: dataStore.displayCategories,
                        accounts: dataStore.accounts,
                        editingTransaction: main
                    ) {
                        await dataStore.loadAll()
                    }
                } else if tx.isTransfer {
                    TransferFormView(
                        accounts: dataStore.accounts,
                        editingTransaction: tx
                    ) {
                        await dataStore.loadAll()
                    }
                } else {
                    TransactionFormView(
                        categories: dataStore.displayCategories,
                        accounts: dataStore.accounts,
                        editingTransaction: tx
                    ) {
                        await dataStore.loadAll()
                    }
                }
            }
            .sheet(isPresented: $showFilters) {
                TransactionFilterSheet(
                    accounts: dataStore.accounts,
                    categories: dataStore.displayCategories,
                    filters: $filters
                )
                .presentationDetents([.fraction(0.75), .large])
            }
        }
    }

    private var chipAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.25)
    }

    /// «Расходы», «Неделя», «1 нояб. – 29 нояб.», «☕ Кафе», «💳 Тинькофф».
    private func chipLabel(_ chip: TransactionFilterState.Chip) -> String {
        switch chip {
        case .type(let type):
            return type.label
        case .period(let period):
            guard period == .custom else { return period.label }
            let format = AppDateFormatters.dayMonth
            return "\(format.string(from: filters.customFrom)) – \(format.string(from: filters.customTo))"
        case .category(let id):
            guard let category = dataStore.displayCategories.first(where: { $0.id == id }) ?? dataStore.categories.first(where: { $0.id == id }) else {
                return String(localized: "common.category")
            }
            return iconSet.title(category.icon, category.name)
        case .account(let id):
            guard let account = dataStore.account(withId: id) else { return String(localized: "common.account") }
            return iconSet.title(account.icon, account.name)
        }
    }

    /// Filled while filters are active. On iOS 26 the glass toolbar plate
    /// already draws the circle around the plain symbol.
    private var filterSymbol: String {
        if hasActiveFilters { return "line.3.horizontal.decrease.circle.fill" }
        return AkifiGlassRendering.current == .liquidGlass
            ? "line.3.horizontal.decrease"
            : "line.3.horizontal.decrease.circle"
    }

    private func rememberSearch(_ term: String) {
        let updated = TransactionSearchHistory.adding(term, to: searchHistory)
        guard updated != searchHistory else { return }
        searchHistory = updated
        searchHistoryStore.save(updated)
    }

    /// Type toggle with the filtered total: a compact content card, tinted
    /// with the type's colour while it is the active type filter.
    private func summaryCellView(label: String, amount: Int64, color: Color, icon: String, isActive: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                Label(label, systemImage: icon)
                    .font(.caption.weight(.medium))
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(appViewModel.currencyManager.formatAmount(amount.displayAmount))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
            .background(
                isActive ? AnyShapeStyle(color.opacity(0.15)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                in: RoundedRectangle(cornerRadius: CardStyle.Size.compact.cornerRadius, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Category filter (B6)

/// Category-chip matching for the Transactions filter. A chip stands for a
/// normalised name + type (the key `DataStore.displayCategories` dedups by,
/// and the grouping Reports uses), so on a shared account a member's
/// «Продукты» chip also matches the partner's «Продукты» row whose category
/// has a different id — both members see the same list and totals.
struct TransactionCategoryFilter {
    let selectedIds: Set<String>
    let selectedKeys: Set<String>

    init(selectedIds: Set<String>, categories: [Category]) {
        self.selectedIds = selectedIds
        var keys: Set<String> = []
        if !selectedIds.isEmpty {
            for cat in categories where selectedIds.contains(cat.id) {
                keys.insert(Self.key(for: cat))
            }
        }
        self.selectedKeys = keys
    }

    /// Same normalisation as `DataStore.displayCategories`.
    static func key(for category: Category) -> String {
        "\(category.name.lowercased().trimmingCharacters(in: .whitespaces))_\(category.type.rawValue)"
    }

    var isActive: Bool { !selectedIds.isEmpty }

    /// With chips selected, a row passes only when its category matches one
    /// (uncategorised rows and transfers used to slip through every
    /// category filter). `category` is the row's resolved category; when
    /// RLS / an inactive category leaves it unresolved the id still counts.
    func matches(_ tx: Transaction, category: Category?) -> Bool {
        guard isActive else { return true }
        if let category, selectedKeys.contains(Self.key(for: category)) { return true }
        if let id = tx.categoryId, selectedIds.contains(id) { return true }
        return false
    }
}

// MARK: - Transaction Type Filter

enum TransactionTypeFilter: CaseIterable {
    case all, expense, income, transfer

    var label: String {
        switch self {
        case .all: String(localized: "common.all")
        case .expense: String(localized: "common.expenses")
        case .income: String(localized: "common.incomes")
        case .transfer: String(localized: "common.transfers")
        }
    }

    var color: Color {
        switch self {
        case .all: return .accent
        case .expense: return .expense
        case .income: return .income
        case .transfer: return .transfer
        }
    }
}

// MARK: - Filter Sheet

/// The Transactions filter. Everything applies the moment it is tapped —
/// type, period, categories, accounts alike — and the list behind follows;
/// one «Готово» closes the sheet (there used to be «Применить» for the
/// period only, and «Закрыть» kept some changes and dropped others).
struct TransactionFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    let accounts: [Account]
    let categories: [Category]
    @Binding var filters: TransactionFilterState

    /// Kept for callers of the period presets.
    typealias FilterPeriod = TransactionFilterPeriod

    var body: some View {
        NavigationStack {
            Form {
                // Type filter
                Section(String(localized: "transactions.filterType")) {
                    Picker(String(localized: "transactions.filterType"), selection: $filters.type.withHaptic()) {
                        ForEach(TransactionTypeFilter.allCases, id: \.self) { type in
                            Text(type.label).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Period filter — the preset itself is kept, so «Неделя»
                // reopens as «Неделя».
                Section(String(localized: "transactions.filterPeriod")) {
                    Picker(String(localized: "transactions.filterPeriod"), selection: $filters.period.withHaptic()) {
                        ForEach(FilterPeriod.allCases, id: \.self) { period in
                            if period == .custom {
                                Label(period.label, systemImage: "calendar")
                                    .labelStyle(.iconOnly)
                                    .tag(period)
                            } else {
                                Text(period.label).tag(period)
                            }
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if filters.period == .custom {
                        DatePicker(String(localized: "filter.from"), selection: $filters.customFrom, displayedComponents: .date)
                        DatePicker(String(localized: "filter.to"), selection: $filters.customTo, displayedComponents: .date)
                    }
                }

                // Category filter (multi-select)
                Section(String(localized: "transactions.filterCategory")) {
                    chipRow {
                        TransactionFilterChip(
                            label: String(localized: "common.all"),
                            isSelected: filters.categoryIds.isEmpty
                        ) {
                            filters.categoryIds.removeAll()
                        }

                        ForEach(categories) { cat in
                            TransactionFilterChip(
                                icon: cat.icon,
                                iconHex: cat.color,
                                label: cat.name,
                                isSelected: filters.categoryIds.contains(cat.id)
                            ) {
                                if filters.categoryIds.contains(cat.id) {
                                    filters.categoryIds.remove(cat.id)
                                } else {
                                    filters.categoryIds.insert(cat.id)
                                }
                            }
                        }
                    }
                }

                // Account filter (multi-select)
                Section(String(localized: "transactions.filterAccount")) {
                    chipRow {
                        TransactionFilterChip(
                            label: String(localized: "budget.allAccounts"),
                            isSelected: filters.accountIds.isEmpty
                        ) {
                            filters.accountIds.removeAll()
                        }

                        ForEach(accounts) { account in
                            TransactionFilterChip(
                                icon: account.icon,
                                iconHex: account.color,
                                label: account.name,
                                isSelected: filters.accountIds.contains(account.id)
                            ) {
                                if filters.accountIds.contains(account.id) {
                                    filters.accountIds.remove(account.id)
                                } else {
                                    filters.accountIds.insert(account.id)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "transactions.filters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "transactions.reset")) {
                        HapticManager.light()
                        filters.reset()
                    }
                    .disabled(!filters.isActive)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.done")) { dismiss() }
                }
            }
        }
    }

    /// Horizontally scrolling chips, edge to edge inside the form row.
    private func chipRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .listRowInsets(EdgeInsets())
    }
}

/// The active filters above the list: one chip per filter with ✕ (a tap
/// removes that filter), then «Сбросить».
struct TransactionFilterChipsRow: View {
    let chips: [TransactionFilterState.Chip]
    let label: (TransactionFilterState.Chip) -> String
    let onRemove: (TransactionFilterState.Chip) -> Void
    let onReset: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    let text = label(chip)
                    Button {
                        HapticManager.selection()
                        onRemove(chip)
                    } label: {
                        HStack(spacing: 6) {
                            Text(text)
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 30)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.accent)
                    .accessibilityLabel(text)
                    .accessibilityHint(String(localized: "transactions.filters.chip.removeHint"))
                }
                Button(String(localized: "transactions.reset")) {
                    HapticManager.light()
                    onReset()
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
    }
}

/// Multi-select chip of the filter sheet: a system bordered capsule,
/// prominent while selected.
private struct TransactionFilterChip: View {
    var icon: String?
    var iconHex: String?
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    EntityIcon(icon, hex: isSelected ? nil : iconHex, .subheadline)
                }
                Text(label)
            }
            .font(.subheadline.weight(.medium))
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(isSelected ? .isSelected : [])

        if isSelected {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered).tint(.secondary)
        }
    }
}
