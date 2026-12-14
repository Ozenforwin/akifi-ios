import SwiftUI
import Charts

/// One budget, opened from its card (budgets redesign 2026-11-29; Mobbin:
/// Revolut's budget — «Left to spend», «90% · 23 days left» and fact rows;
/// Monzo's month chart against a dashed target). Replaces
/// `BudgetTransactionsSheet`, which showed one summary line and the list.
///
/// Top to bottom:
/// - what is LEFT (or over), how far in and how long to go;
/// - the period's spending added up by day against the plan and the limit;
/// - the facts: limit, spent, subscriptions, per day, forecast;
/// - by category (several categories or all), by member (shared);
/// - the operations, by day — a tap opens one, as in «Операции».
/// Edit, share and archive are in the toolbar.
///
/// The numbers are the budget's resolved metrics — the server's when there
/// is an answer (every member sees the same), `BudgetMath` otherwise — read
/// live, so an edit here shows at once. The chart and the lists come from
/// the same rows `BudgetMath.spentAmount` sums (`BudgetSpendSeries`).
struct BudgetDetailView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let budget: Budget
    /// The card's numbers when it was tapped — the fallback while the store
    /// has none for this budget (just archived, a fixture).
    let resolved: ResolvedBudgetMetrics

    /// Computed ONCE per data change, not per render: this feeds a list,
    /// and re-filtering every transaction on every frame made the old
    /// sheet's scroll a slideshow.
    @State private var transactions: [Transaction] = []
    @State private var series: BudgetSpendSeries.Series = .empty
    @State private var breakdown: BudgetCategoryBreakdown.Breakdown?
    @State private var externalSpent: Int64 = 0
    @State private var categoryIndex: [String: Category] = [:]
    @State private var period: (start: Date, end: Date) = (.distantPast, .distantFuture)
    /// `.task` fires after the first frame — without this the screen
    /// flashes empty before the rows land.
    @State private var loaded = false

    @State private var editingTransaction: Transaction?
    @State private var editingBudget = false
    @State private var sharing = false
    @State private var confirmArchive = false
    @State private var isBusy = false
    @State private var actionError: String?
    @State private var showsAllCategories = false
    /// The chart's touched day.
    @State private var selectedDay: Date? = Self.harnessSelectedDay

    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 76
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 200

    /// The screenshot harness may open with a day touched
    /// (`-AkifiUIHarnessBudgetChartDay <days ago>`).
    private static var harnessSelectedDay: Date? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-AkifiUIHarnessBudgetChartDay"), index + 1 < arguments.count,
           let daysAgo = Int(arguments[index + 1]) {
            return BudgetMath.calendar.date(byAdding: .day, value: -daysAgo, to: BudgetMath.calendar.startOfDay(for: Date()))
        }
        #endif
        return nil
    }

    private var dataStore: DataStore { appViewModel.dataStore }
    private var fmt: CurrencyManager { appViewModel.currencyManager }
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    /// The budget as it is now (an edit renames it, changes the limit).
    private var current: Budget {
        dataStore.budgets.first { $0.id == budget.id } ?? budget
    }

    /// The numbers as they are now — the same memoized store the list reads.
    private var live: ResolvedBudgetMetrics {
        BudgetMetricsStore.shared.resolved(for: dataStore)[budget.id] ?? resolved
    }

    var body: some View {
        let budget = current
        let live = self.live
        let metrics = live.metrics
        NavigationStack {
            List {
                if loaded {
                    cardRow { hero(metrics, budget: budget) }
                    if live.isPartial {
                        cardRow { partialHint }
                    }
                    if !series.points.isEmpty {
                        cardRow { chartCard(metrics) }
                    }
                    cardRow { facts(metrics, live: live) }
                    if let breakdown, !breakdown.isEmpty {
                        cardRow { categoriesCard(breakdown, metrics: metrics) }
                    }
                    let members = memberSplit(live)
                    if !members.isEmpty {
                        cardRow { memberSplitCard(members, total: metrics.spent) }
                    }
                    operations
                    if externalSpent > 0 {
                        cardRow { externalSpendNote }
                    }
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(budget.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .disabled(isBusy)
            .sheet(item: $editingTransaction) { tx in
                editForm(for: tx)
            }
            .sheet(isPresented: $editingBudget) {
                BudgetFormView(
                    categories: dataStore.displayCategories,
                    accounts: dataStore.accounts,
                    editingBudget: budget
                ) {
                    await dataStore.loadAll()
                    reload()
                }
            }
            .sheet(isPresented: $sharing) {
                ShareBudgetView(budget: budget)
            }
            .confirmationDialog(
                String(localized: "budget.archive.title"),
                isPresented: $confirmArchive,
                titleVisibility: .visible
            ) {
                Button(String(localized: "budget.archive"), role: .destructive) {
                    Task { await archive(budget) }
                }
            } message: {
                Text(String(localized: "budget.archive.message \(budget.name)"))
            }
            .errorAlert($actionError)
        }
        .presentationDetents([.large])
        .task(id: reloadKey(budget: budget, live: live)) { reload() }
    }

    // MARK: - Loading

    /// Whatever changes the rows, the window or the total.
    private struct ReloadKey: Hashable {
        let generation: UInt64
        let transactions: Int
        let definition: String
        let spent: Int64
        let periodStart: Date
        let source: String
        let external: Int
        let categories: Int
        let members: Int
    }

    private func reloadKey(budget: Budget, live: ResolvedBudgetMetrics) -> ReloadKey {
        ReloadKey(
            generation: dataStore.txGenerationToken,
            transactions: dataStore.transactions.count,
            definition: BudgetMetricsResolver.definitionKey(budget),
            spent: live.metrics.spent,
            periodStart: live.metrics.periodStart,
            source: "\(live.source)",
            external: dataStore.externalSpendByBudget[budget.id]?.count ?? 0,
            categories: dataStore.categories.count,
            members: dataStore.budgetMembersByBudget[budget.id]?.count ?? 0
        )
    }

    private func reload() {
        defer { loaded = true }
        let budget = current
        let live = self.live
        let metrics = live.metrics
        // The numbers' window — the server's when they are the server's —
        // so the chart, the list and the total cover the same days.
        let period = metrics.periodStart != .distantPast
            ? (start: metrics.periodStart, end: metrics.periodEnd)
            : BudgetMath.currentPeriod(for: budget)
        self.period = period
        // The server's author rule — the rows the total sums.
        let members = BudgetMath.memberIds(
            for: budget, viewerId: dataStore.profile?.id,
            budgetMembers: dataStore.budgetMembersByBudget[budget.id]
        )
        let rows = BudgetMath.matchingTransactions(
            budget: budget,
            transactions: dataStore.transactions,
            period: period,
            categories: dataStore.categories,
            members: members
        )
        transactions = rows
        // The server's rates when the total is the server's: the same rows
        // convert to the same kopecks.
        let context = live.server.map {
            BudgetMetricsResolver.serverRatesContext(dataStore.currencyContext, server: $0)
        } ?? dataStore.currencyContext
        let currency = BudgetMath.budgetCurrency(for: budget, currencyContext: context)
        let partnerRows = dataStore.externalSpendByBudget[budget.id] ?? []

        series = BudgetSpendSeries.make(
            rows: rows,
            externalRows: partnerRows,
            budgetCurrency: currency,
            currencyContext: context,
            period: period,
            today: Date(),
            expectedTotal: metrics.spent
        )
        // A shared budget also counts a partner's expenses paid from
        // accounts this user can't see (RLS). They are part of
        // `metrics.spent` but have no rows to list — say so instead of
        // letting the numbers look broken.
        if live.server != nil {
            let listed = BudgetMath.spentAmount(
                budget: budget, transactions: dataStore.transactions, period: period,
                categories: dataStore.categories, currencyContext: context, members: members
            )
            externalSpent = max(0, metrics.spent - listed)
        } else {
            externalSpent = BudgetMath.externalSpent(
                rows: partnerRows, budget: budget, period: period,
                currencyContext: dataStore.currencyContext
            )
        }
        breakdown = BudgetCategoryBreakdown.spansSeveralCategories(budget)
            ? BudgetCategoryBreakdown.make(
                rows: rows,
                categories: dataStore.categories,
                serverCategories: live.server?.categories ?? [],
                budgetCurrency: currency,
                currencyContext: context
            )
            : nil
        categoryIndex = Dictionary(
            dataStore.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Money

    /// The budget's own currency when it has one («$120 из $200» on a
    /// dollar budget even for a rouble user) — `BudgetCardView.budgetFmt`'s
    /// rule; legacy budgets: base amount in the display currency. No cents.
    private var budgetCurrency: Currency? {
        current.currency.flatMap { Currency(code: $0.uppercased()) }
    }

    private func money(_ kopecks: Int64) -> String {
        if let code = budgetCurrency {
            return fmt.formatInCurrency(abs(kopecks).displayAmount, currency: code, wholeUnits: true)
        }
        return fmt.formatAmount(kopecks.displayAmount, wholeUnits: true)
    }

    /// A chart value in the units `money` prints.
    private func chartValue(_ kopecks: Int64) -> Double {
        if budgetCurrency != nil { return Double(kopecks) / 100 }
        return NSDecimalNumber(decimal: fmt.convert(kopecks.displayAmount)).doubleValue
    }

    private var chartSymbol: String {
        budgetCurrency?.symbol ?? fmt.selectedCurrency.symbol
    }

    // MARK: - Status

    /// The status colour: red once over the limit, else the card's ramp.
    private func statusColor(_ m: BudgetMetrics) -> Color {
        // Over the limit: a soft rose, not alarm red (device feedback
        // 2026-11-29: «слишком агрессивно»).
        m.spent > m.effectiveLimit ? Color.overLimitSoft : Color(hex: m.progressColor)
    }

    private func status(_ m: BudgetMetrics) -> (text: String, color: Color) {
        switch m.status {
        case .onTrack: (String(localized: "budget.status.onTrack"), .green)
        case .warning: (String(localized: "budget.status.warning"), Color.warning)
        case .nearLimit: (String(localized: "budget.status.nearLimit"), .orange)
        case .overLimit: (String(localized: "budget.status.overLimit"), .red)
        }
    }

    private var periodLabel: String {
        BudgetsViewModel.periodLabel(start: period.start, end: period.end)
    }

    /// «2 дня до конца» / «последний день» / «период закончился».
    private func daysText(_ m: BudgetMetrics) -> String {
        switch m.remainingDays {
        case ...0: String(localized: "budget.detail.periodEnded")
        case 1: String(localized: "budget.detail.lastDay")
        default: String(localized: "budget.detail.daysLeft.\(m.remainingDays)")
        }
    }

    // MARK: - Hero

    private func hero(_ m: BudgetMetrics, budget: Budget) -> some View {
        let over = max(0, m.spent - m.effectiveLimit)
        let color = statusColor(m)
        let pill = status(m)
        return VStack(alignment: .leading, spacing: 12) {
            let top = isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            top {
                Text(periodLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !isAccessibilitySize { Spacer(minLength: 8) }
                Text(pill.text)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(pill.color.opacity(0.15), in: Capsule())
            }

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(over > 0 ? String(localized: "budget.summary.spentLabel") : String(localized: "budget.detail.left"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(money(over > 0 ? m.spent : m.remaining))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        // Text gets the readable shade; the ring and the chart
                        // keep the status colour itself.
                        .foregroundStyle(over > 0 ? Color.primary : Color.readableText(color))
                        .lineLimit(isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(verbatim: "\(String(localized: "common.of")) \(money(m.effectiveLimit))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if over > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(Color.overLimitSoft).frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                            Text(String(localized: "budget.card.overBy \(money(over))"))
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                // The ring repeats the numbers; accessibility sizes need the
                // width for them.
                if !isAccessibilitySize {
                    BudgetRing(
                        progress: Double(m.utilization) / 100,
                        today: BudgetInsights.elapsedFraction(m),
                        color: color,
                        icon: categoryIcon(budget),
                        iconHex: budget.categoryIds?.lazy.compactMap { categoryIndex[$0]?.color }.first ?? "#3B82F6"
                    )
                    .frame(width: min(ringSize, 110), height: min(ringSize, 110))
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: m.utilization)
                }
            }

            Text(verbatim: "\(m.utilization)% · \(daysText(m))")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
        }
        .akifiCard()
        .accessibilityElement(children: .combine)
    }

    /// The first category's icon; 📊 for «Все категории».
    private func categoryIcon(_ budget: Budget) -> String {
        for id in budget.categoryIds ?? [] {
            if let icon = categoryIndex[id]?.icon { return icon }
            if let icon = live.server?.categories.first(where: { $0.id.lowercased() == id.lowercased() })?.icon {
                return icon
            }
        }
        return "📊"
    }

    private var partialHint: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "icloud.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(String(localized: "budget.partial.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .akifiCard(.compact)
    }

    // MARK: - Chart

    private func chartCard(_ m: BudgetMetrics) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "budget.detail.chart.title"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            chart(m)
            legend(m)
            if let comparison = BudgetSpendSeries.planComparison(m) {
                planLine(comparison)
            }
            switch series.reconciliation {
            case .exact:
                EmptyView()
            case .undated(let amount):
                chartNote(String(localized: "budget.detail.chart.undated.\(money(amount))"), systemImage: "person.2.fill")
            case .ahead(let amount):
                chartNote(String(localized: "budget.detail.chart.ahead.\(money(amount))"), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .akifiCard()
    }

    @ViewBuilder
    private func chart(_ m: BudgetMetrics) -> some View {
        let color = statusColor(m)
        let points = series.points
        let limit = chartValue(m.effectiveLimit)
        let top = max(limit, chartValue(series.total), chartValue(points.map(\.cumulative).max() ?? 0))
        let today = BudgetMath.calendar.startOfDay(for: Date())
        let todayPoint = points.first { $0.day == today }
        let selected = selectedPoint
        Chart {
            RuleMark(y: .value("limit", limit))
                .foregroundStyle(Color.secondary.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .annotation(position: .top, alignment: .leading, spacing: 2) {
                    Text(String(localized: "budget.detail.chart.limit"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

            // The plan: the limit spread evenly, a straight dashed line.
            LineMark(x: .value("day", period.start), y: .value("amount", 0.0), series: .value("series", "plan"))
                .foregroundStyle(Color.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            LineMark(x: .value("day", period.end), y: .value("amount", limit), series: .value("series", "plan"))
                .foregroundStyle(Color.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))

            ForEach(points) { point in
                AreaMark(x: .value("day", point.day), y: .value("amount", chartValue(point.cumulative)))
                    // A flat wash: no decorative gradients on content (1.6 rules).
                    .foregroundStyle(color.opacity(0.14))
                    .interpolationMethod(ChartStyle.interpolation)
                LineMark(x: .value("day", point.day), y: .value("amount", chartValue(point.cumulative)),
                         series: .value("series", "spent"))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(ChartStyle.interpolation)
            }

            if let todayPoint {
                RuleMark(x: .value("today", today))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    .annotation(position: .top, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(String(localized: "date.today"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                PointMark(x: .value("day", todayPoint.day), y: .value("amount", chartValue(todayPoint.cumulative)))
                    .foregroundStyle(color)
                    .symbolSize(70)
            }

            if let selected {
                RuleMark(x: .value("selected", selected.day))
                    .foregroundStyle(color.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("day", selected.day), y: .value("amount", chartValue(selected.cumulative)))
                    .foregroundStyle(color)
                    .symbolSize(50)
            }
        }
        .chartXScale(domain: period.start...max(period.end, period.start))
        .chartYScale(domain: 0...(top * 1.15 + 1))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                // Large text: the day alone («2 9 16 23») — «16 нояб.»
                // ran into «23 нояб.»; the month is in the header.
                if dynamicTypeSize >= .xxLarge {
                    AxisValueLabel(format: .dateTime.day().locale(AppLanguage.locale))
                } else {
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(AppLanguage.locale))
                }
            }
        }
        .akifiCurrencyYAxis(symbol: chartSymbol)
        .chartXSelection(value: $selectedDay)
        .onChange(of: selected?.day) { _, day in
            if day != nil { HapticManager.selection() }
        }
        .accessibilityChartDescriptor(chartDescriptor(m))
        .frame(height: min(chartHeight, 320))
        // Axis labels and annotations stop growing at xxxLarge: at the
        // accessibility sizes the dates ran into each other and «Сегодня»
        // into the title. Audio Graphs (the descriptor) read every value.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // The callout sits on the half away from the touched day, clear of
        // the finger and the line under it.
        .overlay(alignment: calloutOnRight(selected) ? .topTrailing : .topLeading) {
            if let selected {
                callout(selected, limit: m.effectiveLimit)
                    .padding(.top, 4)
                    .padding(calloutOnRight(selected) ? .trailing : .leading, calloutOnRight(selected) ? 4 : 56)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: selected?.day)
    }

    private func calloutOnRight(_ point: BudgetSpendSeries.Point?) -> Bool {
        guard let point else { return false }
        return point.day < period.start.addingTimeInterval(period.end.timeIntervalSince(period.start) / 2)
    }

    /// The point of the touched day (none past the line's end).
    private var selectedPoint: BudgetSpendSeries.Point? {
        guard let selectedDay else { return nil }
        let day = BudgetMath.calendar.startOfDay(for: selectedDay)
        return series.points.first { $0.day == day }
    }

    /// «21 ноября · Потрачено 4 214 ₽ · План 5 600 ₽».
    private func callout(_ point: BudgetSpendSeries.Point, limit: Int64) -> some View {
        let planned = BudgetSpendSeries.planned(limit: limit, period: period, through: point.day)
        return VStack(alignment: .leading, spacing: 2) {
            Text(AppDateFormatters.dayMonthLong.string(from: point.day))
                .font(.caption.weight(.semibold))
            Text(String(localized: "budget.detail.callout.spent.\(money(point.cumulative))"))
                .font(.caption)
                .monospacedDigit()
            Text(String(localized: "budget.detail.callout.plan.\(money(planned))"))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .akifiChartCallout()
    }

    private func legend(_ m: BudgetMetrics) -> some View {
        let layout = isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            ChartLegendItem(color: statusColor(m), label: String(localized: "budget.detail.chart.spent"))
            HStack(spacing: 6) {
                DashedLegendLine()
                    .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: 16, height: 2)
                    .accessibilityHidden(true)
                Text(String(localized: "budget.detail.chart.plan"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func planLine(_ comparison: BudgetSpendSeries.PlanComparison) -> some View {
        let line: (text: String, color: Color) = switch comparison {
        case .over(let amount): (String(localized: "budget.detail.plan.over.\(money(amount))"), Color.warning)
        case .under(let amount): (String(localized: "budget.detail.plan.under.\(money(amount))"), Color.income)
        case .onPlan: (String(localized: "budget.detail.plan.on"), Color.secondary)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(line.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(line.text)
                .font(.subheadline)
                .monospacedDigit()
        }
    }

    private func chartNote(_ text: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Audio Graphs: spent so far and the plan, day by day.
    private func chartDescriptor(_ m: BudgetMetrics) -> MoneyChartDescriptor {
        let points = series.points
        return MoneyChartDescriptor(
            title: String(localized: "budget.detail.chart.title"),
            summary: "\(String(localized: "budget.detail.chart.limit")) \(money(m.effectiveLimit))",
            xTitle: String(localized: "budget.detail.chart.day"),
            categories: points.map { AppDateFormatters.dayMonth.string(from: $0.day) },
            yTitle: String(localized: "budget.detail.chart.spent"),
            symbol: chartSymbol,
            series: [
                .init(name: String(localized: "budget.detail.chart.spent"),
                      values: points.map { chartValue($0.cumulative) }, isContinuous: true),
                .init(name: String(localized: "budget.detail.chart.plan"),
                      values: points.map { chartValue(BudgetSpendSeries.planned(limit: m.effectiveLimit, period: period, through: $0.day)) },
                      isContinuous: true),
            ]
        )
    }

    // MARK: - Facts

    private func facts(_ m: BudgetMetrics, live: ResolvedBudgetMetrics) -> some View {
        let count = BudgetSpendSeries.operationCount(series: series, source: live.source, serverCount: live.server?.txCount)
        return VStack(spacing: 0) {
            FactRow(
                title: String(localized: "budget.detail.limit"),
                value: money(m.effectiveLimit),
                detail: m.carryIn != 0
                    ? String(localized: "budget.detail.carryIn.\(signed(m.carryIn))")
                    : nil
            )
            Divider()
            FactRow(
                title: String(localized: "budget.detail.spent"),
                value: money(m.spent),
                detail: String(localized: "analytics.transactionsCount.\(count)")
            )
            if m.subscriptionCommitted > 0 {
                Divider()
                FactRow(
                    title: String(localized: "budget.detail.subscriptions"),
                    value: money(m.subscriptionCommitted),
                    detail: String(localized: "budget.freeRemaining.\(money(m.freeRemaining))")
                )
            }
            if m.remainingDays > 0 && m.remaining > 0 {
                Divider()
                FactRow(
                    title: String(localized: "budget.detail.perDay"),
                    value: money(m.safeToSpendDaily),
                    detail: String(localized: "budget.daysRemaining.\(m.remainingDays)")
                )
            }
            if m.remainingDays > 0, let projected = BudgetInsights.projectedSpend(m) {
                Divider()
                let overrun = BudgetInsights.projectedOverrun(m)
                FactRow(
                    title: String(localized: "budget.detail.forecast"),
                    value: "≈ \(money(projected))",
                    detail: overrun.map { String(localized: "budget.detail.forecast.over.\(money($0))") }
                        ?? (projected <= m.effectiveLimit ? String(localized: "budget.detail.forecast.within") : nil),
                    valueColor: projected > m.effectiveLimit ? Color.warning : .primary
                )
            }
        }
        .akifiCard(padding: 16)
    }

    /// «+1 200 ₽» / «−300 ₽».
    private func signed(_ kopecks: Int64) -> String {
        CurrencyManager.signed(money(kopecks), prefix: kopecks < 0 ? "−" : "+")
    }

    // MARK: - By category

    private func categoriesCard(_ breakdown: BudgetCategoryBreakdown.Breakdown, metrics m: BudgetMetrics) -> some View {
        let shown = showsAllCategories ? breakdown.top + breakdown.rest : breakdown.top
        return VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "budget.detail.byCategory"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(shown) { slice in
                ShareRow(
                    icon: slice.icon,
                    iconHex: slice.color,
                    title: slice.name ?? String(localized: "category.uncategorized"),
                    value: money(slice.spent),
                    share: slice.share,
                    color: slice.color.map { Color(hex: $0) } ?? statusColor(m)
                )
            }
            if !breakdown.rest.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { showsAllCategories.toggle() }
                    HapticManager.light()
                } label: {
                    HStack(spacing: 8) {
                        Text(showsAllCategories
                             ? String(localized: "budget.detail.categories.less")
                             : String(localized: "budget.detail.categories.more.\(breakdown.rest.count)"))
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 8)
                        if !showsAllCategories {
                            Text(money(breakdown.restSpent))
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsAllCategories ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accent)
                .accessibilityValue(showsAllCategories ? String(localized: "common.expanded") : String(localized: "common.collapsed"))
            }
        }
        .akifiCard()
    }

    // MARK: - Members

    /// Per-member split from the server, shared budgets only.
    private func memberSplit(_ live: ResolvedBudgetMetrics) -> [ServerBudgetMetrics.MemberSpend] {
        guard let server = live.server, server.memberIds.count > 1 else { return [] }
        return server.byMember.sorted { $0.spent > $1.spent }
    }

    private func memberName(_ userId: String) -> String {
        if userId.lowercased() == dataStore.profile?.id.lowercased() {
            return String(localized: "budget.history.member.you")
        }
        let profile = dataStore.profilesMap[userId] ?? dataStore.profilesMap[userId.lowercased()]
        return profile?.fullName ?? profile?.email
            ?? String(localized: "budget.history.member.unknown")
    }

    private func memberSplitCard(_ members: [ServerBudgetMetrics.MemberSpend], total: Int64) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "budget.history.byMember"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(members, id: \.userId) { member in
                ShareRow(
                    icon: nil,
                    title: memberName(member.userId),
                    value: money(member.spent),
                    share: total > 0 ? Double(member.spent) / Double(total) : 0,
                    color: Color.accent
                )
            }
        }
        .akifiCard()
    }

    // MARK: - Operations

    @ViewBuilder
    private var operations: some View {
        Text(String(localized: "budget.detail.operations"))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .padding(EdgeInsets(top: 14, leading: 20, bottom: 0, trailing: 20))
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        if transactions.isEmpty {
            cardRow {
                ContentUnavailableView(
                    String(localized: "budget.history.empty"),
                    systemImage: "tray",
                    description: Text(String(localized: "budget.history.empty.description"))
                )
                .padding(.top, 8)
            }
        } else {
            ForEach(TransactionDayGrouping.groups(transactions)) { group in
                TransactionDayHeader(title: TransactionDayGrouping.title(for: group.day), total: nil)
                    .transactionDayHeaderRow()
                ForEach(Array(group.transactions.enumerated()), id: \.element.id) { index, tx in
                    // Rows open the operation, like everywhere else the app
                    // lists operations.
                    Button {
                        editingTransaction = tx
                    } label: {
                        TransactionRowView(
                            transaction: tx,
                            category: tx.categoryId.flatMap { categoryIndex[$0] },
                            account: tx.accountId.flatMap { dataStore.currencyContext.accountsById[$0] }
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transactionListRow(.at(index, of: group.transactions.count))
                }
            }
        }
    }

    private var externalSpendNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "person.2.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(String(localized: "budget.history.externalSpend.\(money(externalSpent))"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .akifiCard(.compact)
    }

    /// The same routing as the «Операции» tab (M2): an auto-transfer leg is
    /// edited through its main expense, a transfer in the transfer form.
    @ViewBuilder
    private func editForm(for tx: Transaction) -> some View {
        let onSave: () async -> Void = {
            await dataStore.loadAll()
            // An edited amount keeps the count — reload the rows here.
            reload()
        }
        if tx.isAutoTransferLeg, let main = dataStore.mainExpense(forAutoTransferLeg: tx) {
            TransactionFormView(
                categories: dataStore.displayCategories,
                accounts: dataStore.accounts,
                editingTransaction: main,
                onSave: onSave
            )
        } else if tx.isTransfer {
            TransferFormView(accounts: dataStore.accounts, editingTransaction: tx, onSave: onSave)
        } else {
            TransactionFormView(
                categories: dataStore.displayCategories,
                accounts: dataStore.accounts,
                editingTransaction: tx,
                onSave: onSave
            )
        }
    }

    // MARK: - Toolbar and actions

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(String(localized: "common.close"))
        }
        ToolbarItem(placement: .primaryAction) {
            Button(String(localized: "common.edit")) { editingBudget = true }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button {
                    sharing = true
                } label: {
                    Label(String(localized: "common.share"), systemImage: "person.badge.plus")
                }
                Button(role: .destructive) {
                    confirmArchive = true
                } label: {
                    Label(String(localized: "budget.detail.menu.archive"), systemImage: "archivebox")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel(String(localized: "budget.detail.moreActions"))
        }
    }

    private func archive(_ budget: Budget) async {
        isBusy = true
        defer { isBusy = false }
        let viewModel = BudgetsViewModel()
        await viewModel.deleteBudget(budget)
        if let error = viewModel.error {
            HapticManager.error()
            actionError = error
            return
        }
        HapticManager.medium()
        await dataStore.loadAll()
        dismiss()
    }

    /// A full-width list row with no row chrome — the content draws its
    /// own card.
    private func cardRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

// MARK: - Pieces

/// How much of the limit is spent, with a tick where today falls in the
/// period (a bar past it is spending ahead of plan) and the budget's icon.
private struct BudgetRing: View {
    let progress: Double
    let today: Double
    let color: Color
    let icon: String
    let iconHex: String

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line = max(8, side * 0.12)
            ZStack {
                Circle()
                    .stroke(Color(.systemFill), lineWidth: line)
                Circle()
                    .trim(from: 0, to: min(max(progress, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if today > 0, today < 1 {
                    Capsule()
                        .fill(Color(.label))
                        .frame(width: 2, height: line + 4)
                        .offset(y: -(side - line) / 2)
                        .rotationEffect(.degrees(today * 360))
                }
                EntityIcon(icon, hex: iconHex, .title2)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// «Label ……… value», a detail line under it — Revolut's budget rows.
/// Accessibility sizes put the value under the label.
private struct FactRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let value: String
    var detail: String?
    var valueColor: Color = .primary

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(title)
                    .font(.body)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(value)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
            }
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// A name, its amount and a bar of its share.
private struct ShareRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let icon: String?
    var iconHex: String?
    let title: String
    let value: String
    let share: Double
    let color: Color

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 6) {
            layout {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let icon, !icon.isEmpty {
                        EntityIcon(icon, hex: iconHex, .subheadline)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
                .font(.subheadline)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemFill))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * min(max(share, 0), 1)))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: "\(Int((share * 100).rounded()))%"))
    }
}

/// The legend's dashed «План» line.
private struct DashedLegendLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
