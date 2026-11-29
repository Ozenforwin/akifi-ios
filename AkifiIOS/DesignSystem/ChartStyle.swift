import SwiftUI
import Charts

/// One style for every money chart (UX audit 2026-11-29: the trend had its
/// value axis on the left and the cash flow on the right, the legends said
/// «Доход» here and «Доходы» there, Net Worth / FIRE / compound interest had
/// no values on the axis at all, and no chart had Audio Graphs):
///
/// - the value axis on the **leading** edge, about four gridlines, compact
///   currency labels («50 тыс. ₽», «50K $») — `akifiCurrencyYAxis(symbol:)`;
/// - lines `.monotone` (Catmull-Rom overshoots — it dipped below zero
///   between two positive months);
/// - a touched value shows in a callout drawn over the chart
///   (`akifiChartCallout()`), never inserted above it, so the chart does
///   not move under the finger;
/// - legends say «Доходы / Расходы» (`common.incomes` / `common.expenses`);
/// - every chart carries an `accessibilityChartDescriptor`
///   (`MoneyChartDescriptor`).
enum ChartStyle {
    /// The value axis side, the same on every chart.
    static var yAxisPosition: AxisMarkPosition { .leading }
    /// Lines through data points without overshooting them.
    static var interpolation: InterpolationMethod { .monotone }
    /// Gridlines on the value axis.
    static let valueGridCount = 4
}

/// Axis label text — pure, unit-tested.
enum ChartAxisFormat {
    /// «50 тыс. ₽» in Russian, «50K $» in English, «50 mil €» in Spanish:
    /// the locale's compact number and the currency symbol after it, the
    /// way the app writes every amount.
    static func compactCurrency(_ value: Double, symbol: String, locale: Locale = AppLanguage.locale) -> String {
        let number = value.formatted(.number.notation(.compactName).locale(locale))
        return symbol.isEmpty ? number : "\(number) \(symbol)"
    }

    /// A whole amount for VoiceOver / Audio Graphs: «48 874 ₽».
    static func wholeCurrency(_ value: Double, symbol: String, locale: Locale = AppLanguage.locale) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0)).locale(locale))
        return symbol.isEmpty ? number : "\(number) \(symbol)"
    }
}

extension View {
    /// The money value axis: leading, ~4 gridlines, compact currency
    /// labels in `symbol` (the values must already be in that currency).
    func akifiCurrencyYAxis(symbol: String) -> some View {
        chartYAxis {
            AxisMarks(position: ChartStyle.yAxisPosition, values: .automatic(desiredCount: ChartStyle.valueGridCount)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(verbatim: ChartAxisFormat.compactCurrency(amount, symbol: symbol))
                    }
                }
            }
        }
    }

    /// The callout of a touched chart value: one step up the grouped
    /// palette, no material, no shadow (it sits inside a content card).
    func akifiChartCallout() -> some View {
        padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .fixedSize()
    }
}

/// A coloured dot and its series name.
struct ChartLegendItem: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Audio Graphs (VoiceOver → «Chart details») for a money chart with a
/// categorical x axis: one or more series of amounts in one currency.
struct MoneyChartDescriptor: AXChartDescriptorRepresentable {
    struct Series {
        let name: String
        /// One value per category, in `categories` order.
        let values: [Double]
        /// A line (true) or separate bars (false).
        var isContinuous = false
    }

    let title: String
    var summary: String?
    let xTitle: String
    let categories: [String]
    let yTitle: String
    /// Currency symbol of the values.
    let symbol: String
    let series: [Series]

    func makeChartDescriptor() -> AXChartDescriptor {
        let values = series.flatMap(\.values)
        let low = min(0, values.min() ?? 0)
        let high = max(values.max() ?? 0, low + 1)
        let symbol = symbol
        let xAxis = AXCategoricalDataAxisDescriptor(title: xTitle, categoryOrder: categories)
        let yAxis = AXNumericDataAxisDescriptor(
            title: yTitle,
            range: low...high,
            gridlinePositions: []
        ) { value in
            ChartAxisFormat.wholeCurrency(value, symbol: symbol)
        }
        let dataSeries = series.map { item in
            AXDataSeriesDescriptor(
                name: item.name,
                isContinuous: item.isContinuous,
                dataPoints: zip(categories, item.values).map { AXDataPoint(x: $0, y: $1) }
            )
        }
        return AXChartDescriptor(
            title: title,
            summary: summary,
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: dataSeries
        )
    }
}
