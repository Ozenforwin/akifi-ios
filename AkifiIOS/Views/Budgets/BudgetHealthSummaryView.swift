import SwiftUI

/// The one summary over two or more budgets (budgets redesign 2026-11-29;
/// it replaces the «Осталось X из Y» line and the «Всего бюджетов» card
/// that repeated it). Leads with what is LEFT, like Revolut's «Left to
/// spend»: «Осталось 17 536 ₽ · из 38 000 ₽ · потрачено 20 464 ₽», a bar
/// with every budget's share, the states in words and «Можно тратить ≈ N ₽
/// в день · K дней до конца месяца». All numbers come from
/// `BudgetOverview.summary`, in the base currency.
struct BudgetHealthSummaryView: View {
    @Environment(AppViewModel.self) private var appViewModel
    let summary: BudgetOverview.Summary

    private var isOver: Bool { summary.overspent > 0 }

    /// Base-currency amount, whole units; non-breaking so large text never
    /// breaks «17 536 / ₽».
    private func money(_ kopecks: Int64) -> String {
        appViewModel.currencyManager
            .formatAmount(kopecks.displayAmount, wholeUnits: true)
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                // Over: what was spent, calmly — the overspend is the small
                // line below (device feedback 2026-11-29: «слишком агрессивно»).
                Text(isOver ? String(localized: "budget.summary.spentLabel") : String(localized: "budget.summary.left"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(money(isOver ? summary.spent : summary.remaining))
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(isOver
                     ? String(localized: "budget.summary.ofOver \(money(summary.limit)) \(money(summary.overspent))")
                     : String(localized: "budget.summary.ofSpent \(money(summary.limit)) \(money(summary.spent))"))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                SegmentedBudgetBar(segments: summary.segments)
                statusCounts
            }

            if let outlook = outlookLine {
                Text(outlook)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // As tall as its text: in a list row the amount was shrunk to fit
        // the row's first height estimate (minimumScaleFactor).
        .fixedSize(horizontal: false, vertical: true)
        .akifiCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Status counts

    /// «● 2 в норме  ● 1 близко к лимиту  ● 1 перерасход» — one text, so it
    /// wraps like a sentence on large type; the dots are the pills' colours.
    private var statusCounts: some View {
        let counts = summary.counts
        var items: [(String, Color)] = []
        if counts.overLimit > 0 { items.append((String(localized: "budget.summary.overLimit \(counts.overLimit)"), Color.overLimitSoft)) }
        if counts.nearLimit > 0 { items.append((String(localized: "budget.summary.nearLimit \(counts.nearLimit)"), .orange)) }
        if counts.warning > 0 { items.append((String(localized: "budget.summary.warning \(counts.warning)"), Color.warning)) }
        if counts.onTrack > 0 { items.append((String(localized: "budget.summary.onTrack \(counts.onTrack)"), .green)) }
        var line = Text(verbatim: "")
        for (index, item) in items.enumerated() {
            if index > 0 { line = line + Text(verbatim: "   ") }
            line = line
                + Text(Image(systemName: "circle.fill")).font(.caption2).foregroundStyle(item.1)
                + Text(verbatim: "\u{00A0}" + item.0.replacingOccurrences(of: " ", with: "\u{00A0}"))
        }
        return line
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    // MARK: - Per day

    /// «Можно тратить ≈ 3 900 ₽ в день · 2 дня до конца месяца»; just the
    /// days when nothing is left to spread.
    private var outlookLine: String? {
        var parts: [String] = []
        if summary.perDay > 0 {
            parts.append(String(localized: "budget.summary.perDay \(money(summary.perDay))"))
        }
        if let days = summary.daysLeft {
            parts.append(summary.isMonthly
                         ? String(localized: "budget.overview.daysToMonthEnd \(days)")
                         : String(localized: "budget.overview.daysToPeriodEnd \(days)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Every budget's share of all limits, each filled as far as it is spent,
/// in its status colour.
private struct SegmentedBudgetBar: View {
    let segments: [BudgetOverview.Segment]
    private let gap: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let available = max(0, geo.size.width - gap * CGFloat(max(0, segments.count - 1)))
            HStack(spacing: gap) {
                ForEach(segments, id: \.id) { segment in
                    let width = max(6, available * segment.share)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(.systemGray5))
                        Capsule()
                            // Over the limit: the soft rose, like the cards.
                            .fill(segment.filled >= 1 && segment.colorHex.uppercased() == "#EF4444" ? Color.overLimitSoft : Color(hex: segment.colorHex))
                            .frame(width: width * segment.filled)
                    }
                    .frame(width: width)
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
