import SwiftUI
import Charts

/// Standalone compound-interest calculator. Independent of the user's
/// own data — pure "what-if" tool that takes principal, monthly
/// contribution, annual return and a horizon and draws the future-
/// value curve via `CompoundProjector`.
///
/// Defaults match the FIRE-textbook example so a first-time user sees
/// a useful curve out of the box: 100k principal, 10k/mo, 7% nominal,
/// 20 years (≈ $5.6M end value).
struct CompoundCalculatorView: View {
    @Environment(AppViewModel.self) private var appViewModel
    private var cm: CurrencyManager { appViewModel.currencyManager }

    @State private var principalText: String = "100000"
    @State private var monthlyText: String = "10000"
    @State private var annualRatePercentText: String = "7"
    @State private var years: Double = 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                inputsCard
                summaryCard
                chartCard
                contributionsCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "compound.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Inputs

    @ViewBuilder
    private var inputsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            inputRow(
                title: String(localized: "compound.input.principal"),
                placeholder: "100000",
                text: $principalText,
                trailing: cm.dataCurrency.symbol
            )
            inputRow(
                title: String(localized: "compound.input.monthly"),
                placeholder: "10000",
                text: $monthlyText,
                trailing: cm.dataCurrency.symbol
            )
            HStack {
                Text(String(localized: "compound.input.annualRate"))
                    .font(.subheadline)
                InfoTooltipButton(
                    titleKey: "compound.tooltip.annualRate.title",
                    bodyKey: "compound.tooltip.annualRate.body"
                )
                Spacer(minLength: 12)
                TextField("7", text: $annualRatePercentText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .onChange(of: annualRatePercentText) { _, newValue in
                        // 0–100 % (V2): the projection clamps anyway; the
                        // field shows the rate actually used.
                        if let value = DecimalInput.parse(newValue),
                           value > CompoundProjector.maxAnnualRatePercent {
                            annualRatePercentText = "\(CompoundProjector.maxAnnualRatePercent)"
                        }
                    }
                Text("%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(String(localized: "compound.input.years"))
                    Spacer()
                    Text(String(format: String(localized: "compound.years.format"), Int(years)))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.accent)
                }
                // Whole years without `step:` (iOS 26 draws a tick per step —
                // 40 of them read as a dotted line under the track).
                Slider(value: Binding(get: { years }, set: { years = $0.rounded() }), in: 1...40)
            }
        }
        .akifiCard()
    }

    @ViewBuilder
    private func inputRow(title: String, placeholder: String,
                          text: Binding<String>, trailing: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer(minLength: 12)
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
            Text(trailing)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .leading)
        }
    }

    // MARK: - Summary

    private var result: CompoundProjector.Result {
        CompoundProjector.project(
            principal: parseKopecks(principalText),
            monthlyContribution: parseKopecks(monthlyText),
            annualReturn: CompoundProjector.annualReturn(fromPercent: parseDecimal(annualRatePercentText)),
            years: Int(years)
        )
    }

    @ViewBuilder
    private var summaryCard: some View {
        let r = result
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "compound.summary.title"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(cm.formatAmount(r.finalValue.displayAmount))
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .minimumScaleFactor(0.55)
                .lineLimit(1)
            Text(String(format: String(localized: "compound.summary.afterFormat"),
                        Int(years)))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .akifiCard()
    }

    // MARK: - Chart

    @ViewBuilder
    private var chartCard: some View {
        let r = result
        // Plotted in the display currency, like the summary above it.
        let value: (Int64) -> Double = { Double(truncating: cm.convert($0.displayAmount) as NSDecimalNumber) }
        let symbol = cm.selectedCurrency.symbol
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "compound.chart.title"))
                .font(.headline)
            Chart(r.points) { point in
                AreaMark(
                    x: .value("year", point.year),
                    y: .value("value", value(point.value))
                )
                .interpolationMethod(ChartStyle.interpolation)
                .foregroundStyle(Color.accent.opacity(0.15))
                LineMark(
                    x: .value("year", point.year),
                    y: .value("value", value(point.value))
                )
                .interpolationMethod(ChartStyle.interpolation)
                .foregroundStyle(Color.accent)
            }
            .frame(height: 180)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel().font(.caption2)
                    AxisGridLine()
                }
            }
            // Values on the axis (it had gridlines only).
            .akifiCurrencyYAxis(symbol: symbol)
            .accessibilityChartDescriptor(MoneyChartDescriptor(
                title: String(localized: "compound.chart.title"),
                summary: cm.formatAmount(r.finalValue.displayAmount),
                xTitle: String(localized: "compound.input.years"),
                categories: r.points.map { String($0.year) },
                yTitle: String(localized: "chart.amount"),
                symbol: symbol,
                series: [.init(
                    name: String(localized: "compound.chart.title"),
                    values: r.points.map { value($0.value) },
                    isContinuous: true
                )]
            ))
        }
        .akifiCard()
    }

    // MARK: - Contributions vs growth

    @ViewBuilder
    private var contributionsCard: some View {
        let r = result
        VStack(alignment: .leading, spacing: 6) {
            row(label: String(localized: "compound.contributions"),
                value: r.totalContributions)
            Divider()
            row(label: String(localized: "compound.interest"),
                value: r.totalInterest, accent: true)
        }
        .akifiCard()
    }

    @ViewBuilder
    private func row(label: String, value: Int64, accent: Bool = false) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            Text(cm.formatAmount(value.displayAmount))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accent ? Color.income : .primary)
        }
    }

    // MARK: - Parsing

    /// Kopecks, saturated to Int64 — a 25-digit "principal" must not wrap
    /// around (`Int64(truncating:)`) into a negative balance.
    private func parseKopecks(_ text: String) -> Int64 {
        CompoundProjector.clampToInt64(parseDecimal(text) * 100)
    }

    private func parseDecimal(_ text: String) -> Decimal {
        DecimalInput.parse(text) ?? 0
    }
}
