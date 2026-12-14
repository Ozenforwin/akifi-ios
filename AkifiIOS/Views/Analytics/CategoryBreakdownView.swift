import SwiftUI
import Charts

struct CategoryBreakdownView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Owns the period filter (shared with the cashflow chart, so every
    /// widget moves in lockstep) and memoizes the breakdown per
    /// (data revision, account, period, type, categories). The body reads
    /// it exactly once; donut, list, chart-tap lookups and the drill-down
    /// sheet all work off that one value.
    let state: AnalyticsTabState

    @State private var selectedType: CategoryType = .expense
    /// The category the card is filtered to (a slice or a row tapped),
    /// until tapped again, the centre is tapped or the chip is cleared
    /// (Vladimir, 2026-11-29: «чтобы пирог был кликабельным и работал как
    /// фильтр, добавь анимацию»). Sticky — the old angle selection only
    /// lasted while the finger was down.
    @State private var filterId: String?
    @State private var isExpanded = false
    @State private var sheetCategory: CategorySpending?
    /// The operation a row opened in the edit form.
    @State private var editingTransaction: Transaction?
    /// Drives the donut's entrance (and its replay on expense ⇄ income).
    @State private var donutShown = false

    private let collapsedCount = 5
    /// Operations of the filtered category listed inline.
    private let inlineTransactions = 5

    var body: some View {
        let breakdown = state.categoryBreakdown(type: selectedType)
        let data = breakdown.spending
        // A category that left the period / type is no filter any more.
        let filter = data.first { $0.id == filterId }
        VStack(alignment: .leading, spacing: 12) {
            // Header: title + expense/income toggle
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    typePicker
                        .frame(width: 180)
                }
                VStack(alignment: .leading, spacing: 8) {
                    title
                    typePicker
                }
            }

            // Period filter is rendered once in `AnalyticsTabView` and
            // shared with the cashflow chart via `state.selectedPeriod`.

            if data.isEmpty {
                ContentUnavailableView(
                    String(localized: "report.noData"),
                    systemImage: "chart.pie"
                )
                .frame(height: 200)
            } else {
                donutChart(data, total: breakdown.total, filter: filter)

                if let filter {
                    filteredSection(filter, transactions: transactions(of: filter, in: breakdown))
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else {
                    categoryListSection(data)
                        .transition(.opacity)
                }
            }
        }
        .akifiCard()
        .sheet(item: $sheetCategory) { category in
            CategoryTransactionsSheet(
                category: category,
                transactions: transactions(of: category, in: breakdown),
                type: selectedType
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $editingTransaction) { tx in
            TransactionEditSheet(transaction: tx)
        }
        .onAppear {
            showDonut()
            if DonutHit.harnessPreselects, filterId == nil { filterId = data.first?.id }
        }
        .onChange(of: selectedType) { _, _ in
            filterId = nil
            donutShown = false
            showDonut()
        }
    }

    private var title: some View {
        Text(String(localized: "analytics.byCategory"))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private var typePicker: some View {
        Picker(String(localized: "common.type"), selection: $selectedType.withHaptic()) {
            Text(String(localized: "common.expenses")).tag(CategoryType.expense)
            Text(String(localized: "common.incomes")).tag(CategoryType.income)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.72)
    }

    private func showDonut() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.78)) {
            donutShown = true
        }
    }

    /// Filters to `category`, or clears the filter when it already is.
    private func toggleFilter(_ category: CategorySpending?) {
        let next = category?.id == filterId ? nil : category?.id
        guard next != filterId else { return }
        HapticManager.selection()
        withAnimation(motion) {
            filterId = next
        }
    }

    /// The rows behind a slice — a category's, or the counted transfers /
    /// loans of Settings → «Итоги» — exactly as `categorySpending` put them
    /// there.
    private func transactions(of category: CategorySpending, in breakdown: CategoryBreakdown) -> [Transaction] {
        let store = appViewModel.dataStore
        let scope = state.selectedAccount?.id  // the scope the breakdown was keyed with
        let wanted: TotalsRole.Direction = selectedType == .income ? .income : .expense
        return breakdown.filtered
            .filter { TotalsSlice.id(of: $0, role: store.totalsRole(of: $0, scopeAccountId: scope), wanted: wanted) == category.id }
            .sorted { $0.rawDateTime > $1.rawDateTime }
    }

    // MARK: - Donut

    private func donutChart(_ data: [CategorySpending], total: Decimal, filter: CategorySpending?) -> some View {
        // The ring turns in and grows on entrance; the centre label sits
        // outside that transform (it was in `chartBackground`, so the
        // total spun with the ring) and only fades in.
        ZStack {
            donutRing(data, filter: filter)
                .rotationEffect(.degrees(donutShown || reduceMotion ? 0 : -120))
                .scaleEffect(donutShown || reduceMotion ? 1 : 0.6)
            centerLabel(total: total, filter: filter)
                .allowsHitTesting(false)
        }
        .frame(height: 220)
        .opacity(donutShown ? 1 : 0)
    }

    private func donutRing(_ data: [CategorySpending], filter: CategorySpending?) -> some View {
        Chart(data) { item in
            let isSelected = filter?.id == item.id
            SectorMark(
                angle: .value("Amount", item.amount),
                innerRadius: .ratio(DonutHit.innerRatio),
                // The chosen slice steps out; the others make room.
                outerRadius: .ratio(filter == nil ? 0.95 : (isSelected ? 1.0 : 0.88)),
                angularInset: isSelected ? 2.5 : 1.5
            )
            .foregroundStyle(Color(hex: item.color))
            .cornerRadius(isSelected ? 6 : 4)
            .opacity(filter == nil || isSelected ? 1.0 : 0.3)
            .accessibilityLabel(Text(verbatim: item.name))
            .accessibilityValue(Text(verbatim: "\(Int(item.percentage))%, \(appViewModel.currencyManager.formatTotal(item.amount))"))
        }
        .chartLegend(.hidden)
        .frame(height: 220)
        .accessibilityChartDescriptor(donutDescriptor(data))
        .donutTapGesture { hit in
            switch hit {
            case .hole:
                toggleFilter(nil)
            case .slice(let fraction):
                let index = DonutHit.index(atFraction: fraction, amounts: data.map(\.amount))
                toggleFilter(index.map { data[$0] })
            case .outside:
                break
            }
        }
    }

    /// Audio Graphs: one bar per category, in the display currency.
    private func donutDescriptor(_ data: [CategorySpending]) -> MoneyChartDescriptor {
        let cm = appViewModel.currencyManager
        let typeName = selectedType == .expense ? String(localized: "common.expenses") : String(localized: "common.incomes")
        // allowlisted-amount: CategorySpending.amount is already FX-normalized via amountInBaseDisplay (one value per slice, no sum)
        let values = data.map { Double(truncating: cm.convert($0.amount) as NSDecimalNumber) }
        return MoneyChartDescriptor(
            title: String(localized: "analytics.byCategory"),
            summary: typeName,
            xTitle: String(localized: "common.category"),
            categories: data.map(\.name),
            yTitle: String(localized: "chart.amount"),
            symbol: cm.selectedCurrency.symbol,
            series: [.init(name: typeName, values: values)]
        )
    }

    @ViewBuilder
    private func centerLabel(total: Decimal, filter: CategorySpending?) -> some View {
        VStack(spacing: 2) {
            if let filter {
                EntityIcon(filter.icon, hex: filter.color, .title3)
                Text(filter.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 110)
                Text("\(Int(filter.percentage))%")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(appViewModel.currencyManager.formatTotal(filter.amount))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            } else {
                Text(appViewModel.currencyManager.formatTotal(total))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                Text(selectedType == .expense
                     ? String(localized: "common.expenses")
                     : String(localized: "common.incomes"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 130)
        .id(filter?.id ?? "total")
        .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
    }

    // MARK: - Filtered

    /// The chip that clears the filter, then the category's operations.
    private func filteredSection(_ category: CategorySpending, transactions: [Transaction]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    toggleFilter(nil)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: category.color))
                            .frame(width: 8, height: 8)
                        EntityIcon(category.icon, hex: category.color, .subheadline)
                        Text(verbatim: category.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Color(hex: category.color).opacity(0.15), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: category.name))
                .accessibilityHint(String(localized: "analytics.filter.clear.hint"))

                Spacer(minLength: 8)

                Text(String(localized: "analytics.transactionsCount.\(transactions.count)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(transactions.prefix(inlineTransactions)) { tx in
                transactionRow(tx, category: category)
            }

            if transactions.count > inlineTransactions {
                Button {
                    sheetCategory = category
                } label: {
                    HStack {
                        Spacer()
                        Text(String(localized: "analytics.filter.all \(transactions.count)"))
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
    }

    /// Opens the operation in the edit form, like a row in Operations.
    private func transactionRow(_ tx: Transaction, category: CategorySpending) -> some View {
        let fmt = appViewModel.currencyManager
        let amount = fmt.formatAmount(appViewModel.dataStore.amountInBaseDisplay(tx))
        return Button {
            guard !state.isDemo else { return }
            editingTransaction = tx
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AnalyticsDerivations.rowTitle(description: tx.description, fallback: category.name))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(tx.formattedDateTime)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(CurrencyManager.signed(amount, prefix: selectedType == .expense ? "-" : "+"))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(selectedType == .expense ? Color.expense : Color.income)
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

    // MARK: - Category List

    private func categoryListSection(_ data: [CategorySpending]) -> some View {
        let visibleData = isExpanded || data.count <= collapsedCount + 1
            ? data
            : Array(data.prefix(collapsedCount))
        return VStack(spacing: 0) {
            ForEach(visibleData) { item in
                // A row filters like its slice.
                Button {
                    toggleFilter(item)
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: item.color))
                            .frame(width: 10, height: 10)
                        EntityIcon(item.icon, hex: item.color, .caption)
                        Text(item.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(appViewModel.currencyManager.formatTotal(item.amount))
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Text("\(Int(item.percentage))%")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "analytics.filter.hint"))
            }

            // Show more / less
            if data.count > collapsedCount + 1 {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(isExpanded
                             ? String(localized: "common.collapse")
                             : String(localized: "analytics.moreCategories.\(data.count - collapsedCount)"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accent)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(Color.accent)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Category Transactions Sheet

struct CategoryTransactionsSheet: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    let category: CategorySpending
    let transactions: [Transaction]
    var type: CategoryType = .expense

    /// The operation a row opened in the edit form.
    @State private var editingTransaction: Transaction?

    private var isIncome: Bool { type == .income }

    var body: some View {
        NavigationStack {
            Group {
                if transactions.isEmpty {
                    ContentUnavailableView(String(localized: "home.noTransactions"), systemImage: "tray")
                } else {
                    // A system inset-grouped list: summary on top, the
                    // rows below (was material cards on a cleared sheet).
                    List {
                        Section {
                            HStack(spacing: 12) {
                                EntityIcon(category.icon, hex: category.color, .title2)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(category.name)
                                        .font(.headline)
                                    Text(String(localized: "analytics.transactionsCount.\(transactions.count)"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(appViewModel.currencyManager.formatTotal(category.amount))
                                    .font(.title3.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isIncome ? Color.income : Color.expense)
                            }
                            .accessibilityElement(children: .combine)
                        }

                        Section {
                            ForEach(transactions) { tx in
                                transactionRow(tx)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) { dismiss() }
                }
            }
        }
        .sheet(item: $editingTransaction) { tx in
            TransactionEditSheet(transaction: tx)
        }
    }

    /// A row opens the operation in the edit form, like in Operations (it
    /// was a plain row — nothing happened on tap).
    private func transactionRow(_ tx: Transaction) -> some View {
        Button {
            editingTransaction = tx
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AnalyticsDerivations.rowTitle(description: tx.description, fallback: category.name))
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                    Text(tx.formattedDateTime)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                Text(CurrencyManager.signed(
                    appViewModel.currencyManager.formatAmount(appViewModel.dataStore.amountInBaseDisplay(tx)),
                    prefix: isIncome ? "+" : "-"
                ))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isIncome ? Color.income : Color.expense)
                .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(String(localized: "analytics.openOperation.hint"))
    }
}

extension CategorySpending: Equatable {
    static func == (lhs: CategorySpending, rhs: CategorySpending) -> Bool {
        lhs.id == rhs.id
    }
}
