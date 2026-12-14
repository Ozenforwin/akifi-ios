import SwiftUI

/// One subscription (redesign 2026-11-29; Mobbin: Blackbird / Orbit
/// subscription cards). A tap on a row used to open the edit form straight
/// away. Now it shows what matters first:
/// - when it charges next, and the dates after that;
/// - what it costs a year;
/// - where the charge is booked and under which category;
/// - the reminder.
/// The actions — pause, resume, archive, payment history, edit — are at
/// hand.
struct SubscriptionDetailView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @Environment(\.dismiss) private var dismiss

    let subscriptionId: String
    /// Shown when the store no longer has the row (archived elsewhere).
    let initial: SubscriptionTracker

    @State private var viewModel = SubscriptionsViewModel()
    @State private var editing = false
    @State private var showHistory = false
    @State private var confirmArchive = false
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var subscription: SubscriptionTracker {
        appViewModel.dataStore.subscriptions.first { $0.id == subscriptionId } ?? initial
    }

    private var money: SubscriptionMoney { SubscriptionMoney(currencyManager: appViewModel.currencyManager) }

    var body: some View {
        let sub = subscription
        NavigationStack {
            List {
                Section {
                    header(sub)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))

                if sub.status == .active, let next = SubscriptionDateEngine.parseDbDate(sub.nextPaymentDate) {
                    Section {
                        nextCharge(sub, next: next)
                    }
                }

                Section {
                    LabeledContent(String(localized: "subscriptions.detail.perYear"), value: yearlyText(sub))
                    LabeledContent(String(localized: "subscription.account"), value: accountName(sub))
                    LabeledContent(String(localized: "subscriptions.category"), value: categoryName(sub))
                    LabeledContent(String(localized: "subscriptions.reminder"), value: SubscriptionMoney.reminderText(sub.reminderDays))
                    if let start = SubscriptionDateEngine.parseDbDate(sub.startDate) {
                        LabeledContent(String(localized: "subscriptions.detail.since"), value: AppDateFormatters.dayMonthYear.string(from: start))
                    }
                } footer: {
                    Text(footer(sub))
                        // «Под-писка: Netflix» broke mid-word.
                        .typesettingLanguage(Locale.Language(identifier: "en"))
                }

                Section {
                    Button {
                        showHistory = true
                    } label: {
                        Label(String(localized: "subscriptions.paymentHistory"), systemImage: "list.bullet.rectangle")
                    }
                }

                Section {
                    statusActions(sub)
                }
            }
            .navigationTitle(sub.serviceName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(String(localized: "common.close"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(String(localized: "common.edit")) { editing = true }
                }
            }
            .disabled(isBusy)
            .sheet(isPresented: $editing) {
                SubscriptionFormView(subscription: sub) {
                    await appViewModel.dataStore.loadAll()
                }
            }
            .sheet(isPresented: $showHistory) {
                SubscriptionPaymentsHistoryView(subscription: sub) {
                    await appViewModel.dataStore.loadAll()
                }
            }
            .confirmationDialog(
                String(localized: "subscriptions.archive.title"),
                isPresented: $confirmArchive,
                titleVisibility: .visible
            ) {
                Button(String(localized: "subscriptions.archive.action"), role: .destructive) {
                    Task { await archive(sub) }
                }
            } message: {
                Text(String(localized: "subscriptions.archive.message \(sub.serviceName)"))
            }
            .alert(
                String(localized: "common.error"),
                isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button(String(localized: "common.ok")) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Pieces

    private func header(_ sub: SubscriptionTracker) -> some View {
        VStack(spacing: 10) {
            SubscriptionAvatar(name: sub.serviceName, color: sub.iconColor, size: 64)
            Text(sub.serviceName)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(SubscriptionMoney.perPeriod(money.amount(sub), sub.billingPeriod))
                .font(.headline)
                .monospacedDigit()
            if let converted = convertedHint(sub) {
                Text(converted)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if sub.status != .active {
                Label(sub.status.localizedName, systemImage: sub.status.systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(sub.status == .paused ? Color.warning : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color(.tertiarySystemFill)))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// «Следующее списание · через 12 дн. / суббота, 12 декабря / bar /
    /// Дальше: 12 янв., 12 февр.».
    private func nextCharge(_ sub: SubscriptionTracker, next: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "subscriptions.nextPayment"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(SubscriptionMoney.dueLabel(sub))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SubscriptionMoney.dueTint(sub))
            }
            Text(AppDateFormatters.weekdayDayMonth.string(from: next))
                .font(.title3.weight(.semibold))
            ProgressView(value: min(max(sub.cycleProgress, 0), 1))
                .tint(SubscriptionMoney.dueTint(sub))
                .accessibilityHidden(true)
            let later = laterCharges(sub, after: next)
            if !later.isEmpty {
                Text(String(format: String(localized: "subscriptions.detail.then"),
                            later.map { AppDateFormatters.dayMonth.string(from: $0) }.joined(separator: ", ")))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func statusActions(_ sub: SubscriptionTracker) -> some View {
        switch sub.status {
        case .active:
            Button {
                Task { await setStatus(.paused, sub) }
            } label: {
                Label(String(localized: "subscriptions.action.pause"), systemImage: "pause.circle")
            }
            Button(role: .destructive) {
                confirmArchive = true
            } label: {
                Label(String(localized: "subscriptions.archive.action"), systemImage: "archivebox")
            }
        case .paused:
            Button {
                Task { await setStatus(.active, sub) }
            } label: {
                Label(String(localized: "subscriptions.action.resume"), systemImage: "play.circle")
            }
            Button(role: .destructive) {
                confirmArchive = true
            } label: {
                Label(String(localized: "subscriptions.archive.action"), systemImage: "archivebox")
            }
        case .cancelled:
            Button {
                Task { await setStatus(.active, sub) }
            } label: {
                Label(String(localized: "subscriptions.action.restore"), systemImage: "arrow.uturn.backward.circle")
            }
        }
    }

    // MARK: Values

    /// «≈ 920 ₽» under a price in another currency.
    private func convertedHint(_ sub: SubscriptionTracker) -> String? {
        let base = appViewModel.dataStore.currencyContext.baseCode
        guard let code = sub.currency?.uppercased(), code != base.uppercased() else { return nil }
        let converted = NetWorthCalculator.convert(amount: sub.amount, from: code, to: base,
                                                   rates: appViewModel.dataStore.currencyContext.fxRates)
        return "≈ " + money.base(converted)
    }

    private func yearlyText(_ sub: SubscriptionTracker) -> String {
        let context = appViewModel.dataStore.currencyContext
        let yearly = BudgetMath.normalizedAmount(sub.amount, from: sub.billingPeriod, to: .yearly)
        let inBase = NetWorthCalculator.convert(amount: yearly, from: (sub.currency ?? context.baseCode).uppercased(),
                                                to: context.baseCode, rates: context.fxRates)
        return "≈ " + money.base(inBase)
    }

    private func accountName(_ sub: SubscriptionTracker) -> String {
        guard let id = sub.accountId, let account = appViewModel.dataStore.accounts.first(where: { $0.id == id }) else {
            return String(localized: "subscription.account.none")
        }
        return iconSet.title(account.icon, account.name)
    }

    private func categoryName(_ sub: SubscriptionTracker) -> String {
        guard let id = sub.categoryId, let category = appViewModel.dataStore.displayCategories.first(where: { $0.id == id }) else {
            return String(localized: "subscriptions.noCategory")
        }
        return iconSet.title(category.icon, category.name)
    }

    /// What happens on the charge day — `check-subscriptions` books the
    /// expense «Подписка: …» by itself.
    private func footer(_ sub: SubscriptionTracker) -> String {
        switch sub.status {
        case .paused: return String(localized: "subscriptions.status.footer.paused")
        case .cancelled: return String(localized: "subscriptions.status.footer.cancelled")
        case .active:
            if let id = sub.accountId, let account = appViewModel.dataStore.accounts.first(where: { $0.id == id }) {
                return String(format: String(localized: "subscriptions.autopost.account"), sub.serviceName, account.name)
            }
            return String(format: String(localized: "subscriptions.autopost.noAccount"), sub.serviceName)
        }
    }

    /// The two charges after `next`.
    private func laterCharges(_ sub: SubscriptionTracker, after next: Date) -> [Date] {
        let calendar = AppDateFormatters.localCalendar
        guard let from = calendar.date(byAdding: .day, value: 1, to: next),
              let until = calendar.date(byAdding: .year, value: 1, to: next) else { return [] }
        return Array(SubscriptionOverview.chargeDates(of: sub, from: from, until: until, calendar: calendar).prefix(2))
    }

    // MARK: Actions

    private func setStatus(_ status: SubscriptionTrackerStatus, _ sub: SubscriptionTracker) async {
        isBusy = true
        defer { isBusy = false }
        // Seeded so the status change also reschedules or cancels reminders.
        viewModel.subscriptions = [sub]
        viewModel.error = nil
        await viewModel.setStatus(status, for: sub.id)
        if let error = viewModel.error {
            HapticManager.error()
            errorMessage = error
            return
        }
        HapticManager.success()
        AnalyticsService.logSubscriptionStatusChange(to: status.rawValue)
        await appViewModel.dataStore.loadAll()
    }

    private func archive(_ sub: SubscriptionTracker) async {
        isBusy = true
        defer { isBusy = false }
        viewModel.subscriptions = [sub]
        viewModel.error = nil
        await viewModel.delete(sub)
        if let error = viewModel.error {
            HapticManager.error()
            errorMessage = error
            return
        }
        HapticManager.medium()
        await appViewModel.dataStore.loadAll()
    }
}
