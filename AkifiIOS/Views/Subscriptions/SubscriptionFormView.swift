import SwiftUI

/// Adds a subscription or edits one — one form for both (UX audit
/// 2026-11-29: creating and editing were two forms with different labels).
/// Editing adds the status, the payment history and keeps the dates.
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
                    TextField(String(localized: "subscriptions.serviceName"), text: $name)
                    TextField(String(localized: "common.amount"), text: $amountText)
                        .keyboardType(.decimalPad)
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
                    )) {
                        Text(String(localized: "billingPeriod.weekly")).tag(BillingPeriod.weekly)
                        Text(String(localized: "billingPeriod.monthly")).tag(BillingPeriod.monthly)
                        Text(String(localized: "billingPeriod.quarterly")).tag(BillingPeriod.quarterly)
                        Text(String(localized: "billingPeriod.yearly")).tag(BillingPeriod.yearly)
                    }

                    HStack {
                        Text(String(localized: "common.currency"))
                            .foregroundStyle(.primary)
                        Spacer()
                        ActiveCurrencyPicker(selection: $selectedCurrency)
                    }
                    .frame(minHeight: 44)

                    Picker(String(localized: "subscriptions.category"), selection: $selectedCategoryId) {
                        Text(String(localized: "subscriptions.noCategory")).tag(String?.none)
                        ForEach(expenseCategories, id: \.id) { cat in
                            Text("\(cat.icon) \(cat.name)").tag(String?(cat.id))
                        }
                    }

                    Picker(String(localized: "subscription.account"), selection: $selectedAccountId) {
                        Text(String(localized: "subscription.account.none")).tag(String?.none)
                        ForEach(accounts, id: \.id) { account in
                            Text("\(account.icon) \(account.name)").tag(String?(account.id))
                        }
                    }
                } header: {
                    Text(String(localized: "subscriptions.subscription"))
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
                }

                Section {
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
                    DatePicker(
                        String(localized: "subscriptions.nextPayment"),
                        selection: Binding(
                            get: { nextPaymentDate },
                            set: { nextPaymentDate = $0; nextManuallyEdited = true }
                        ),
                        displayedComponents: .date
                    )
                } header: {
                    Text(String(localized: "subscriptions.datesSection"))
                } footer: {
                    Text(String(localized: "subscriptions.autoCalculated"))
                }

                if isEditing {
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
                        Text(String(localized: "subscriptions.onChargeDay")).tag(0)
                        Text(String(localized: "subscriptions.daysBefore.1")).tag(1)
                        Text(String(localized: "subscriptions.daysBefore.2")).tag(2)
                        Text(String(localized: "subscriptions.daysBefore.3")).tag(3)
                        Text(String(localized: "subscriptions.daysBefore.5")).tag(5)
                        Text(String(localized: "subscriptions.daysBefore.7")).tag(7)
                        Text(String(localized: "subscriptions.daysBefore.14")).tag(14)
                        Text(String(localized: "subscriptions.daysBefore.30")).tag(30)
                    }
                }

                Section(String(localized: "common.color")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                        ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                            Button {
                                HapticManager.selection()
                                selectedColor = color
                            } label: {
                                Circle()
                                    .fill(Color(hex: color))
                                    .frame(width: 36, height: 36)
                                    .overlay {
                                        if selectedColor == color {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(minWidth: 44, minHeight: 44)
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
