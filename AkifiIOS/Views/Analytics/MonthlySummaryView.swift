import SwiftUI

/// Income / expenses / difference of the selected period, with the change
/// against the previous period's same elapsed span (day 29 → days 1–29 of
/// the previous month), named in a caption under the tiles.
struct MonthlySummaryView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Base currency, major units (`formatTotal` converts for display and rounds per «Итоги»).
    let summary: AnalyticsPeriodMath.Summary
    let window: AnalyticsPeriodMath.Window

    var body: some View {
        let current = summary.current
        let previous = summary.previous
        let incomeChange = AnalyticsPeriodMath.changePercent(current: current.income, previous: previous.income)
        let expenseChange = AnalyticsPeriodMath.changePercent(current: current.expense, previous: previous.expense)
        // Side by side; stacked from XXXL up.
        let layout = dynamicTypeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(alignment: .leading, spacing: 12) {
            layout {
                summaryCard(
                    title: String(localized: "common.incomes"),
                    amount: current.income,
                    change: incomeChange,
                    isIncome: true
                )
                summaryCard(
                    title: String(localized: "common.expenses"),
                    amount: current.expense,
                    change: expenseChange,
                    isIncome: false
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            // «Разница» — a small row-like card.
            let difference = current.difference
            HStack {
                Text(String(localized: "analytics.net"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                // A loss reads with its minus, not only in red.
                Text(differenceText(difference))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(difference >= 0 ? Color.income : Color.expense)
            }
            .akifiCard(.compact)
            .accessibilityElement(children: .combine)

            if incomeChange != nil || expenseChange != nil {
                Text(String(localized: "analytics.compare.caption \(Self.comparisonText(window))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func differenceText(_ difference: Decimal) -> String {
        let text = appViewModel.currencyManager.formatTotal(difference)
        return CurrencyManager.signed(text, prefix: difference < 0 ? "-" : "+")
    }

    private func summaryCard(title: String, amount: Decimal, change: Int?, isIncome: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let change {
                    let color = Self.changeBadgeColor(change: change, isIncome: isIncome)
                    Label {
                        Text(verbatim: "\(abs(change))%")
                    } icon: {
                        Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    }
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.15), in: Capsule())
                    .accessibilityLabel(change >= 0
                        ? String(localized: "analytics.change.up \(abs(change))")
                        : String(localized: "analytics.change.down \(abs(change))"))
                }
            }

            Text(appViewModel.currencyManager.formatTotal(amount))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .akifiCard()
        .accessibilityElement(children: .combine)
    }

    /// Income up / expenses down is good (income colour), the opposite is
    /// bad (expense colour).
    nonisolated static func changeBadgeColor(change: Int, isIncome: Bool) -> Color {
        let isGood = isIncome ? change >= 0 : change < 0
        return isGood ? Color.income : Color.expense
    }

    /// The comparison span: «28 нояб.», «1–29 окт.», «1 янв. – 29 нояб. 2025 г.».
    static func comparisonText(_ window: AnalyticsPeriodMath.Window, locale: Locale = AppLanguage.locale) -> String {
        let calendar = AnalyticsPeriodMath.calendar()
        let start = window.comparisonInterval.start
        let lastDay = calendar.startOfDay(for: window.comparisonInterval.end.addingTimeInterval(-1))
        let thisYear = calendar.component(.year, from: window.interval.start)
        let withYear = calendar.component(.year, from: start) != thisYear
        if calendar.isDate(start, inSameDayAs: lastDay) {
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .day().month(.abbreviated)
            return withYear ? start.formatted(style.year()) : start.formatted(style)
        }
        var interval = Date.IntervalFormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day().month(.abbreviated)
        if withYear { interval = interval.year() }
        return (start..<lastDay).formatted(interval)
    }
}
