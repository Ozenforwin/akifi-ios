import SwiftUI
import Charts

/// Bar chart of incomes vs expenses bucketed within the selected period
/// (days for a day / week, weeks for a month, months beyond; empty buckets
/// are zero bars). Buckets are sub-month for short windows, so this widget
/// can't be served from `monthlyAggregates`; the bucketing is memoized in
/// `AnalyticsTabState.cashflowPoints` and read once per body. Touch and
/// drag to read a bucket — its callout floats over the chart.
struct CashflowChartView: View {
    @Environment(AppViewModel.self) private var appViewModel
    let state: AnalyticsTabState

    @State private var selectedKey: String?

    private var cm: CurrencyManager { appViewModel.currencyManager }

    var body: some View {
        let points = state.cashflowPoints
        let window = state.window
        let hasData = points.contains { $0.income != 0 || $0.expense != 0 }
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "analytics.cashflow"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.periodTitle(window))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !hasData {
                ContentUnavailableView(String(localized: "common.noData"), systemImage: "chart.bar")
                    .frame(height: 200)
            } else {
                chart(points, period: window.period)
                    .frame(height: 220)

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
        .onChange(of: state.selectedPeriod) { _, _ in selectedKey = nil }
    }

    private func chart(_ points: [CashflowPoint], period: WidgetPeriod) -> some View {
        let selected = selectedKey.flatMap { key in points.first { $0.key == key } }
        let incomes = String(localized: "common.incomes")
        let expenses = String(localized: "common.expenses")
        let symbol = cm.selectedCurrency.symbol
        return Chart {
            ForEach(points) { point in
                BarMark(
                    x: .value(String(localized: "chart.period"), point.key),
                    y: .value(String(localized: "chart.amount"), display(point.income))
                )
                .foregroundStyle(by: .value("type", incomes))
                .position(by: .value("type", incomes))
                .opacity(selected == nil || selected?.key == point.key ? 1 : 0.4)

                BarMark(
                    x: .value(String(localized: "chart.period"), point.key),
                    y: .value(String(localized: "chart.amount"), display(point.expense))
                )
                .foregroundStyle(by: .value("type", expenses))
                .position(by: .value("type", expenses))
                .opacity(selected == nil || selected?.key == point.key ? 1 : 0.4)
            }

            if let selected {
                RuleMark(x: .value(String(localized: "chart.period"), selected.key))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .zIndex(-1)
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) {
                        callout(selected, period: period)
                    }
            }
        }
        .chartForegroundStyleScale([incomes: Color.income, expenses: Color.expense])
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedKey)
        .chartXAxis {
            AxisMarks(values: points.map(\.key)) { value in
                AxisValueLabel {
                    if let key = value.as(String.self), let point = points.first(where: { $0.key == key }) {
                        Text(Self.axisLabel(point, period: period))
                    }
                }
            }
        }
        .akifiCurrencyYAxis(symbol: symbol)
        .accessibilityChartDescriptor(MoneyChartDescriptor(
            title: String(localized: "analytics.cashflow"),
            summary: Self.periodTitle(state.window),
            xTitle: String(localized: "chart.period"),
            categories: points.map { Self.bucketTitle($0, period: period) },
            yTitle: String(localized: "chart.amount"),
            symbol: symbol,
            series: [
                .init(name: incomes, values: points.map { Double(truncating: display($0.income) as NSDecimalNumber) }),
                .init(name: expenses, values: points.map { Double(truncating: display($0.expense) as NSDecimalNumber) }),
            ]
        ))
    }

    /// Base → display currency, so the axis reads in the currency shown.
    private func display(_ amount: Decimal) -> Decimal {
        cm.convert(amount)
    }

    private func callout(_ point: CashflowPoint, period: WidgetPeriod) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.bucketTitle(point, period: period))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Text(CurrencyManager.signed(cm.formatTotal(point.income), prefix: "+"))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.income)
            Text(CurrencyManager.signed(cm.formatTotal(point.expense), prefix: "-"))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.expense)
        }
        .akifiChartCallout()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Labels

    private static var calendar: Calendar { AnalyticsPeriodMath.calendar() }

    private static func style() -> Date.FormatStyle {
        let cal = calendar
        return Date.FormatStyle(locale: AppLanguage.locale, calendar: cal, timeZone: cal.timeZone)
    }

    /// Short x-axis label: weekday for days of a week, «03.11» for weeks,
    /// the month for months (a single letter over a year).
    static func axisLabel(_ point: CashflowPoint, period: WidgetPeriod) -> String {
        switch period {
        case .day: point.start.formatted(style().day().month(.abbreviated))
        case .week: point.start.formatted(style().weekday(.abbreviated))
        case .month: point.start.formatted(style().day(.twoDigits).month(.twoDigits))
        case .threeMonths: point.start.formatted(style().month(.abbreviated))
        case .year: point.start.formatted(style().month(.narrow))
        }
    }

    /// Full bucket name for the callout and VoiceOver: «суббота, 29 ноября»,
    /// «24–30 нояб.», «ноябрь 2026 г.».
    static func bucketTitle(_ point: CashflowPoint, period: WidgetPeriod) -> String {
        switch AnalyticsPeriodMath.bucketUnit(for: period) {
        case .day:
            return point.start.formatted(style().weekday(.wide).day().month(.wide))
        case .weekOfYear:
            let lastDay = calendar.startOfDay(for: point.end.addingTimeInterval(-1))
            if calendar.isDate(point.start, inSameDayAs: lastDay) {
                return point.start.formatted(style().day().month(.abbreviated))
            }
            let cal = calendar
            let interval = Date.IntervalFormatStyle(locale: AppLanguage.locale, calendar: cal, timeZone: cal.timeZone)
                .day().month(.abbreviated)
            return (point.start..<lastDay).formatted(interval)
        default:
            return point.start.formatted(style().month(.wide).year())
        }
    }

    /// The selected period in words: «Сегодня, 29 нояб.», «24–30 нояб.»,
    /// «Ноябрь 2026 г.», «Сент. – нояб.», «2026».
    static func periodTitle(_ window: AnalyticsPeriodMath.Window) -> String {
        let cal = calendar
        let start = window.interval.start
        let lastDay = cal.startOfDay(for: window.interval.end.addingTimeInterval(-1))
        let range = Date.IntervalFormatStyle(locale: AppLanguage.locale, calendar: cal, timeZone: cal.timeZone)
        let text: String
        switch window.period {
        case .day:
            text = "\(String(localized: "period.today")), \(start.formatted(style().day().month(.abbreviated)))"
        case .week:
            text = (start..<lastDay).formatted(range.day().month(.abbreviated))
        case .month:
            text = start.formatted(style().month(.wide).year())
        case .threeMonths:
            text = (start..<lastDay).formatted(range.month(.abbreviated).year())
        case .year:
            text = start.formatted(style().year())
        }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
