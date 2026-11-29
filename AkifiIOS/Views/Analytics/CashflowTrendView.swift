import SwiftUI
import Charts

/// Income and expenses of the last six calendar months — fixed, not driven
/// by the period picker, and labelled «за 6 месяцев» so nobody expects it to
/// be. Touch and drag to read a month; its callout floats over the chart.
struct CashflowTrendView: View {
    @Environment(AppViewModel.self) private var appViewModel

    /// Pre-aggregated 6 months in base currency (kopecks), oldest first.
    /// `DataStore.recentMonthlyAggregates(months: 6, ...)` zero-fills empty
    /// months so the chart x-axis is always continuous.
    let aggregates: [MonthlyAggregate]

    /// The month key ("yyyy-MM") under the finger.
    @State private var selectedKey: String?

    private static var monthKeyFormatter: DateFormatter { AppDateFormatters.localMonth }

    private static var monthLabelFormatter: DateFormatter { AppDateFormatters.shortMonth }

    /// Convert each `MonthlyAggregate` directly into a `TrendPoint`.
    /// Single O(N) pass — N is at most 6 — replaces the previous nested
    /// month × tx loop that called `DateFormatter.date(from:)` per row.
    ///
    /// Points are converted into the *display* currency here, so the
    /// Y-axis magnitudes follow the currency toggle instead of always
    /// showing base-currency values.
    private func makeTrendData() -> [TrendPoint] {
        let keyFmt = Self.monthKeyFormatter
        let labelFmt = Self.monthLabelFormatter
        let cm = appViewModel.currencyManager
        return aggregates.map { agg in
            let label: String
            if let date = keyFmt.date(from: agg.monthKey) {
                label = labelFmt.string(from: date).capitalized
            } else {
                label = agg.monthKey
            }
            return TrendPoint(
                id: agg.monthKey,
                label: label,
                income: cm.convert(Decimal(agg.income) / Decimal(100)),
                expense: cm.convert(Decimal(agg.expense) / Decimal(100))
            )
        }
    }

    var body: some View {
        // Built once per body (it was rebuilt for every read: the empty
        // check, the selection lookup and the chart each paid for it).
        let trendData = makeTrendData()
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "analytics.cashflowTrend"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(String(localized: "analytics.trend.sixMonths"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if trendData.allSatisfy({ $0.income == 0 && $0.expense == 0 }) {
                ContentUnavailableView(String(localized: "common.noData"), systemImage: "chart.line.uptrend.xyaxis")
                    .frame(height: 180)
            } else {
                trendChart(trendData)
                    .frame(height: 200)

                HStack(spacing: 20) {
                    Spacer()
                    ChartLegendItem(color: Color.income, label: String(localized: "common.incomes"))
                    ChartLegendItem(color: Color.expense, label: String(localized: "common.expenses"))
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
        .akifiCard()
    }

    private func trendChart(_ trendData: [TrendPoint]) -> some View {
        let selected = selectedKey.flatMap { key in trendData.first { $0.id == key } }
        let symbol = appViewModel.currencyManager.selectedCurrency.symbol
        let incomes = String(localized: "common.incomes")
        let expenses = String(localized: "common.expenses")
        return Chart {
            ForEach(trendData) { point in
                LineMark(
                    x: .value(String(localized: "chart.month"), point.id),
                    y: .value(String(localized: "chart.amount"), point.income),
                    series: .value("type", incomes)
                )
                .foregroundStyle(Color.income)
                .symbol(.circle)
                .interpolationMethod(ChartStyle.interpolation)
                .lineStyle(StrokeStyle(lineWidth: 2.5))

                LineMark(
                    x: .value(String(localized: "chart.month"), point.id),
                    y: .value(String(localized: "chart.amount"), point.expense),
                    series: .value("type", expenses)
                )
                .foregroundStyle(Color.expense)
                .symbol(.circle)
                .interpolationMethod(ChartStyle.interpolation)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            }

            if let selected {
                RuleMark(x: .value(String(localized: "chart.month"), selected.id))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .zIndex(-1)
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) {
                        callout(point: selected)
                    }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedKey)
        .chartXAxis {
            AxisMarks(values: trendData.map(\.id)) { value in
                AxisValueLabel {
                    if let key = value.as(String.self), let point = trendData.first(where: { $0.id == key }) {
                        Text(point.label)
                    }
                }
            }
        }
        .akifiCurrencyYAxis(symbol: symbol)
        .accessibilityChartDescriptor(MoneyChartDescriptor(
            title: String(localized: "analytics.cashflowTrend"),
            summary: String(localized: "analytics.trend.sixMonths"),
            xTitle: String(localized: "chart.month"),
            categories: trendData.map(\.label),
            yTitle: String(localized: "chart.amount"),
            symbol: symbol,
            series: [
                .init(name: incomes, values: trendData.map { Double(truncating: $0.income as NSDecimalNumber) }, isContinuous: true),
                .init(name: expenses, values: trendData.map { Double(truncating: $0.expense as NSDecimalNumber) }, isContinuous: true),
            ]
        ))
    }

    private func callout(point: TrendPoint) -> some View {
        let cm = appViewModel.currencyManager
        return VStack(alignment: .leading, spacing: 4) {
            Text(point.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            // Points are already in display currency — format without a
            // second conversion (`formatAmount` would convert again).
            Text(CurrencyManager.signed(cm.formatTotal(point.income, currency: cm.selectedCurrency), prefix: "+"))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.income)

            Text(CurrencyManager.signed(cm.formatTotal(point.expense, currency: cm.selectedCurrency), prefix: "-"))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.expense)
        }
        .akifiChartCallout()
        .accessibilityElement(children: .combine)
    }
}

private struct TrendPoint: Identifiable {
    /// The "yyyy-MM" month key — stable across recomputes, so Charts can
    /// diff marks instead of rebuilding them.
    let id: String
    let label: String
    let income: Decimal
    let expense: Decimal
}
