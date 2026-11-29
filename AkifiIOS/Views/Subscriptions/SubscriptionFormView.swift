import SwiftUI

/// Adds a subscription or edits one — one form for both (UX audit
/// 2026-11-29: creating and editing were two forms with different labels).
/// Editing adds the status, the payment history and keeps the dates.
///
/// Redesign 2026-11-29 («форму подписок посмотреть насколько удобная»):
/// - a live preview: «799 ₽ в месяц · ≈ 9 588 ₽ в год»;
/// - popular services fill the name, colour and a category;
/// - amount and currency share one row, and the period is a segmented
///   control;
/// - the dates after the next charge are shown;
/// - the form says what happens on the charge day: `check-subscriptions`
///   books the expense «Подписка: …» by itself.
struct SubscriptionFormView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    /// nil = a new subscription.
    let subscription: SubscriptionTracker?
    /// After a successful save, before the form closes (reload the data).
    let onSaved: () async -> Void

    init(subscription: SubscriptionTracker? = nil, onSaved: @escaping () async -> Void) {
        self.subscription = subscription
        self.onSaved = onSaved
    }

    @State private var viewModel = SubscriptionsViewModel()

    @State private var name = ""
    @State private var amountText = ""
    @State private var period: BillingPeriod = .monthly
    @State private var selectedCurrency: CurrencyCode = .rub
    @State private var selectedColor = "#60A5FA"
    @State private var reminderDays: Int = 1
    @State private var selectedCategoryId: String?
    @State private var selectedAccountId: String?
    @State private var status: SubscriptionTrackerStatus = .active
    @State private var isSaving = false

    @State private var specifyLastPayment = false
    @State private var lastPaymentDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var nextPaymentDate: Date = SubscriptionDateEngine.nextPaymentDate(
        from: Calendar.current.startOfDay(for: Date()), period: .monthly
    )
    @State private var nextManuallyEdited = false
    @State private var errorMessage: String?
    @State private var showHistory = false
    @State private var didPrefill = false
    /// The category was picked by hand (or came with the subscription): the
    /// name no longer suggests one.
    @State private var categoryChosen = false

    private let colors = ["#60A5FA", "#4ADE80", "#F472B6", "#FBBF24", "#A78BFA", "#FB923C", "#F87171", "#34D399"]

    private var isEditing: Bool { subscription != nil }

    private var expenseCategories: [Category] {
        appViewModel.dataStore.displayCategories.filter { $0.type == .expense }
    }

    private var accounts: [Account] {
        appViewModel.dataStore.accounts
    }

    /// The amount in kopecks, nil while it isn't a positive number.
    /// «1 500,75», «4.99» and «299» all parse (`DecimalInput`).
    private var amountKopecks: Int64? {
        guard let kopecks = DecimalInput.kopecks(amountText), kopecks > 0 else { return nil }
        return kopecks
    }

    /// Typed something that isn't an amount: say so under the field — an
    /// unparsable amount used to make «Сохранить» silently do nothing.
    private var showsAmountError: Bool {
        !amountText.trimmingCharacters(in: .whitespaces).isEmpty && amountKopecks == nil
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && amountKopecks != nil && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                if !isEditing {
                    Section {
                        presets
                    } header: {
                        Text(String(localized: "subscriptions.form.popular"))
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField(String(localized: "subscriptions.serviceName"), text: $name)
                        .textInputAutocapitalization(.words)
                    HStack(spacing: 12) {
                        TextField(String(localized: "common.amount"), text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        ActiveCurrencyPicker(selection: $selectedCurrency)
                    }
                    .frame(minHeight: 44)
                    // The separator under the row starts at its edge, not
                    // under the currency.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    if showsAmountError {
                        Label(String(localized: "subscriptions.amount.invalid"), systemImage: "exclamationmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(Color.expense)
                    }

                    // User-action bindings, NOT .onChange: onChange also fires
                    // on programmatic assignments (prefill/recalc), which used
                    // to permanently latch nextManuallyEdited and freeze the
                    // auto-recalc of the next payment date.
                    Picker(String(localized: "subscriptions.period"), selection: Binding(
                        get: { period },
                        set: { period = $0; recalcNextIfAuto() }
                    ).withHaptic()) {
                        Text(String(localized: "billingPeriod.weekly")).tag(BillingPeriod.weekly)
                        Text(String(localized: "billingPeriod.monthly")).tag(BillingPeriod.monthly)
                        Text(String(localized: "billingPeriod.quarterly")).tag(BillingPeriod.quarterly)
                        Text(String(localized: "billingPeriod.yearly")).tag(BillingPeriod.yearly)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(String(localized: "subscriptions.subscription"))
                }

                Section {
                    DatePicker(
                        String(localized: "subscriptions.nextPayment"),
                        selection: Binding(
                            get: { nextPaymentDate },
                            set: { nextPaymentDate = $0; nextManuallyEdited = true }
                        ),
                        displayedComponents: .date
                    )
                    Toggle(String(localized: "subscriptions.specifyLastPayment"), isOn: Binding(
                        get: { specifyLastPayment },
                        set: { specifyLastPayment = $0; recalcNextIfAuto() }
                    ))
                    if specifyLastPayment {
                        DatePicker(
                            String(localized: "subscriptions.lastPayment"),
                            selection: Binding(
                                get: { lastPaymentDate },
                                set: { lastPaymentDate = $0; recalcNextIfAuto() }
                            ),
                            displayedComponents: .date
                        )
                    }
                } header: {
                    Text(String(localized: "subscriptions.form.charges"))
                } footer: {
                    Text(datesFooter)
                }

                Section {
                    Picker(String(localized: "subscription.account"), selection: $selectedAccountId) {
                        Text(String(localized: "subscription.account.none")).tag(String?.none)
                        ForEach(accounts, id: \.id) { account in
                            Text("\(account.icon) \(account.name)").tag(String?(account.id))
                        }
                    }
                    Picker(String(localized: "subscriptions.category"), selection: Binding(
                        get: { selectedCategoryId },
                        set: { selectedCategoryId = $0; categoryChosen = true }
                    )) {
                        Text(String(localized: "subscriptions.noCategory")).tag(String?.none)
                        ForEach(expenseCategories, id: \.id) { cat in
                            Text("\(cat.icon) \(cat.name)").tag(String?(cat.id))
                        }
                    }
                } header: {
                    Text(String(localized: "subscriptions.form.where"))
                } footer: {
                    Text(autopostFooter)
                        // «Под-писка: Netflix» broke mid-word.
                        .typesettingLanguage(Locale.Language(identifier: "en"))
                }

                if isEditing {
                    Section {
                        Picker(String(localized: "subscriptions.status"), selection: $status.withHaptic()) {
                            Text(String(localized: "subscriptions.status.active")).tag(SubscriptionTrackerStatus.active)
                            Text(String(localized: "subscriptions.status.paused")).tag(SubscriptionTrackerStatus.paused)
                            Text(String(localized: "subscriptions.status.cancelled")).tag(SubscriptionTrackerStatus.cancelled)
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        Text(statusFooter(status))
                    }

                    Section {
                        Button {
                            showHistory = true
                        } label: {
                            HStack {
                                Label(String(localized: "subscriptions.paymentHistory"), systemImage: "list.bullet.rectangle")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                                    .font(.footnote)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }

                Section(String(localized: "subscriptions.reminder")) {
                    Picker(String(localized: "subscriptions.remind"), selection: $reminderDays) {
                        ForEach(SubscriptionMoney.reminderChoices, id: \.self) { days in
                            Text(SubscriptionMoney.reminderText(days)).tag(days)
                        }
                    }
                }

                Section(String(localized: "common.color")) {
                    HStack(spacing: 0) {
                        ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                            Button {
                                HapticManager.selection()
                                selectedColor = color
                            } label: {
                                Circle()
                                    .fill(Color(hex: color))
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if selectedColor == color {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "common.color"))
                            .accessibilityValue(Text(verbatim: "\(index + 1)"))
                            .accessibilityAddTraits(selectedColor == color ? .isSelected : [])
                        }
                    }
                }
            }
            // Editing: the service's name — «Изменить подписку» was cut off between
            // the two toolbar buttons.
            .navigationTitle(subscription?.serviceName ?? String(localized: "subscriptions.new"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? String(localized: "common.save") : String(localized: "common.add")) {
                        Task { await save() }
                    }
                    .disabled(!canSave)
                }
            }
            .onAppear(perform: prefill)
            // A typed name suggests a category until one is picked.
            .onChange(of: name) { _, newName in
                guard !categoryChosen else { return }
                selectedCategoryId = MerchantCategoryGuess.categoryId(merchant: newName, categories: expenseCategories)
            }
            .sheet(isPresented: $showHistory) {
                if let subscription {
                    SubscriptionPaymentsHistoryView(subscription: subscription) {
                        await onSaved()
                    }
                }
            }
            .alert(
                String(localized: "common.error"),
                isPresented: .init(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button(String(localized: "common.ok")) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Preview and presets

    /// The subscription as it will look: «Netflix / 799 ₽ в месяц · ≈ 9 588 ₽
    /// в год».
    private var preview: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 14) {
            SubscriptionAvatar(name: trimmed.isEmpty ? "?" : trimmed, color: selectedColor, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(trimmed.isEmpty ? String(localized: "subscriptions.new") : trimmed)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(trimmed.isEmpty ? .secondary : .primary)
                    .lineLimit(2)
                if let costLine {
                    Text(costLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// «799 ₽ в месяц · ≈ 9 588 ₽ в год» once the amount reads.
    private var costLine: String? {
        guard let amountKopecks else { return nil }
        let money = SubscriptionMoney(currencyManager: appViewModel.currencyManager)
        let price = SubscriptionMoney.perPeriod(money.amount(amountKopecks, currency: selectedCurrency.code), period)
        guard period != .yearly else { return price }
        let yearly = BudgetMath.normalizedAmount(amountKopecks, from: period, to: .yearly)
        let perYear = String(format: String(localized: "subscriptions.summary.perYear"),
                             appViewModel.currencyManager.formatInCurrency(yearly.displayAmount, currency: selectedCurrency, wholeUnits: true))
        return "\(price) · \(perYear)"
    }

    /// Popular services: a tap fills the name, the colour and a category.
    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SubscriptionPreset.all) { preset in
                    Button {
                        HapticManager.selection()
                        name = preset.name
                        selectedColor = preset.color
                        if !categoryChosen {
                            selectedCategoryId = MerchantCategoryGuess.categoryId(merchant: preset.name, categories: expenseCategories)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: preset.color))
                                .frame(width: 10, height: 10)
                            Text(preset.name)
                                .font(.subheadline)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(name == preset.name ? Color(hex: preset.color).opacity(0.18) : Color(.tertiarySystemFill)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(name == preset.name ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// «Дальше: 29 янв., 28 февр.» — the schedule after the next charge.
    private var datesFooter: String {
        let calendar = AppDateFormatters.localCalendar
        let next = calendar.startOfDay(for: nextPaymentDate)
        var dates: [Date] = []
        var date = next
        for _ in 0..<2 {
            date = SubscriptionDateEngine.firstChargeDate(after: date, anchor: next, period: period, calendar: calendar)
            dates.append(date)
        }
        let then = String(format: String(localized: "subscriptions.detail.then"),
                          dates.map { AppDateFormatters.dayMonth.string(from: $0) }.joined(separator: ", "))
        return "\(then)\n\(String(localized: "subscriptions.autoCalculated"))"
    }

    /// What happens on the charge day.
    private var autopostFooter: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return String(localized: "subscriptions.autopost.generic") }
        if let id = selectedAccountId, let account = accounts.first(where: { $0.id == id }) {
            return String(format: String(localized: "subscriptions.autopost.account"), trimmed, account.name)
        }
        return String(format: String(localized: "subscriptions.autopost.noAccount"), trimmed)
    }

    /// Recomputes the next payment date from the last-payment anchor (or
    /// today) unless the user has explicitly overridden it by touching the
    /// next-payment picker.
    private func recalcNextIfAuto() {
        guard !nextManuallyEdited else { return }
        let base = specifyLastPayment ? lastPaymentDate : Calendar.current.startOfDay(for: Date())
        nextPaymentDate = SubscriptionDateEngine.nextPaymentDate(from: base, period: period)
    }

    private func statusFooter(_ status: SubscriptionTrackerStatus) -> String {
        switch status {
        case .active: return String(localized: "subscriptions.status.footer.active")
        case .paused: return String(localized: "subscriptions.status.footer.paused")
        case .cancelled: return String(localized: "subscriptions.status.footer.cancelled")
        }
    }

    private func prefill() {
        guard let subscription, !didPrefill else { return }
        didPrefill = true
        name = subscription.serviceName
        amountText = "\(subscription.amount.displayAmount)"
        period = subscription.billingPeriod
        selectedColor = subscription.iconColor ?? "#60A5FA"
        reminderDays = subscription.reminderDays
        selectedCategoryId = subscription.categoryId
        categoryChosen = true
        selectedAccountId = subscription.accountId
        status = subscription.status
        if let cur = subscription.currency, let code = Currency(code: cur.uppercased()) {
            selectedCurrency = code
        }
        if let lastStr = subscription.lastPaymentDate,
           let lastDate = SubscriptionDateEngine.parseDbDate(lastStr) {
            specifyLastPayment = true
            lastPaymentDate = lastDate
        }
        if let nextStr = subscription.nextPaymentDate,
           let nextDate = SubscriptionDateEngine.parseDbDate(nextStr) {
            nextPaymentDate = nextDate
        } else {
            nextPaymentDate = SubscriptionDateEngine.nextPaymentDate(
                from: lastPaymentDate, period: period
            )
        }
    }

    private func save() async {
        guard !isSaving, let amountCents = amountKopecks else { return }
        isSaving = true
        defer { isSaving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let last: Date? = specifyLastPayment ? lastPaymentDate : nil

        let saved: Bool
        if let subscription {
            // Seed the VM with this subscription so the update can
            // reschedule its notifications.
            viewModel.subscriptions = [subscription]
            saved = await viewModel.update(
                id: subscription.id,
                name: trimmedName,
                amount: amountCents,
                period: period,
                color: selectedColor,
                currency: selectedCurrency.code,
                reminderDays: reminderDays,
                lastPaymentDate: last,
                nextPaymentDate: nextPaymentDate,
                status: status,
                categoryId: selectedCategoryId,
                accountId: selectedAccountId
            )
            if saved, status != subscription.status {
                AnalyticsService.logSubscriptionStatusChange(to: status.rawValue)
            }
        } else {
            saved = await viewModel.create(
                name: trimmedName, amount: amountCents, period: period, color: selectedColor,
                currency: selectedCurrency.code, reminderDays: reminderDays,
                lastPaymentDate: last, nextPaymentDate: nextPaymentDate,
                categoryId: selectedCategoryId,
                accountId: selectedAccountId
            )
        }

        guard saved else {
            HapticManager.error()
            errorMessage = viewModel.error ?? String(localized: "common.error")
            return
        }
        HapticManager.success()
        await onSaved()
        dismiss()
    }
}

/// A popular service: its name and brand-ish colour (no logos).
struct SubscriptionPreset: Identifiable, Equatable {
    let name: String
    let color: String
    var id: String { name }

    static let all: [SubscriptionPreset] = [
        SubscriptionPreset(name: "Яндекс Плюс", color: "#FC3F1D"),
        SubscriptionPreset(name: "Кинопоиск", color: "#FF6600"),
        SubscriptionPreset(name: "Okko", color: "#7B61FF"),
        SubscriptionPreset(name: "Иви", color: "#EA003D"),
        SubscriptionPreset(name: "Wink", color: "#FF4F12"),
        SubscriptionPreset(name: "VK Музыка", color: "#0077FF"),
        SubscriptionPreset(name: "Telegram Premium", color: "#2AABEE"),
        SubscriptionPreset(name: "ChatGPT Plus", color: "#10A37F"),
        SubscriptionPreset(name: "YouTube Premium", color: "#FF0000"),
        SubscriptionPreset(name: "Netflix", color: "#E50914"),
        SubscriptionPreset(name: "Spotify", color: "#1DB954"),
        SubscriptionPreset(name: "Apple Music", color: "#FA243C"),
        SubscriptionPreset(name: "iCloud+", color: "#3693F3"),
        SubscriptionPreset(name: "Google One", color: "#4285F4"),
    ]
}
