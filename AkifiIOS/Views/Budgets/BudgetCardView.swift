import SwiftUI

/// One budget in the list (budgets redesign 2026-11-29). It leads with what
/// is LEFT — «Осталось 3 266 ₽ из 8 000 ₽» — then the bar with today's
/// place in the period, and one plain line: «Можно тратить 1 633 ₽ в день ·
/// 2 дня до конца». A forecast only when the current pace runs over the
/// limit. No pace jargon, no unlabeled icons.
struct BudgetCardView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Accessibility text sizes stack the rows: side by side the name broke
    /// into syllables («Gro / ceri / es»), the badge into «В нор-ме» and the
    /// amount ran over four lines (AX3, UX audit 2026-11-29).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let budget: Budget
    let metrics: BudgetMetrics
    let categories: [Category]
    /// The budget's categories as the server sees them — a partner can't
    /// load the owner's personal categories (RLS), so without these the card
    /// read «Все категории» on the partner's phone (B1).
    var serverCategories: [ServerBudgetMetrics.CategoryRef] = []
    /// A partner's latest spending may be missing (server unreachable, B5).
    var isPartial: Bool = false

    // MARK: - Shared budget members

    private var sharedMembers: [BudgetMember] {
        appViewModel.dataStore.budgetMembersByBudget[budget.id] ?? []
    }

    /// Overlapping initials circles — shown only when the budget actually
    /// has more than one member.
    private var memberAvatarStack: some View {
        HStack(spacing: -6) {
            ForEach(sharedMembers.prefix(3)) { member in
                memberInitialsCircle(member.userId)
            }
        }
        .accessibilityLabel(String(localized: "share.members"))
    }

    @ScaledMetric(relativeTo: .caption2) private var memberAvatarSize: CGFloat = 20

    private func memberInitialsCircle(_ userId: String) -> some View {
        let profile = appViewModel.dataStore.profilesMap[userId]
        let initial = String((profile?.fullName ?? profile?.email ?? "?").prefix(1)).uppercased()
        return Circle()
            .fill(Color(.systemGray4))
            .frame(width: memberAvatarSize, height: memberAvatarSize)
            .overlay {
                Text(verbatim: initial)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
            }
            .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
    }

    // MARK: - Computed Properties

    private var outlook: BudgetOverview.CardOutlook { BudgetOverview.cardOutlook(metrics) }

    /// The status colour: the server's utilization colour, the expense red
    /// once over the limit.
    private var statusColor: Color {
        // Over the limit: a soft rose — the pill and the line under the
        // headline say it, the card doesn't shout (device feedback
        // 2026-11-29: «слишком агрессивно»).
        outlook.isOver ? Color.overLimitSoft : Color(hex: metrics.progressColor)
    }

    /// (name, icon) of every budget category: local rows first, the
    /// server's for ids this phone can't see.
    private var budgetCategoryLabels: [(name: String, icon: String, color: String?)] {
        guard let catIds = budget.categories, !catIds.isEmpty else { return [] }
        let localById = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let serverById = Dictionary(serverCategories.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        return catIds.compactMap { id in
            if let local = localById[id] { return (local.name, local.icon, local.color) }
            if let remote = serverById[id.lowercased()] { return (remote.name, remote.icon ?? "", nil) }
            return nil
        }
    }

    private var categoryNames: String {
        let names = budgetCategoryLabels.map(\.name)
        return names.isEmpty ? String(localized: "budget.allCategories") : names.joined(separator: ", ")
    }

    private var categoryIcons: [(icon: String, color: String?)] {
        let icons = budgetCategoryLabels.filter { !$0.icon.isEmpty }.prefix(3).map { (icon: $0.icon, color: $0.color) }
        return icons.isEmpty ? [("📊", nil)] : icons
    }

    private var statusLabel: (text: String, color: Color) {
        switch metrics.status {
        case .onTrack: return (String(localized: "budget.status.onTrack"), .green)
        case .warning: return (String(localized: "budget.status.warning"), Color.warning)
        case .nearLimit: return (String(localized: "budget.status.nearLimit"), .orange)
        case .overLimit: return (String(localized: "budget.status.overLimit"), Color.expense)
        }
    }

    /// The window the numbers cover (D4): a 30-day rolling budget made on
    /// the 19th reads «19 окт – 17 ноя», not «Ноябрь 2026». Same window as
    /// the server and the push.
    private var periodLabel: String {
        if metrics.periodStart != .distantPast {
            return BudgetsViewModel.periodLabel(start: metrics.periodStart, end: metrics.periodEnd)
        }
        let period = BudgetMath.currentPeriod(for: budget)
        return BudgetsViewModel.periodLabel(start: period.start, end: period.end)
    }

    private var fmt: CurrencyManager { appViewModel.currencyManager }

    /// Formats `kopecks` in the **budget's** currency, not the user's
    /// display currency. With explicit `budget.currency` we want a USD
    /// budget to read as "$120 / $200" even when the user's display ccy
    /// is RUB; otherwise the card silently FX-converts and stops matching
    /// the value the user typed in. Legacy budgets (currency == nil) keep
    /// the old behavior — base-ccy amount converted to display ccy.
    /// Rendered without cents: against a monthly limit the fractional part
    /// is noise, and "2 916 653 ₫ из 3 000 000 ₫" has to stay readable.
    /// Non-breaking spaces: large text broke «3 266 / ₽» across lines.
    private func budgetFmt(_ kopecks: Int64) -> String {
        let text: String
        if let raw = budget.currency,
           let code = Currency(code: raw.uppercased()) {
            text = fmt.formatInCurrency(abs(kopecks).displayAmount, currency: code, wholeUnits: true)
        } else {
            text = fmt.formatAmount(kopecks.displayAmount, wholeUnits: true)
        }
        return text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    // MARK: - Lines

    /// «Осталось 3 266 ₽» / over the limit, calmly: «Потрачено 6 344 684 ₫».
    private var headlineText: String {
        outlook.isOver
            ? String(localized: "budget.card.spent \(budgetFmt(metrics.spent))")
            : String(localized: "budget.card.left \(budgetFmt(outlook.amount))")
    }

    /// «из 8 000 ₽».
    private var limitText: String {
        String(localized: "budget.card.of \(budgetFmt(metrics.effectiveLimit))")
    }

    /// «● сверх лимита 3 344 684 ₫» — small, under the headline.
    private var overLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(Color.overLimitSoft)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(String(localized: "budget.card.overBy \(budgetFmt(outlook.amount))"))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    /// The plain line under the bar: «Можно тратить 1 633 ₽ в день · 2 дня
    /// до конца», «Лимит исчерпан · …», «Каждая новая трата увеличит
    /// перерасход · …». Nil when there is nothing to say (a finished period
    /// with money left).
    private func outlookLine(separator: String) -> String? {
        var parts: [String] = []
        if outlook.isOver {
            // What comes next, not a reproach («Каждая новая трата
            // увеличит перерасход» read as scolding).
            if let days = outlook.daysLeft {
                return budget.billingPeriod == .custom
                    ? String(localized: "budget.card.periodEndsIn \(days)")
                    : String(localized: "budget.card.renewsIn \(days)")
            }
            return nil
        } else if outlook.isSpentOut {
            parts.append(String(localized: "budget.card.spentOut"))
        } else if let perDay = outlook.perDay {
            parts.append(String(localized: "budget.card.perDay \(budgetFmt(perDay))"))
        }
        if let days = outlook.daysLeft {
            parts.append(String(localized: "budget.card.daysToEnd \(days)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }

    /// «При таком темпе к концу ≈ 9 100 ₽ — на 1 100 ₽ больше лимита».
    private var forecastText: String? {
        guard let projected = outlook.projectedSpend, let overrun = outlook.projectedOverrun else { return nil }
        return String(localized: "budget.card.forecast \(budgetFmt(projected)) \(budgetFmt(overrun))")
    }

    // MARK: - Accessibility

    /// The card in the words it shows: name, status, what is left (or
    /// over), what is spent, the per-day line, the forecast, the reserve.
    private var accessibilityDescription: String {
        var parts = [budget.name, statusLabel.text, "\(headlineText) \(limitText)",
                     String(localized: "budget.card.spent \(budgetFmt(metrics.spent))")]
        if let line = outlookLine(separator: ", ") { parts.append(line) }
        if let forecastText { parts.append(forecastText) }
        if metrics.subscriptionCommitted > 0 {
            parts.append(String(localized: "budget.card.subscriptions \(budgetFmt(metrics.subscriptionCommitted))"))
        }
        if isPartial {
            parts.append(String(localized: "budget.partial.hint"))
        }
        return parts.joined(separator: ". ")
    }

    // MARK: - Body

    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    /// «Продукты · 1–30 ноя»; just the period when the category repeats the
    /// name («Groceries · Groceries»).
    private var subtitle: String {
        BudgetOverview.cardSubtitle(name: budget.name, categoryNames: categoryNames, period: periodLabel)
    }

    private var nameText: some View {
        Text(budget.name)
            .font(.body.weight(.semibold))
    }

    private var iconText: some View {
        HStack(spacing: iconSet == .emoji ? 0 : 4) {
            ForEach(Array(categoryIcons.enumerated()), id: \.offset) { _, item in
                EntityIcon(item.icon, hex: item.color ?? metrics.progressColor, .title3)
            }
        }
        .accessibilityHidden(true)
    }

    // Status pill — foreground uses .primary for contrast
    private var statusPill: some View {
        Text(statusLabel.text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(statusLabel.color.opacity(0.15))
            .clipShape(Capsule())
    }

    /// Header: category icons + name + «категории · период», the members of
    /// a shared budget and the status pill. On accessibility sizes the pill
    /// moves under the title and every line gets the full width.
    @ViewBuilder
    private var header: some View {
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    iconText
                    nameText
                }
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    statusPill
                    if sharedMembers.count > 1 {
                        memberAvatarStack
                    }
                }
            }
        } else {
            HStack(spacing: 10) {
                iconText

                VStack(alignment: .leading, spacing: 2) {
                    nameText
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                // Overlapping member avatars for shared budgets
                if sharedMembers.count > 1 {
                    memberAvatarStack
                }

                statusPill
            }
        }
    }

    /// «Осталось 3 266 ₽ из 8 000 ₽» — the first part in the status colour.
    @ViewBuilder
    private var headline: some View {
        let amount = Text(headlineText)
            .font(.title3.weight(.semibold))
            .monospacedDigit()
            // Readable shade: #22C55E on white was 2.3:1 (the bar keeps it).
            .foregroundStyle(outlook.isOver ? Color.primary : Color.readableText(statusColor))
        let limit = Text(limitText)
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                amount
                limit
            }
        } else {
            amount + Text(verbatim: " ") + limit
        }
    }

    /// Spent, the subscriptions' reserve after it, and today's place in the
    /// period (the bar left of the marker is the plan so far).
    private var progressBar: some View {
        let spentFraction = min(max(CGFloat(metrics.utilization) / 100, 0), 1)
        let reservedFraction = metrics.effectiveLimit > 0
            ? min(CGFloat(metrics.subscriptionCommitted) / CGFloat(metrics.effectiveLimit), 1)
            : 0
        return GeometryReader { geo in
            let spentWidth = geo.size.width * spentFraction
            let reservedWidth = min(geo.size.width - spentWidth, geo.size.width * reservedFraction)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.systemGray5))

                HStack(spacing: 0) {
                    Capsule()
                        .fill(statusColor)
                        .frame(width: spentWidth)
                        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: metrics.utilization)

                    if metrics.subscriptionCommitted > 0 && reservedWidth > 0 {
                        Capsule()
                            .fill(Color.budget.opacity(0.35))
                            .frame(width: reservedWidth)
                            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: metrics.subscriptionCommitted)
                    }
                }

                if let today = outlook.today {
                    // A gap in the card's colour keeps the tick readable
                    // over the filled part.
                    Capsule()
                        .fill(Color.primary.opacity(0.6))
                        .frame(width: 2, height: 18)
                        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)).padding(-1.5))
                        .offset(x: min(max(geo.size.width * today - 1, 0), geo.size.width - 2))
                }
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    /// «сегодня» under the marker, kept inside the card's edges.
    @ViewBuilder
    private var todayLabel: some View {
        if let today = outlook.today {
            MarkerLabelLayout(fraction: today) {
                Text(String(localized: "budget.card.today"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            // Tucked under the tick (it reaches 4 pt below the bar).
            .padding(.top, -3)
            .accessibilityHidden(true)
        }
    }

    /// The reserve row is the bar's legend for its light part: «Резерв на
    /// подписки: 1 200 ₽ · свободно 3 000 ₽».
    @ViewBuilder
    private var subscriptionsRow: some View {
        if metrics.subscriptionCommitted > 0 {
            let swatch = RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.budget.opacity(0.35))
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            let committed = Text(String(localized: "budget.card.subscriptions \(budgetFmt(metrics.subscriptionCommitted))"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            let free = Text(String(localized: "budget.card.free \(budgetFmt(metrics.freeRemaining))"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        swatch
                        committed
                    }
                    free
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    swatch
                    committed
                    Spacer(minLength: 8)
                    free
                }
                .monospacedDigit()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            VStack(alignment: .leading, spacing: 10) {
                headline
                if outlook.isOver { overLine }
                progressBar
                todayLabel
            }

            if let line = outlookLine(separator: " · ") {
                Text(line)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if let forecastText {
                // Primary, not amber: amber text on the card is too faint
                // to read; the bar and the pill already carry the colour.
                Text(forecastText)
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            subscriptionsRow

            if isPartial {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(localized: "budget.partial.hint",
                                defaultValue: "Траты участников могут быть неполными — нет связи с сервером"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // As tall as its text: inside a list row's button the lines were
        // cut to one («15 730 ₽ из…») on accessibility sizes.
        .fixedSize(horizontal: false, vertical: true)
        // Plain content card. Status is carried by the pill, the bar and
        // the lines — no status-tinted fill, material or shadow.
        .akifiCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint(String(localized: "budget.accessibility.swipeToEdit"))
        // No menu of its own: the list's menu (Изменить / Поделиться /
        // Архивировать) is the one that works — this one had empty buttons
        // and covered it.
    }
}

/// Places its one subview centred at `fraction` of the width, clamped to
/// the edges — the «сегодня» label under the bar's marker.
private struct MarkerLabelLayout: Layout {
    let fraction: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let size = label.sizeThatFits(.unspecified)
        let centre = bounds.minX + bounds.width * fraction
        let x = min(max(centre - size.width / 2, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        label.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(size))
    }
}
