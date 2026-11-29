import SwiftUI
import Charts

struct ReportsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var vm = ReportsViewModel()
    /// The operation a row opened in the edit form.
    @State private var editingTransaction: Transaction?
    /// Icon circle of the category / transfer rows; grows with Dynamic Type.
    @ScaledMetric(relativeTo: .body) private var rowIconSize: CGFloat = 40
    /// Row separators start under the text, past the icon.
    private var dividerInset: CGFloat { 16 + rowIconSize + 12 }
    @State private var sheetData: CategorySheetData?
    /// The category the overview is filtered to — a slice or a row tapped,
    /// until tapped again, the hole is tapped or the chip is cleared
    /// (Vladimir, 2026-11-29: «в обзоре расходов тоже сделай активный
    /// пирог»). Keyed by name, like the breakdown.
    @State private var donutFilter: String?
    @State private var showCustomPeriodSheet = false
    @State private var showAccountFilter = false
    @State private var showCategoryFilter = false
    @State private var draftCustomStart = Calendar.current.date(
        from: Calendar.current.dateComponents([.year, .month], from: Date())
    ) ?? Date()
    @State private var draftCustomEnd = Calendar.current.startOfDay(for: Date())

    // PDF export state
    @State private var isGeneratingPDF = false
    @State private var pdfURL: URL?
    @State private var pdfError: String?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    /// Pre-computed once per body for sheet opening
    struct CategorySheetData: Identifiable {
        var id: String { item.category.id }
        let item: ReportsViewModel.CategoryBreakdownItem
        let transactions: [Transaction]
    }

    var body: some View {
        Group {
            if appViewModel.showsFirstLoadSkeleton {
                // The session's first load runs with nothing in memory:
                // «Нет данных» would read as real (device feedback
                // 2026-11-29).
                firstLoadSkeleton
            } else if vm.selectedSegment == .transfers {
                transfersContent
            } else {
                categoriesContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        // Filters, period pager and segment picker stay pinned under the
        // navigation bar; the lists scroll beneath them (iOS 26 scroll edge
        // effect, the classic bar material before). The header keeps its
        // own swipe-to-change-period gesture — outside the scroll view, so
        // it never fights vertical scrolling.
        .akifiSafeAreaBar(edge: .top, hardEdge: true) {
            VStack(spacing: 0) {
                filtersBar
                periodPager

                Picker(String(localized: "common.type"), selection: $vm.selectedSegment.withHaptic()) {
                    Text(String(localized: "common.expenses")).tag(ReportsViewModel.ReportSegment.expense)
                    Text(String(localized: "common.incomes")).tag(ReportsViewModel.ReportSegment.income)
                    Text(String(localized: "common.transfers")).tag(ReportsViewModel.ReportSegment.transfers)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .contentShape(Rectangle())
            .gesture(periodSwipeGesture)
        }
        .navigationTitle(String(localized: "report.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    generatePDF()
                } label: {
                    if isGeneratingPDF {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                // Not a report of zeros while the first load runs.
                .disabled(isGeneratingPDF || appViewModel.showsFirstLoadSkeleton)
                .accessibilityLabel(String(localized: "reports.exportPDF"))
            }
        }
        .sheet(item: $editingTransaction) { tx in
            TransactionEditSheet(transaction: tx)
        }
        .sheet(item: $sheetData) { data in
            ReportCategoryDetailSheet(
                item: data.item,
                transactions: data.transactions,
                isExpense: vm.selectedType == .expense,
                cm: appViewModel.currencyManager
            )
        }
        .sheet(item: Binding(
            get: { pdfURL.map { PDFShareItem(url: $0) } },
            set: { pdfURL = $0?.url }
        )) { item in
            ActivityViewController(items: [item.url])
        }
        .sheet(isPresented: $showAccountFilter) {
            ReportFilterSheet(
                title: String(localized: "report.filter.accounts.title"),
                rows: accountFilterRows,
                excluded: Binding(get: { vm.excludedAccountIds }, set: { vm.excludedAccountIds = $0 })
            )
        }
        .sheet(isPresented: $showCategoryFilter) {
            ReportFilterSheet(
                title: String(localized: "report.filter.categories.title"),
                rows: categoryFilterRows,
                excluded: Binding(get: { vm.excludedCategoryIds }, set: { vm.excludedCategoryIds = $0 })
            )
        }
        // The pager's back edge depends on the oldest row the user has.
        // Dates are "yyyy-MM-dd" strings, so the lexicographic minimum IS
        // the chronological one — one parse instead of one per row.
        .task(id: dataStore.transactions.count) {
            vm.earliestDataDate = dataStore.transactions
                .map(\.date)
                .min()
                .flatMap(ReportsViewModel.parseDate)
        }
        .sheet(isPresented: $showCustomPeriodSheet) {
            NavigationStack {
                Form {
                    DatePicker(
                        String(localized: "filter.from"),
                        selection: $draftCustomStart,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    DatePicker(
                        String(localized: "filter.to"),
                        selection: $draftCustomEnd,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                }
                .navigationTitle(String(localized: "report.period.custom"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "common.cancel")) {
                            showCustomPeriodSheet = false
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "common.apply")) {
                            vm.setCustomRange(start: draftCustomStart, end: draftCustomEnd)
                            showCustomPeriodSheet = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert(String(localized: "reports.pdfError"), isPresented: .init(
            get: { pdfError != nil }, set: { _ in pdfError = nil }
        )) {
            Button(String(localized: "common.close"), role: .cancel) {}
        } message: {
            Text(pdfError ?? "")
        }
    }

    // MARK: - Segment content

    /// The donut and the category list in their shapes, redacted.
    private var firstLoadSkeleton: some View {
        ScrollView {
            VStack(spacing: 16) {
                Circle()
                    .stroke(Color(.tertiarySystemFill), lineWidth: 28)
                    .frame(width: 180, height: 180)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                AkifiSkeletonRows(count: 5)
                    .akifiCard()
            }
            .padding(.horizontal)
        }
        .akifiSkeleton(true)
    }

    @ViewBuilder
    private var categoriesContent: some View {
        let items = vm.categoryBreakdown(from: dataStore.transactions, categories: dataStore.categories, dataStore: dataStore)
        if items.isEmpty {
            ContentUnavailableView(
                String(localized: "report.noData"),
                systemImage: "chart.pie",
                description: Text(String(localized: "report.noDataDescription"))
            )
            .frame(maxHeight: .infinity)
        } else {
            let filter = items.first { $0.category.name == donutFilter }
            ScrollView {
                VStack(spacing: 16) {
                    donutSection(items: items, filter: filter)

                    if let filter {
                        filteredCategory(filter)
                            .akifiCard()
                            .transition(.asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .opacity
                            ))
                    } else {
                        categoryList(items: items)
                            .akifiCard(padding: 0)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal)
            }
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
            // Another period / type: the filter starts over.
            .onChange(of: vm.selectedSegment) { _, _ in donutFilter = nil }
            .onAppear {
                if DonutHit.harnessPreselects, donutFilter == nil { donutFilter = items.first?.category.name }
            }
        }
    }

    private var donutMotion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.72)
    }

    /// Filters to the category named `name`, or clears when it already is.
    private func toggleDonutFilter(_ name: String?) {
        let next = name == donutFilter ? nil : name
        guard next != donutFilter else { return }
        HapticManager.selection()
        withAnimation(donutMotion) { donutFilter = next }
    }

    private func transactions(of item: ReportsViewModel.CategoryBreakdownItem) -> [Transaction] {
        vm.transactions(inCategoryNamed: item.category.name, from: dataStore.transactions, categories: dataStore.categories, categoryId: item.category.id, dataStore: dataStore)
            .sorted { $0.rawDateTime > $1.rawDateTime }
    }

    /// The filtered category: a chip that clears it, its latest operations
    /// and «Все операции».
    private func filteredCategory(_ item: ReportsViewModel.CategoryBreakdownItem) -> some View {
        let txs = transactions(of: item)
        let isExpense = vm.selectedType == .expense
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    toggleDonutFilter(nil)
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(item.category.icon) \(item.category.name)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Color(hex: item.category.color).opacity(0.15), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "analytics.filter.clear.hint"))

                Spacer(minLength: 8)

                Text(CurrencyManager.signed(cm.formatTotal(item.amount.displayAmount), prefix: isExpense ? "-" : "+"))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }

            ForEach(txs.prefix(5)) { tx in
                // A row opens the operation, like in Operations.
                Button {
                    editingTransaction = tx
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AnalyticsDerivations.rowTitle(description: tx.description, fallback: item.category.name))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(tx.formattedDateTime)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(CurrencyManager.signed(
                            cm.formatAmount(dataStore.amountInBaseDisplay(tx)),
                            prefix: isExpense ? "-" : "+"
                        ))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isExpense ? Color.expense : Color.income)
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(String(localized: "analytics.openOperation.hint"))
            }

            Button {
                sheetData = CategorySheetData(item: item, transactions: txs)
            } label: {
                HStack {
                    Spacer()
                    Text(String(localized: "analytics.filter.all \(txs.count)"))
                        .font(.caption.weight(.medium))
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                    Spacer()
                }
                .foregroundStyle(Color.accent)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var transfersContent: some View {
        let items = vm.transferBreakdown(from: dataStore.transactions, dataStore: dataStore)
        if items.isEmpty {
            ContentUnavailableView(
                String(localized: "report.transfers.empty"),
                systemImage: "arrow.left.arrow.right",
                description: Text(String(localized: "report.transfers.emptyDescription"))
            )
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    transfersDonutSection(items: items)

                    transferList(items: items)
                        .akifiCard(padding: 0)
                }
                .padding(.horizontal)
            }
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
        }
    }

    // MARK: - PDF Export

    private func generatePDF() {
        isGeneratingPDF = true
        let monthTxs = vm.monthTransactions(from: dataStore.transactions)

        // Previous period = shift back by one period, re-filter, restore.
        // Custom mode shifts the from/to bounds instead of selectedMonth.
        let prevTxs: [Transaction]
        if vm.periodMode == .custom {
            let saved = (vm.customStart, vm.customEnd)
            let prev = vm.previousCustomRange()
            vm.customStart = prev.start
            vm.customEnd = prev.end
            prevTxs = vm.monthTransactions(from: dataStore.transactions)
            (vm.customStart, vm.customEnd) = saved
        } else {
            let savedSelected = vm.selectedMonth
            vm.selectedMonth = vm.prevPeriodDate()
            prevTxs = vm.monthTransactions(from: dataStore.transactions)
            vm.selectedMonth = savedSelected
        }

        // A single remaining account pins the PDF's currency and header;
        // with several active there is no one account to name.
        let account = vm.soleIncludedAccount(from: dataStore.accounts)
        let currency = (account?.currency ?? dataStore.accounts.first?.currency ?? "RUB").uppercased()

        let input = PDFReportGenerator.Input(
            title: String(localized: "pdf.title"),
            periodLabel: vm.periodLabel(vm.selectedMonth),
            generatedAt: Date(),
            userName: dataStore.profile?.fullName,
            currencyCode: currency,
            transactions: monthTxs,
            previousTransactions: prevTxs,
            categories: dataStore.categories,
            accounts: dataStore.allAccounts,  // id → name / currency lookups
            accountFilter: account,
            budgets: dataStore.budgets,
            subscriptions: dataStore.subscriptions,
            fxRates: dataStore.currencyContext.fxRates,
            externalSpendByBudget: dataStore.externalSpendByBudget,
            // M8: what the Budgets tab shows — current period, budget currency.
            budgetLines: PDFReportGenerator.budgetLines(
                budgets: dataStore.budgets,
                resolved: BudgetMetricsStore.shared.resolved(for: dataStore),
                currencyContext: dataStore.currencyContext,
                periodLabel: { BudgetsViewModel.periodLabel(start: $0, end: $1) }
            )
        )

        Task.detached(priority: .userInitiated) {
            do {
                let url = try PDFReportGenerator.generate(input)
                await MainActor.run {
                    pdfURL = url
                    isGeneratingPDF = false
                    AnalyticsService.logEvent(
                        "pdf_report_exported",
                        params: ["period": input.periodLabel]
                    )
                    // Skill-tree: mark "expert reporter" node unlockable.
                    SkillTreeFlags.hasExportedPDF = true
                }
            } catch {
                await MainActor.run {
                    pdfError = error.localizedDescription
                    isGeneratingPDF = false
                }
            }
        }
    }

    // MARK: - Full-screen swipe gesture

    private var periodSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 50)
            .onEnded { value in
                // Free-form range has no prev/next (VM no-ops too — belt and braces).
                guard vm.periodMode != .custom else { return }
                // Strict horizontal: width must dominate height by 2x
                guard abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    if value.translation.width < -50 { vm.nextPeriod() }
                    else if value.translation.width > 50 { vm.previousPeriod() }
                }
            }
    }

    // MARK: - Filters Bar

    /// Account / category filters (multi-select sheets) and the period
    /// mode menu as system buttons: an active filter is the prominent
    /// style, the rest secondary (glass on iOS 26, bordered before).
    private var filtersBar: some View {
        // One row; scrolls sideways only when it can't fit (large text).
        ViewThatFits(in: .horizontal) {
            filtersRow
                .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                filtersRow
                    .padding(.horizontal)
            }
        }
        .controlSize(.small)
        .padding(.vertical, 8)
    }

    private var filtersRow: some View {
        HStack(spacing: 8) {
            filterButton(label: accountLabel, isActive: !vm.excludedAccountIds.isEmpty) {
                showAccountFilter = true
            }

            filterButton(label: categoryLabel, isActive: !vm.excludedCategoryIds.isEmpty) {
                showCategoryFilter = true
            }

            Menu {
                ForEach(ReportsViewModel.PeriodMode.allCases, id: \.self) { mode in
                    Button {
                        if mode == .custom {
                            // Mode flips only when the range is applied in
                            // the sheet — cancel keeps the current mode.
                            draftCustomStart = vm.customStart
                            draftCustomEnd = vm.customEnd
                            showCustomPeriodSheet = true
                        } else {
                            vm.periodMode = mode
                        }
                    } label: {
                        if mode == vm.periodMode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
            } label: {
                filterLabel(vm.periodMode.label)
            }
            .akifiSecondaryMenuButton()
        }
    }

    private func filterButton(label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            filterLabel(label)
        }
        .buttonStyle(AkifiButtonStyle(kind: isActive ? .primary : .secondary))
    }

    private func filterLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
        }
    }

    private var accountLabel: String {
        if vm.excludedAccountIds.isEmpty {
            return String(localized: "budget.allAccounts")
        }
        if let sole = vm.soleIncludedAccount(from: dataStore.accounts) {
            return "\(sole.icon) \(sole.name)"
        }
        let included = dataStore.accounts.filter { vm.includesAccount($0.id) }.count
        return String(localized: "report.filter.accounts.\(included)")
    }

    /// Category rows the filter offers: distinct display names for the
    /// segment in view, plus the "no category" bucket. Grouping by name
    /// mirrors `categoryBreakdown`, so the chip matches the donut.
    private var categoryFilterRows: [ReportFilterSheet.Row] {
        var byName: [String: [Category]] = [:]
        for cat in dataStore.categories where cat.type == vm.selectedType {
            byName[cat.name, default: []].append(cat)
        }
        var rows = byName
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { name, cats in
                ReportFilterSheet.Row(
                    id: name,
                    title: "\(cats.first?.icon ?? "") \(name)",
                    memberIds: cats.map(\.id)
                )
            }
        rows.append(
            ReportFilterSheet.Row(
                id: ReportsViewModel.uncategorizedId,
                title: String(localized: "transaction.noCategory"),
                memberIds: [ReportsViewModel.uncategorizedId]
            )
        )
        return rows
    }

    private var accountFilterRows: [ReportFilterSheet.Row] {
        dataStore.accounts.map { acc in
            ReportFilterSheet.Row(
                id: acc.id,
                title: "\(acc.icon) \(acc.name)",
                subtitle: acc.currency.uppercased(),
                memberIds: [acc.id]
            )
        }
    }

    private var categoryLabel: String {
        guard !vm.excludedCategoryIds.isEmpty else {
            return String(localized: "report.filter.allCategories")
        }
        let included = categoryFilterRows.filter { row in
            !row.memberIds.allSatisfy { vm.excludedCategoryIds.contains($0) }
        }.count
        return String(localized: "report.filter.categories.\(included)")
    }

    // MARK: - Period Pager (3 columns)

    @ViewBuilder
    private var periodPager: some View {
        if vm.periodMode == .custom {
            // Free-form range: no prev/next stepping — a single label with
            // an edit affordance instead of the 3-column pager.
            Button {
                draftCustomStart = vm.customStart
                draftCustomEnd = vm.customEnd
                showCustomPeriodSheet = true
            } label: {
                HStack(spacing: 6) {
                    Text(vm.periodLabel(vm.selectedMonth))
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.vertical, 12)
        } else {
            standardPeriodPager
        }
    }

    private var standardPeriodPager: some View {
        // nil once there is no data further back — the label disappears
        // instead of inviting a trip into empty months.
        let prev = vm.canGoPrevious ? vm.prevPeriodDate() : nil
        let next = vm.nextPeriodDate()

        return HStack(spacing: 0) {
            if let prev {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { vm.previousPeriod() }
                } label: {
                    Text(vm.periodLabel(prev))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                }
            } else {
                Text("")
                    .font(.footnote)
                    .frame(maxWidth: .infinity)
            }

            Text(vm.periodLabel(vm.selectedMonth))
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .lineLimit(1)

            if let next {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { vm.nextPeriod() }
                } label: {
                    Text(vm.periodLabel(next))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                }
            } else {
                Text("")
                    .font(.footnote)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    // MARK: - Donut Section

    @ViewBuilder
    private func donutSection(items: [ReportsViewModel.CategoryBreakdownItem], filter: ReportsViewModel.CategoryBreakdownItem?) -> some View {
        if !items.isEmpty {
            let total = items.reduce(Int64(0)) { $0 + $1.amount } // allowlisted-amount: CategoryBreakdownItem.amount is already FX-normalized via ReportsViewModel.categoryBreakdown
            ReportDonutChart(
                items: items.map { item in
                    DonutSlice(
                        id: item.category.name,
                        name: item.category.name,
                        icon: item.category.icon,
                        colorHex: item.category.color,
                        amount: item.amount,
                        percentage: item.percentage
                    )
                },
                total: total,
                totalLabel: cm.formatTotal(total.displayAmount),
                typeLabel: vm.selectedType == .expense
                    ? String(localized: "common.expenses")
                    : String(localized: "common.incomes"),
                selectedId: filter?.category.name,
                selectedLabel: filter.map { cm.formatTotal($0.amount.displayAmount) },
                onTap: { hit in
                    switch hit {
                    case .hole:
                        toggleDonutFilter(nil)
                    case .slice(let fraction):
                        let index = DonutHit.index(atFraction: fraction, amounts: items.map(\.amount)) // allowlisted-amount: CategoryBreakdownItem.amount is already FX-normalized via ReportsViewModel.categoryBreakdown (slice sizes only)
                        toggleDonutFilter(index.map { items[$0].category.name })
                    case .outside:
                        break
                    }
                }
            )
            .id(vm.selectedType)
        }
    }

    @ViewBuilder
    private func transfersDonutSection(items: [ReportsViewModel.TransferBreakdownItem]) -> some View {
        if !items.isEmpty {
            let total = items.reduce(Int64(0)) { $0 + $1.amount } // allowlisted-amount: TransferBreakdownItem.amount is already FX-normalized via ReportsViewModel.transferBreakdown
            ReportDonutChart(
                items: items.map { item in
                    DonutSlice(
                        id: item.directionKey,
                        name: "\(item.fromLabel) → \(item.toLabel)",
                        icon: item.fromIcon,
                        colorHex: item.colorHex,
                        amount: item.amount,
                        percentage: item.percentage
                    )
                },
                total: total,
                totalLabel: cm.formatTotal(total.displayAmount),
                typeLabel: String(localized: "common.transfers")
            )
        }
    }

    // MARK: - Transfer List (directions, non-tappable)

    private func transferList(items: [ReportsViewModel.TransferBreakdownItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                HStack(spacing: 12) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(hex: item.colorHex))
                        .frame(width: rowIconSize, height: rowIconSize)
                        .background(Color(hex: item.colorHex).opacity(0.15), in: Circle())
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.fromLabel) → \(item.toLabel)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(String(localized: "analytics.transactionsCount.\(item.txCount)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    // Transfers are neutral — no sign.
                    Text(cm.formatTotal(item.amount.displayAmount))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)

                if item.id != items.last?.id {
                    Divider().padding(.leading, dividerInset)
                }
            }
        }
    }

    // MARK: - Category List (pre-computes transactions on tap)

    private func categoryList(items: [ReportsViewModel.CategoryBreakdownItem]) -> some View {
        let lastName = items.last?.category.name

        return VStack(spacing: 0) {
            ForEach(items, id: \.category.name) { item in
                Button {
                    // A row filters like its slice; «Все операции» under the
                    // filter opens the sheet.
                    toggleDonutFilter(item.category.name)
                } label: {
                    HStack(spacing: 12) {
                        Text(item.category.icon)
                            .font(.callout)
                            .frame(width: rowIconSize, height: rowIconSize)
                            .background(Color(hex: item.category.color).opacity(0.15), in: Circle())
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.category.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(String(localized: "analytics.transactionsCount.\(item.txCount)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        let sign = vm.selectedType == .expense ? "-" : "+"
                        Text(CurrencyManager.signed(cm.formatTotal(item.amount.displayAmount), prefix: sign))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if item.category.name != lastName {
                    Divider().padding(.leading, dividerInset)
                }
            }
        }
    }
}

// MARK: - PDF Share helpers

private struct PDFShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ActivityViewController: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Donut Chart

/// Chart-agnostic slice — categories and transfer directions both map here,
/// so the donut renders either world without knowing about Category.
struct DonutSlice: Identifiable {
    let id: String
    /// Spoken name (VoiceOver, Audio Graphs).
    let name: String
    let icon: String
    let colorHex: String
    let amount: Int64
    let percentage: Double
}

private struct ReportDonutChart: View {
    let items: [DonutSlice]
    let total: Int64
    let totalLabel: String
    let typeLabel: String
    /// The slice the screen is filtered to (it steps out, the rest dim).
    var selectedId: String?
    /// Its amount, for the centre.
    var selectedLabel: String?
    /// Taps (slice / hole); nil keeps the donut a picture.
    var onTap: ((DonutHit) -> Void)?

    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Drives the entrance: the ring turns in and grows.
    @State private var shown = false

    private var selected: DonutSlice? { items.first { $0.id == selectedId } }

    private let donutSize: CGFloat = 200
    private let iconRadius: CGFloat = 155
    private let totalSize: CGFloat = 340

    var body: some View {
        ZStack {
            // The ring and its labels turn in and grow on entrance; the
            // centre label stays still (it spun with the ring) and fades.
            ZStack {
                donutChart
                linesCanvas
                iconLabels
            }
            .rotationEffect(.degrees(shown || reduceMotion ? 0 : -120))
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)

            centerLabel
                .frame(width: donutSize * DonutHit.innerRatio, height: donutSize * DonutHit.innerRatio)
                .allowsHitTesting(false)
        }
        .frame(width: totalSize, height: totalSize)
        // Fixed radial geometry: labels follow Dynamic Type up to xLarge,
        // beyond that they would collide (the list below scales fully).
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.vertical, 8)
        .opacity(shown ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.78)) {
                shown = true
            }
        }
    }

    @ViewBuilder
    private var donutChart: some View {
        let chart = Chart(items, id: \.id) { item in
            let isSelected = item.id == selectedId
            SectorMark(
                angle: .value("Amount", item.amount),
                innerRadius: .ratio(DonutHit.innerRatio),
                // The chosen slice steps out; the others make room.
                outerRadius: .ratio(selectedId == nil ? 0.95 : (isSelected ? 1.0 : 0.88)),
                angularInset: isSelected ? 2.5 : 1.5
            )
            .foregroundStyle(Color(hex: item.colorHex))
            .cornerRadius(isSelected ? 6 : 3)
            .opacity(selectedId == nil || isSelected ? 1 : 0.3)
        }
        .frame(width: donutSize, height: donutSize)
        .accessibilityChartDescriptor(MoneyChartDescriptor(
            title: typeLabel,
            summary: totalLabel,
            xTitle: String(localized: "common.category"),
            categories: items.map(\.name),
            yTitle: String(localized: "chart.amount"),
            symbol: appViewModel.currencyManager.selectedCurrency.symbol,
            series: [.init(name: typeLabel, values: items.map { slice in
                Double(truncating: appViewModel.currencyManager.convert(slice.amount.displayAmount) as NSDecimalNumber)
            })]
        ))
        if let onTap {
            chart.donutTapGesture(onTap: onTap)
        } else {
            chart
        }
    }

    private var centerLabel: some View {
        VStack(spacing: 2) {
            if let selected {
                Text(selected.icon)
                    .font(.title3)
                Text(String(format: "%.0f%%", selected.percentage))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                if let selectedLabel {
                    Text(selectedLabel)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else {
                Text(totalLabel)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(typeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .id(selectedId ?? "total")
        .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
    }

    private var visibleItems: [DonutSlice] {
        Array(items.prefix(8))
    }

    private var midAngles: [Double] {
        var angles: [Double] = []
        var cumulative: Double = 0
        let start = -Double.pi / 2
        let denominator = Double(max(total, 1))

        for (index, item) in items.enumerated() {
            if index >= visibleItems.count { break }
            let fraction = Double(item.amount) / denominator
            angles.append(start + (cumulative + fraction / 2) * 2 * .pi)
            cumulative += fraction
        }
        return angles
    }

    private var center: CGPoint {
        CGPoint(x: totalSize / 2, y: totalSize / 2)
    }

    private var linesCanvas: some View {
        let vis = visibleItems
        let angles = midAngles
        let c = center
        let edge = donutSize / 2
        let target = iconRadius - 14

        return Canvas { context, _ in
            for index in vis.indices {
                let angle = angles[index]
                var path = Path()
                path.move(to: CGPoint(x: c.x + edge * cos(angle), y: c.y + edge * sin(angle)))
                path.addLine(to: CGPoint(x: c.x + target * cos(angle), y: c.y + target * sin(angle)))
                context.stroke(path, with: .color(.gray.opacity(0.3)), lineWidth: 0.5)
            }
        }
        .frame(width: totalSize, height: totalSize)
        .allowsHitTesting(false)
    }

    private var iconLabels: some View {
        let vis = visibleItems
        let angles = midAngles
        let c = center

        return ForEach(Array(vis.enumerated()), id: \.element.id) { index, item in
            let angle = angles[index]
            VStack(spacing: 2) {
                Text(item.icon)
                    .font(.callout)
                    .frame(width: 28, height: 28)
                    .background(Color(hex: item.colorHex).opacity(0.15), in: Circle())
                Text(String(format: "%.0f%%", item.percentage))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(hex: item.colorHex))
            }
            .position(x: c.x + iconRadius * cos(angle), y: c.y + iconRadius * sin(angle))
            .opacity(selectedId == nil || item.id == selectedId ? 1 : 0.3)
            // The chosen label grows a little; with Reduce Motion the
            // dimming of the others marks it instead.
            .scaleEffect(item.id == selectedId && !reduceMotion ? 1.15 : 1)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Category Detail Sheet (receives pre-filtered data — instant open)

private struct ReportCategoryDetailSheet: View {
    let item: ReportsViewModel.CategoryBreakdownItem
    let transactions: [Transaction]
    let isExpense: Bool
    let cm: CurrencyManager
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    /// The operation a row opened in the edit form.
    @State private var editingTransaction: Transaction?

    private var dataStore: DataStore { appViewModel.dataStore }

    var body: some View {
        NavigationStack {
            Group {
                if transactions.isEmpty {
                    ContentUnavailableView(String(localized: "home.noTransactions"), systemImage: "tray")
                } else {
                    // A system inset-grouped list: summary on top, the rows
                    // below (was material cards on a cleared sheet).
                    List {
                        Section { summaryRow }
                        Section {
                            ForEach(transactions) { tx in
                                transactionRow(tx)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(item.category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $editingTransaction) { tx in
            TransactionEditSheet(transaction: tx)
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 12) {
            Text(item.category.icon)
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.category.name)
                    .font(.headline)
                Text(String(localized: "analytics.transactionsCount.\(item.txCount)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(cm.formatTotal(item.amount.displayAmount))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isExpense ? Color.expense : Color.income)
        }
        .accessibilityElement(children: .combine)
    }

    /// A row opens the operation in the edit form, like in Operations; an
    /// empty description falls back to the category name.
    private func transactionRow(_ tx: Transaction) -> some View {
        Button {
            editingTransaction = tx
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AnalyticsDerivations.rowTitle(description: tx.description, fallback: item.category.name))
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                    Text(tx.formattedDateTime)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                Text(CurrencyManager.signed(cm.formatAmount(dataStore.amountInBaseDisplay(tx)), prefix: isExpense ? "-" : "+"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isExpense ? Color.expense : Color.income)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(String(localized: "analytics.openOperation.hint"))
    }
}
