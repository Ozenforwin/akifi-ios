import SwiftUI

struct InsightCardsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @AppStorage("insightsExpanded") private var expanded = false
    /// Persistent set of insight IDs the user has dismissed.
    /// Stored as a newline-separated string so it survives relaunches.
    @AppStorage("dismissedInsights") private var dismissedRaw = ""

    private var dismissedSet: Set<String> {
        Set(dismissedRaw.split(separator: "\n").map(String.init))
    }

    private var dataStore: DataStore { appViewModel.dataStore }

    /// Everything `InsightEngine.generate` reads. The engine is O(budgets × N)
    /// (one `BudgetMath.compute` per budget) and used to run on every Home
    /// render; now it runs once per change of any of these.
    private struct InsightsKey: Equatable {
        let revision: DerivationRevision
        let categories: ArrayIdentity<Category>
        let budgets: ArrayIdentity<Budget>
        let subscriptions: ArrayIdentity<SubscriptionTracker>
        let externalSpend: [String: ArrayIdentity<BudgetMath.ExternalSpendRow>]
        /// Week / month windows, "days since last", subscription countdowns.
        let day: String
        /// Insight copy embeds amounts formatted in the display currency.
        let displayCurrency: String
        /// The resolved budget numbers the warning reads (M8).
        let budgetMetrics: [String: String]
    }

    @State private var memo = Memo<InsightsKey, [InsightEngine.Insight]>()

    private var insights: [InsightEngine.Insight] {
        let store = dataStore
        let fmt = appViewModel.currencyManager
        // Same numbers as the Budgets tab (server when available) — the
        // warning used to redo the math locally and disagree (M8).
        let budgetMetrics = BudgetMetricsStore.shared.resolved(for: store).mapValues(\.metrics)
        let key = InsightsKey(
            revision: store.derivationRevision,
            categories: ArrayIdentity(store.categories),
            budgets: ArrayIdentity(store.budgets),
            subscriptions: ArrayIdentity(store.subscriptions),
            externalSpend: store.externalSpendByBudget.mapValues { ArrayIdentity($0) },
            day: DayKey.day(Date()),
            displayCurrency: fmt.selectedCurrency.code,
            budgetMetrics: budgetMetrics.mapValues { "\($0.utilization)|\($0.remainingDays)" }
        )
        let all = memo.value(for: key) {
            let ctx = store.currencyContext
            return InsightEngine.generate(
                InsightEngine.Input(
                    transactions: store.transactions,
                    categories: store.categories,
                    budgets: store.budgets,
                    subscriptions: store.subscriptions,
                    formatAmount: { amount in MainActor.assumeIsolated { fmt.formatAmount(amount.displayAmount) } },
                    formatAmountInCurrency: { amount, currency in
                        Self.formatInCurrency(amount: amount, currency: currency)
                    },
                    accountsById: ctx.accountsById,
                    fxRates: ctx.fxRates,
                    baseCode: ctx.baseCode,
                    externalSpendByBudget: store.externalSpendByBudget,
                    budgetMetrics: budgetMetrics
                )
            )
        }
        let skip = dismissedSet
        return all.filter { !skip.contains($0.id) }
    }

    private static let collapsedCount = 2

    var body: some View {
        let all = insights
        guard !all.isEmpty else { return AnyView(EmptyView()) }

        let visible = expanded ? all : Array(all.prefix(Self.collapsedCount))
        let remainder = max(0, all.count - visible.count)

        return AnyView(
            VStack(spacing: 8) {
                ForEach(visible) { insight in
                    InsightCardView(insight: insight, onDismiss: {
                        dismiss(insight)
                    })
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
                }

                // Both toggles are the same plain text button (the «more»
                // one used to sit on its own grey plate).
                if remainder > 0 && !expanded {
                    expandToggle(
                        title: String(localized: "insights.showMore.\(remainder)"),
                        systemImage: "chevron.down"
                    ) { expanded = true }
                } else if expanded && all.count > Self.collapsedCount {
                    expandToggle(
                        title: String(localized: "insights.showLess"),
                        systemImage: "chevron.up"
                    ) { expanded = false }
                }
            }
        )
    }

    private func expandToggle(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dismiss(_ insight: InsightEngine.Insight) {
        var set = dismissedSet
        set.insert(insight.id)
        dismissedRaw = set.joined(separator: "\n")
    }

    /// Built once: formatting is read-only after setup (safe from any
    /// thread); creating a formatter per call was the cost.
    private static let wholeFormatter = makeFormatter(fractionDigits: 0)
    private static let centsFormatter = makeFormatter(fractionDigits: 2)

    nonisolated private static func makeFormatter(fractionDigits: Int) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = fractionDigits
        formatter.minimumFractionDigits = fractionDigits
        formatter.groupingSeparator = " "
        return formatter
    }

    /// Format an amount in the subscription's own currency.
    /// Subscriptions can be in USD, EUR, RUB, etc. — rendering them all in
    /// the user's display currency would be misleading (a $100 Claude sub
    /// showing as ₽100 confuses the user).
    nonisolated static func formatInCurrency(amount: Int64, currency: String?) -> String {
        let code = (currency ?? "RUB").uppercased()
        let symbol: String = switch code {
        case "USD": "$"
        case "EUR": "€"
        case "RUB": "₽"
        case "VND": "₫"
        case "THB": "฿"
        case "IDR": "Rp"
        case "GBP": "£"
        default: code
        }
        let display = Decimal(amount) / 100
        let wholeUnits = code == "RUB" || code == "VND" || code == "THB" || code == "IDR"
        let formatter = wholeUnits ? wholeFormatter : centsFormatter
        let formatted = formatter.string(from: display as NSDecimalNumber) ?? "0"
        // Symbol placement: $/€/£/Rp prefix, others postfix.
        let prefix = (code == "USD" || code == "EUR" || code == "GBP" || code == "IDR")
        return prefix ? "\(symbol)\(formatted)" : "\(formatted) \(symbol)"
    }
}

struct InsightCardView: View {
    let insight: InsightEngine.Insight
    var onDismiss: (() -> Void)? = nil

    @State private var dragOffset: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var iconTileSize: CGFloat = 36

    private let dismissThreshold: CGFloat = 100

    private var swipeProgress: CGFloat {
        min(1.0, abs(dragOffset) / dismissThreshold)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Red "trash" indicator revealed under the card as the user swipes left.
            // Mirrors the SwiftUI List.swipeActions look used on transaction rows.
            RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous)
                .fill(Color.red.opacity(0.18 + 0.5 * swipeProgress))
                .overlay(
                    HStack {
                        Spacer()
                        Image(systemName: "trash.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .scaleEffect(0.6 + 0.6 * swipeProgress)
                            .opacity(dragOffset < -4 ? 1 : 0)
                            .padding(.trailing, 20)
                    }
                )
                .opacity(dragOffset < 0 ? 1 : 0)

            // A plain content card; the insight's kind colour (warning,
            // positive, …) tints only the icon tile and the sparkle — no
            // tinted fill, no gradient border.
            HStack(spacing: 12) {
                Text(insight.emoji)
                    .font(.title3)
                    .frame(width: iconTileSize, height: iconTileSize)
                    .background(insight.kind.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(insight.title)
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(insight.kind.color)
                            .accessibilityHidden(true)
                    }
                    Text(insight.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                // A visible way out (the swipe stays).
                if let onDismiss {
                    Button {
                        HapticManager.light()
                        withAnimation(.easeOut(duration: 0.2)) { onDismiss() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "insights.dismiss"))
                }
            }
            // The kind's colour washes the whole card (a warning reads as
            // one before its text does).
            .akifiCard(tint: insight.kind.color)
            .offset(x: dragOffset)
        }
        .opacity(1.0 - min(abs(dragOffset) / 400.0, 0.4))
        // UIKit-backed pan recogniser: only starts on predominantly-horizontal
        // drags and cooperates with the outer ScrollView's vertical pan via
        // `shouldRecognizeSimultaneouslyWith`. This is the only reliable way
        // to get swipe-to-dismiss inside a vertical scroller in SwiftUI.
        .overlay(
            HorizontalSwipeGesture(
                onChanged: { dx in
                    dragOffset = min(0, dx)
                },
                onEnded: { dx in
                    if -dx > dismissThreshold {
                        withAnimation(.easeOut(duration: 0.2)) {
                            dragOffset = -500
                        }
                        HapticManager.light()
                        onDismiss?()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            dragOffset = 0
                        }
                    }
                }
            )
            .allowsHitTesting(true)
        )
        .contextMenu {
            if let onDismiss {
                Button(role: .destructive) {
                    HapticManager.light()
                    onDismiss()
                } label: {
                    Label(String(localized: "insights.dismiss"), systemImage: "xmark.circle")
                }
            }
        }
    }
}
