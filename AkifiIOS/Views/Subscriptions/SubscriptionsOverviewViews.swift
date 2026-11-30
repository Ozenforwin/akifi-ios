import SwiftUI

// The «Подписки» segment's pieces (redesign 2026-11-29, Mobbin: Rocket
// Money's «Coming up» week, Plum's month overview, Orbit's yearly total and
// soonest-first groups): a summary card, the next seven days, and rows that
// say when, how often and where each subscription charges.

// MARK: - Money and labels

/// How the subscription screens print amounts and dates.
@MainActor
struct SubscriptionMoney {
    let currencyManager: CurrencyManager

    /// A base-currency total (kopecks), whole units.
    func base(_ kopecks: Int64) -> String {
        currencyManager.formatAmount(kopecks.displayAmount, wholeUnits: true)
    }

    /// The subscription's own price in its own currency — «799 ₽», «$9.99».
    func amount(_ sub: SubscriptionTracker) -> String {
        amount(sub.amount, currency: sub.currency)
    }

    func amount(_ kopecks: Int64, currency code: String?) -> String {
        let currency = code.flatMap { Currency(code: $0.uppercased()) } ?? currencyManager.dataCurrency
        return currencyManager.formatInCurrency(kopecks.displayAmount, currency: currency, wholeUnits: kopecks % 100 == 0)
    }

    /// «799 ₽ в месяц».
    static func perPeriod(_ amount: String, _ period: BillingPeriod) -> String {
        let format = switch period {
        case .weekly: String(localized: "subscriptions.per.weekly")
        case .monthly: String(localized: "subscriptions.per.monthly")
        case .quarterly: String(localized: "subscriptions.per.quarterly")
        case .yearly: String(localized: "subscriptions.per.yearly")
        case .custom: String(localized: "subscriptions.per.custom")
        }
        return String(format: format, amount)
    }

    /// «Ежемесячно».
    static func periodName(_ period: BillingPeriod) -> String {
        switch period {
        case .weekly: String(localized: "period.weekly")
        case .monthly: String(localized: "period.monthly")
        case .quarterly: String(localized: "period.quarterly")
        case .yearly: String(localized: "period.yearly")
        case .custom: String(localized: "period.custom")
        }
    }

    /// «через 5 дн.», «Сегодня», «просрочено на 2 дн.».
    static func dueLabel(_ sub: SubscriptionTracker) -> String {
        if sub.isOverdue { return String(localized: "subscriptions.overdue.\(sub.daysOverdue)") }
        let days = sub.daysRemaining
        return days == 0 ? String(localized: "subscriptions.today") : String(localized: "subscriptions.inDays.\(days)")
    }

    /// Red when it is (nearly) due, amber within a week.
    static func dueColor(_ sub: SubscriptionTracker) -> Color {
        if sub.isOverdue || sub.daysRemaining <= 2 { return Color.expense }
        if sub.daysRemaining <= 7 { return Color.warning }
        return .secondary
    }

    /// The same, with the accent instead of grey (a bar, a highlight).
    static func dueTint(_ sub: SubscriptionTracker) -> Color {
        if sub.isOverdue || sub.daysRemaining <= 2 { return Color.expense }
        if sub.daysRemaining <= 7 { return Color.warning }
        return Color.accent
    }

    /// The reminder choices of the form: «В день списания», «За 3 дня».
    static let reminderChoices = [0, 1, 2, 3, 5, 7, 14, 30]

    static func reminderText(_ days: Int) -> String {
        switch days {
        case 0: String(localized: "subscriptions.onChargeDay")
        case 1: String(localized: "subscriptions.daysBefore.1")
        case 2: String(localized: "subscriptions.daysBefore.2")
        case 3: String(localized: "subscriptions.daysBefore.3")
        case 5: String(localized: "subscriptions.daysBefore.5")
        case 7: String(localized: "subscriptions.daysBefore.7")
        case 14: String(localized: "subscriptions.daysBefore.14")
        default: String(localized: "subscriptions.daysBefore.30")
        }
    }
}

// MARK: - Avatar

/// The service's initial on its colour.
struct SubscriptionAvatar: View {
    let name: String
    let color: String?
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(Color(hex: color ?? "#60A5FA"))
            .frame(width: size, height: size)
            .overlay {
                Text(initial)
                    .font(size >= 56 ? .title2.weight(.bold) : .subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }

    private var initial: String {
        String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
    }
}

// MARK: - Summary

/// «В месяц 3 098 ₽ · 3 подписки · ≈ 37 176 ₽ в год», and this month:
/// charged vs still to come.
struct SubscriptionsSummaryCard: View {
    let overview: SubscriptionOverview
    let money: SubscriptionMoney
    var today = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "subscriptions.perMonth"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(money.base(overview.monthlyBase))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(localized: "subscriptions.summary.count.\(overview.activeCount)"))
                        .font(.subheadline.weight(.semibold))
                    Text(String(format: String(localized: "subscriptions.summary.perYear"), money.base(overview.yearlyBase)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
                .padding(.top, 2)
            }

            if overview.monthTotalBase > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(overview.monthChargedBase), total: Double(max(overview.monthTotalBase, 1)))
                        .tint(Color.accent)
                        .accessibilityHidden(true)
                    Text(monthLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .akifiCard()
        .accessibilityElement(children: .combine)
    }

    /// «Ноябрь: списано 1 199 ₽ · осталось 748 ₽».
    private var monthLine: String {
        let month = AppDateFormatters.monthName.string(from: today).capitalized(with: AppLanguage.locale)
        return String(format: String(localized: "subscriptions.summary.month"),
                      month, money.base(overview.monthChargedBase), money.base(overview.monthUpcomingBase))
    }
}

// MARK: - The next seven days

/// Today and the six days after it, a dot per charge in the service's colour.
struct SubscriptionsWeekStrip: View {
    let week: [SubscriptionOverview.Day]
    let subscriptions: [String: SubscriptionTracker]
    let money: SubscriptionMoney

    private var total: Int64 { week.reduce(0) { $0 + $1.totalBase } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "subscriptions.week.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(total > 0 ? money.base(total) : String(localized: "subscriptions.week.empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 0) {
                ForEach(Array(week.enumerated()), id: \.element.id) { index, day in
                    dayCell(day, isToday: index == 0)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .akifiCard()
    }

    private func dayCell(_ day: SubscriptionOverview.Day, isToday: Bool) -> some View {
        let subs = day.subscriptionIds.compactMap { subscriptions[$0] }
        return VStack(spacing: 6) {
            Text(AppDateFormatters.weekdayShort.string(from: day.date))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(AppDateFormatters.dayOfMonth.string(from: day.date))
                .font(.subheadline.weight(subs.isEmpty ? .regular : .bold))
                .monospacedDigit()
                .foregroundStyle(isToday ? Color.accent : .primary)
                .frame(width: 34, height: 34)
                .background {
                    if isToday { Circle().fill(Color.accent.opacity(0.14)) }
                }
            HStack(spacing: 3) {
                ForEach(subs.prefix(3), id: \.id) { sub in
                    Circle()
                        .fill(Color(hex: sub.iconColor ?? "#60A5FA"))
                        .frame(width: 6, height: 6)
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dayLabel(day, subs: subs))
    }

    /// «28 ноября: iCloud+, 99 ₽» / «28 ноября: списаний нет».
    private func dayLabel(_ day: SubscriptionOverview.Day, subs: [SubscriptionTracker]) -> String {
        let date = AppDateFormatters.dayMonthLong.string(from: day.date)
        guard !subs.isEmpty else { return "\(date): \(String(localized: "subscriptions.week.empty"))" }
        return "\(date): \(subs.map(\.serviceName).joined(separator: ", ")), \(money.base(day.totalBase))"
    }
}

// MARK: - Row

/// Name, «28 нояб. · 🎬 Подписки» (the period when not monthly), the price
/// and how soon it charges.
struct SubscriptionListRowView: View {
    let subscription: SubscriptionTracker
    let nextDate: Date?
    let categoryName: String?
    let money: SubscriptionMoney

    var body: some View {
        HStack(spacing: 12) {
            SubscriptionAvatar(name: subscription.serviceName, color: subscription.iconColor)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(subscription.serviceName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if subscription.status != .active {
                        Image(systemName: subscription.status.systemImage)
                            .font(.caption)
                            .foregroundStyle(subscription.status == .paused ? Color.warning : .secondary)
                            .accessibilityLabel(subscription.status.localizedName)
                    }
                }
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(money.amount(subscription))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                if subscription.status == .active {
                    Text(SubscriptionMoney.dueLabel(subscription))
                        .font(.footnote)
                        .foregroundStyle(SubscriptionMoney.dueColor(subscription))
                }
            }
        }
        .akifiCard(.compact)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        var parts: [String] = []
        if subscription.status == .active, let nextDate {
            parts.append(AppDateFormatters.dayMonth.string(from: nextDate))
        }
        // Most are monthly: the period only when it isn't.
        if subscription.billingPeriod != .monthly {
            parts.append(SubscriptionMoney.periodName(subscription.billingPeriod).lowercased(with: AppLanguage.locale))
        }
        if let categoryName { parts.append(categoryName) }
        return parts.joined(separator: " · ")
    }
}

/// A group heading with its total: «Скоро · 747 ₽».
struct SubscriptionGroupHeader: View {
    let title: String
    let total: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let total {
                Text(total)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
