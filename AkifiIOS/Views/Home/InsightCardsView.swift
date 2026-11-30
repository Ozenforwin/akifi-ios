import SwiftUI

struct InsightCardsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @AppStorage("insightsExpanded") private var expanded = false
    /// Persistent set of insight IDs the user has dismissed.
    /// Stored as a newline-separated string so it survives relaunches.
    @AppStorage("dismissedInsights") private var dismissedRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    // Leaves the way the swipe sends it — to the left (it used
                    // to fly right after a swipe left); fades with Reduce Motion.
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity,
                        removal: .move(edge: .leading).combined(with: .opacity)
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
            withAkifiMotion(.reveal, reduceMotion: reduceMotion) { action() }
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

/// How an insight card is coloured — display only, the engine's kinds stay
/// as they are. Pure, unit-tested.
///
/// UX audit, 2026-11-29: «Крупная трата: Shopping — 12 % месячных расходов»
/// is a plain fact, yet it came on an alarm-red card. Red stays for what
/// went over (a month dearer than the last); budget and subscription
/// warnings keep amber, good news green, facts are neutral.
enum InsightTone: Equatable {
    case positive
    case caution
    case alarm
    case info

    static func of(_ kind: InsightEngine.Kind) -> InsightTone {
        switch kind {
        case .expensesTrendDown, .savingsMilestone: .positive
        case .monthMoreExpensive: .alarm
        case .bigSingleExpense: .info
        case .expensesTrendUp, .budgetWarning, .subscriptionApproaching,
             .noTransactionsRecent, .topCategoryHeavy, .subscriptionsEatBudget: .caution
        }
    }

    /// The icon tile and the sparkle.
    var color: Color {
        switch self {
        case .positive: Color.income
        case .caution: Color.warning
        case .alarm: Color.expense
        case .info: Color.accent
        }
    }

    /// The wash over the whole card; a fact gets the plain card.
    var cardTint: Color? { self == .info ? nil : color }
}

struct InsightCardView: View {
    let insight: InsightEngine.Insight
    var onDismiss: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var dragOffset: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var iconTileSize: CGFloat = 36

    /// Accessibility sizes: the tile and ✕ on a row above the text, which
    /// gets the card's whole width (at AX3 the title broke mid-word).
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    private let dismissThreshold: CGFloat = 100

    private var swipeProgress: CGFloat {
        min(1.0, abs(dragOffset) / dismissThreshold)
    }

    private var tone: InsightTone { .of(insight.kind) }

    private var emojiTile: some View {
        Text(insight.emoji)
            .font(.title3)
            .frame(width: isAccessibilitySize ? min(iconTileSize, 56) : iconTileSize,
                   height: isAccessibilitySize ? min(iconTileSize, 56) : iconTileSize)
            .background(tone.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(insight.title)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
            }
            Text(insight.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(isAccessibilitySize ? nil : 2)
        }
    }

    @ViewBuilder
    private var dismissButton: some View {
        if let onDismiss {
            Button {
                HapticManager.light()
                withAkifiMotion(.commit, reduceMotion: reduceMotion) { onDismiss() }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, -8)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "insights.dismiss"))
        }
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

            // A content card washed in the tone's colour, which also marks
            // the icon tile and the sparkle; a plain fact stays neutral.
            Group {
                if isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            emojiTile
                            Spacer(minLength: 0)
                            dismissButton
                        }
                        texts
                    }
                } else {
                    HStack(spacing: 12) {
                        emojiTile
                        texts
                        Spacer(minLength: 0)
                        // A visible way out (the swipe stays).
                        dismissButton
                    }
                }
            }
            // The tone's colour washes the whole card (a warning reads as
            // one before its text does); a plain fact stays neutral.
            .akifiCard(tint: tone.cardTint)
            .offset(x: dragOffset)
        }
        .opacity(1.0 - min(abs(dragOffset) / 400.0, 0.4))
        // UIKit-backed pan recogniser: only starts on predominantly-horizontal
        // drags and cooperates with the outer ScrollView's vertical pan.
        // Attached as a gesture, not laid over the card as a UIKit view: the
        // overlay swallowed the taps on ✕ (UX audit, 2026-11-29).
        .gesture(HorizontalPanGesture(isEnabled: onDismiss != nil) { dx in
            dragOffset = min(0, dx)
        } onEnded: { end in
            if !end.cancelled, -end.translation > dismissThreshold {
                HapticManager.light()
                // The card carries on to the left and leaves the list in
                // one movement (its removal slides left too).
                withAkifiMotion(.commit, reduceMotion: reduceMotion) {
                    dragOffset = -500
                    onDismiss?()
                }
            } else {
                withAkifiMotion(.settle, reduceMotion: reduceMotion) { dragOffset = 0 }
            }
        })
        .contextMenu {
            if let onDismiss {
                Button(role: .destructive) {
                    HapticManager.light()
                    withAkifiMotion(.commit, reduceMotion: reduceMotion) { onDismiss() }
                } label: {
                    Label(String(localized: "insights.dismiss"), systemImage: "xmark.circle")
                }
            }
        }
    }
}
