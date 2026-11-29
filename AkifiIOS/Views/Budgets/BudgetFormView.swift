import SwiftUI

struct BudgetFormView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    let categories: [Category]
    let accounts: [Account]
    let editingBudget: Budget?
    let onSave: () async -> Void

    @State private var budgetName = ""
    @State private var budgetDescription = ""
    @State private var calculatorState = CalculatorState()
    @State private var period: BillingPeriod = .monthly
    @State private var budgetType: BudgetType = .hard
    @State private var selectedCategories: Set<String> = []
    /// Linked accounts, in their stored order. Empty = all accounts. A
    /// budget may span several accounts — editing must keep all of them,
    /// not only the first (the old single picker silently dropped the rest).
    @State private var selectedAccountIds: [String] = []
    @State private var rolloverEnabled = false
    @State private var alertThresholds: [Int] = [80]
    @State private var showCategoryPicker = false
    @State private var customStartDate = Date()
    @State private var customEndDate = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showShareSheet = false
    /// Currency the budget's amount is denominated in. New budgets default
    /// to the linked account's ccy → user's display ccy → base ccy.
    /// Editing reads from `budget.currency` (or falls back to base for
    /// pre-currency rows).
    @State private var currency: Currency = .rub
    @State private var didInitCurrency = false

    private let budgetRepo = BudgetRepository()

    init(categories: [Category], accounts: [Account], editingBudget: Budget? = nil, onSave: @escaping () async -> Void) {
        self.categories = categories
        // A budget can't track a debt account (`debt_account_not_linkable`).
        self.accounts = accounts.moneyAccounts
        self.editingBudget = editingBudget
        self.onSave = onSave
    }

    private var isEditing: Bool { editingBudget != nil }

    private var expenseCategories: [Category] {
        categories.filter { $0.type == .expense }
    }

    private var isValid: Bool {
        let amount = calculatorState.getResult() ?? 0
        return amount > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                // Name & description
                Section(String(localized: "common.name")) {
                    TextField(String(localized: "budget.budgetName"), text: $budgetName)
                    TextField(String(localized: "budget.descriptionOptional"), text: $budgetDescription)
                }

                // Budget Type
                Section {
                    ForEach(BudgetType.allCases, id: \.self) { type in
                        Button {
                            budgetType = type
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: type.icon)
                                    .font(.body)
                                    .foregroundStyle(budgetType == type ? Color.accent : .secondary)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(type.displayName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(type.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if budgetType == type {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(budgetType == type ? .isSelected : [])
                    }
                }

                // Amount + currency
                Section {
                    HStack {
                        Text(String(localized: "common.currency"))
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        ActiveCurrencyPicker(selection: $currency)
                    }
                    .frame(minHeight: 44)
                    CalculatorKeyboardView(state: calculatorState)
                } header: {
                    Text(String(localized: "common.amount"))
                } footer: {
                    Text(String(format: String(localized: "budget.amount.currencyHint %@"),
                                currency.code))
                        .font(.caption)
                }

                // Period
                Section(String(localized: "common.period")) {
                    Picker(String(localized: "common.period"), selection: $period) {
                        Text(String(localized: "period.week")).tag(BillingPeriod.weekly)
                        Text(String(localized: "period.monthShort")).tag(BillingPeriod.monthly)
                        Text(String(localized: "period.quarterShort")).tag(BillingPeriod.quarterly)
                        Text(String(localized: "period.yearShort")).tag(BillingPeriod.yearly)
                        Text(String(localized: "period.customRange")).tag(BillingPeriod.custom)
                    }

                    if period == .custom {
                        DatePicker(String(localized: "common.start"), selection: $customStartDate, displayedComponents: .date)
                        DatePicker(String(localized: "common.end"), selection: $customEndDate, displayedComponents: .date)
                    }
                }

                // Categories — compact collapsible
                Section(String(localized: "budget.categories")) {
                    Button {
                        showCategoryPicker.toggle()
                    } label: {
                        HStack {
                            if selectedCategories.isEmpty {
                                Text(String(localized: "budget.allCategories"))
                                    .foregroundStyle(.primary)
                            } else {
                                let icons = expenseCategories.filter { selectedCategories.contains($0.id) }.map(\.icon).prefix(5).joined()
                                Text(icons)
                                Text(String(localized: "budget.categoriesSelected.\(selectedCategories.count)"))
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: showCategoryPicker ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if showCategoryPicker {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 8) {
                            ForEach(expenseCategories) { category in
                                let isSelected = selectedCategories.contains(category.id)
                                Button {
                                    if isSelected {
                                        selectedCategories.remove(category.id)
                                    } else {
                                        selectedCategories.insert(category.id)
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        Text(category.icon)
                                            .font(.title3)
                                            .accessibilityHidden(true)
                                        Text(category.name)
                                            .font(.caption2.weight(.medium))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 56)
                                    .padding(.vertical, 10)
                                    .background(
                                        isSelected ? Color.accent.opacity(0.15) : Color(.tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                    // Selection outline: state, not decoration.
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(isSelected ? Color.accent : .clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }

                // Advanced settings
                Section {
                    DisclosureGroup(String(localized: "budget.advanced")) {
                        Toggle(String(localized: "budget.rollover"), isOn: $rolloverEnabled)

                        // Accounts (multi-select)
                        if !accounts.isEmpty || !selectedAccountIds.isEmpty {
                            accountSelection
                        }

                        // Alert thresholds
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(String(localized: "budget.alertThresholds"))
                                    .font(.subheadline)
                                Spacer()
                                Button {
                                    if alertThresholds.count < 4 {
                                        let next = (alertThresholds.last ?? 70) + 10
                                        alertThresholds.append(min(next, 100))
                                    }
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(Color.accent)
                                        .frame(width: 44, height: 44)
                                }
                                .disabled(alertThresholds.count >= 4)
                            }

                            ForEach(alertThresholds.indices, id: \.self) { index in
                                HStack {
                                    Text("\(alertThresholds[index])%")
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 40)
                                    Slider(
                                        value: Binding(
                                            get: { Double(alertThresholds[index]) },
                                            set: { alertThresholds[index] = Int($0) }
                                        ),
                                        in: 10...100,
                                        step: 5
                                    )
                                    .tint(.orange)

                                    if alertThresholds.count > 1 {
                                        Button {
                                            alertThresholds.remove(at: index)
                                        } label: {
                                            Image(systemName: "minus.circle")
                                                .foregroundStyle(.red)
                                                .frame(width: 44, height: 44)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if let budget = editingBudget {
                    Section(String(localized: "budget.sharing.section")) {
                        Button {
                            showShareSheet = true
                        } label: {
                            HStack {
                                Label(String(localized: "common.share"), systemImage: "person.badge.plus")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                                    .font(.footnote)
                            }
                        }
                    }
                    .sheet(isPresented: $showShareSheet) {
                        ShareBudgetView(budget: budget)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle(isEditing ? String(localized: "common.editing") : String(localized: "budget.newBudget"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? String(localized: "common.save") : String(localized: "common.create")) {
                        Task { await save() }
                    }
                    .disabled(!isValid || isSaving)
                }
            }
            .onAppear { prefill() }
            // The error Section at the bottom is below the fold — an alert
            // is the only way the user actually learns the save failed
            // (otherwise "жму создать и ничего не происходит").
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

    // MARK: - Accounts

    /// Linked accounts this user can't see (a partner's card on a shared
    /// budget). They stay linked; the row just says they exist.
    private var hiddenLinkedAccountCount: Int {
        let visible = Set(accounts.map(\.id))
        return selectedAccountIds.filter { !visible.contains($0) }.count
    }

    private var accountSelection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "common.account"))
                .font(.subheadline)
            accountRow(title: String(localized: "budget.allAccounts"), checked: selectedAccountIds.isEmpty) {
                selectedAccountIds = []
            }
            ForEach(accounts) { account in
                accountRow(title: "\(account.icon) \(account.name)",
                           checked: selectedAccountIds.contains(account.id)) {
                    if let index = selectedAccountIds.firstIndex(of: account.id) {
                        selectedAccountIds.remove(at: index)
                    } else {
                        selectedAccountIds.append(account.id)
                    }
                }
            }
            if hiddenLinkedAccountCount > 0 {
                Text(String(format: String(localized: "budget.accounts.hiddenLinked %lld",
                                           defaultValue: "Ещё счетов участников: %lld"),
                            hiddenLinkedAccountCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func accountRow(title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if checked {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accent)
                }
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Resolves the default currency for a brand-new budget. Priority:
    /// 1. Currency of the first selected linked account (if any).
    /// 2. The user's selected display currency (`CurrencyManager.selectedCurrency`).
    /// 3. The user's base/data currency.
    /// This matches what the user is most likely thinking of when they
    /// open the form — usually they want the same units as the account
    /// they're budgeting against.
    private func defaultCurrencyForNewBudget() -> Currency {
        if let accId = selectedAccountIds.first,
           let acc = accounts.first(where: { $0.id == accId }),
           let code = Currency(code: acc.currency) {
            return code
        }
        let cm = appViewModel.currencyManager
        return cm.selectedCurrency
    }

    private func prefill() {
        guard !didInitCurrency else { return }
        didInitCurrency = true

        if let budget = editingBudget {
            budgetName = budget.budgetName ?? ""
            budgetDescription = budget.budgetDescription ?? ""
            period = budget.billingPeriod
            budgetType = budget.budgetTypeEnum
            selectedCategories = Set(budget.categoryIds ?? [])
            selectedAccountIds = budget.accountIds ?? []
            rolloverEnabled = budget.rolloverEnabled
            alertThresholds = budget.alertThresholds ?? [80]
            // POSIX/Gregorian: a Buddhist-calendar phone must not read
            // "2026-11-01" as year 2026 BE (D1).
            if let start = budget.customStartDate {
                customStartDate = AppDateFormatters.isoDate.date(from: start) ?? Date()
            }
            if let end = budget.customEndDate {
                customEndDate = AppDateFormatters.isoDate.date(from: end) ?? Date()
            }

            // Currency resolution for editing:
            // - Explicit `budget.currency` → use it, amount stays in those units.
            // - Legacy NULL → amount is stored in user's base currency, so
            //   prefill picker with base ccy and amount unchanged. The user
            //   can change ccy if they want — the migrate-on-edit semantics
            //   keep things simple (no auto-FX inside the form).
            let cm = appViewModel.currencyManager
            if let raw = budget.currency,
               let code = Currency(code: raw) {
                currency = code
                calculatorState.setValue(budget.amount.displayAmount)
            } else {
                currency = cm.dataCurrency
                calculatorState.setValue(budget.amount.displayAmount)
            }
        } else {
            // New budget: pick a sensible default currency based on the
            // account selection and user's display currency.
            currency = defaultCurrencyForNewBudget()
        }
    }

    private func save() async {
        guard let decimalAmount = calculatorState.getResult(), decimalAmount > 0 else {
            errorMessage = String(localized: "common.enterAmount")
            return
        }

        isSaving = true
        // The amount is now stored in the **picker's currency** (no FX at
        // write time). `BudgetMath.spentAmount` uses `budget.currency` to
        // FX-normalize transaction amounts on the fly when computing
        // metrics — so a USD budget with RUB transactions gets correct
        // numbers without any pre-conversion gymnastics here.
        let amountForDB = decimalAmount
        let currencyCode = currency.code
        let cats = selectedCategories.isEmpty ? nil : Array(selectedCategories)
        // Every linked account is saved (B: editing used to keep only the
        // first). On update "all accounts" must be an explicit empty array —
        // a nil is omitted from the JSON and would leave the old links in
        // place; the DB trigger turns [] into NULL.
        let accountIds: [String]? = selectedAccountIds.isEmpty ? nil : selectedAccountIds

        let df = AppDateFormatters.isoDate

        do {
            if let budget = editingBudget {
                // Update existing budget
                let input = UpdateBudgetInput(
                    name: budgetName.isEmpty ? nil : budgetName,
                    description: budgetDescription.isEmpty ? nil : budgetDescription,
                    amount: amountForDB,
                    period_type: period.rawValue,
                    category_ids: cats ?? [],
                    account_ids: accountIds ?? [],
                    rollover_enabled: rolloverEnabled,
                    alert_thresholds: alertThresholds,
                    budget_type: budgetType.rawValue,
                    custom_start_date: period == .custom ? df.string(from: customStartDate) : nil,
                    custom_end_date: period == .custom ? df.string(from: customEndDate) : nil,
                    currency: currencyCode
                )
                try await budgetRepo.update(id: budget.id, input)
            } else {
                // Create new budget
                let userId = try await SupabaseManager.shared.currentUserId()
                let input = CreateBudgetInput(
                    user_id: userId,
                    name: budgetName.isEmpty ? nil : budgetName,
                    description: budgetDescription.isEmpty ? nil : budgetDescription,
                    amount: amountForDB,
                    period_type: period.rawValue,
                    category_ids: cats ?? [],
                    account_ids: accountIds,
                    rollover_enabled: rolloverEnabled,
                    alert_thresholds: alertThresholds,
                    budget_type: budgetType.rawValue,
                    custom_start_date: period == .custom ? df.string(from: customStartDate) : nil,
                    custom_end_date: period == .custom ? df.string(from: customEndDate) : nil,
                    currency: currencyCode
                )
                _ = try await budgetRepo.create(input)
                AnalyticsService.logCreateBudget(period: period.rawValue)
            }
            HapticManager.success()
            await onSave()
            dismiss()
        } catch {
            HapticManager.error()
            errorMessage = error.localizedDescription
        }

        isSaving = false
    }
}
