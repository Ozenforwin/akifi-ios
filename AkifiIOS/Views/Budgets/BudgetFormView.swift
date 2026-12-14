import SwiftUI

/// Adds a budget or edits one — one form for both.
///
/// Redesign 2026-11-29 («короче и умнее»):
/// - a live preview: the categories' icons and the name, «8 000 ₽ в месяц ·
///   ≈ 267 ₽ в день», and what this cost last period;
/// - categories come first, as chips («Все категории» when none is picked):
///   they usually define the budget, and its name;
/// - the amount is a decimal-pad field next to its currency (the embedded
///   calculator made the form very long), with suggestions from history
///   (`BudgetSuggestion`): «как в прошлом месяце», «в среднем за 3 месяца»;
/// - the period is a segmented control;
/// - the name is optional: an empty one saves the suggested name;
/// - type (cosmetic — the server never reads `budget_type`), rollover, alert
///   thresholds, accounts and the description sit under «Дополнительно».
struct BudgetFormView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let categories: [Category]
    let accounts: [Account]
    let editingBudget: Budget?
    let onSave: () async -> Void

    @State private var budgetName = ""
    @State private var budgetDescription = ""
    /// What the user typed, parsed by `DecimalInput` («1 500,75», «4.99»).
    @State private var amountText = ""
    @State private var period: BillingPeriod = .monthly
    @State private var budgetType: BudgetType = .hard
    /// Picked categories in tap order — the first one names the budget.
    /// Empty = every expense category.
    @State private var selectedCategories: [String] = []
    /// Linked accounts, in their stored order. Empty = all accounts. A
    /// budget may span several accounts — editing must keep all of them,
    /// not only the first (the old single picker silently dropped the rest).
    @State private var selectedAccountIds: [String] = []
    @State private var rolloverEnabled = false
    @State private var alertThresholds: [Int] = [80]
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
    @State private var showAllCategories = false
    @State private var showAdvanced = false
    /// Expense categories, the most used first (fixed when the form opens,
    /// so chips don't jump while the user taps them).
    @State private var orderedCategories: [Category] = []
    /// What the picked categories cost in the last full periods.
    @State private var history: BudgetSuggestion.History = .empty

    @ScaledMetric(relativeTo: .title2) private var iconSize: CGFloat = 48

    private let budgetRepo = BudgetRepository()

    /// Chips shown before «Ещё N».
    private let foldLimit = 8

    init(categories: [Category], accounts: [Account], editingBudget: Budget? = nil, onSave: @escaping () async -> Void) {
        self.categories = categories
        // A budget can't track a debt account (`debt_account_not_linkable`).
        self.accounts = accounts.moneyAccounts
        self.editingBudget = editingBudget
        self.onSave = onSave
    }

    private var isEditing: Bool { editingBudget != nil }

    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    private var dataStore: DataStore { appViewModel.dataStore }

    private var expenseCategories: [Category] {
        categories.filter { $0.type == .expense }
    }

    /// Every category the user can see, a partner's included — a shared
    /// budget's ids resolve against these.
    private var allCategories: [Category] {
        dataStore.categories.isEmpty ? categories : dataStore.categories
    }

    /// The amount in kopecks, nil while it isn't a positive number.
    private var amountKopecks: Int64? {
        guard let kopecks = DecimalInput.kopecks(amountText), kopecks > 0 else { return nil }
        return kopecks
    }

    /// Typed something that isn't an amount: say so under the field.
    private var showsAmountError: Bool {
        !amountText.trimmingCharacters(in: .whitespaces).isEmpty && amountKopecks == nil
    }

    private var isValid: Bool { amountKopecks != nil }

    private var suggestedName: BudgetSuggestion.NameSuggestion {
        BudgetSuggestion.suggestedName(picked: selectedCategories, categories: allCategories)
    }

    /// The name the budget gets: what was typed, else the suggestion.
    private var effectiveName: String {
        let trimmed = budgetName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? suggestedName.text : trimmed
    }

    private var draft: BudgetSuggestion.Draft {
        BudgetSuggestion.Draft(
            ownerId: editingBudget?.userId ?? dataStore.profile?.id ?? "",
            categoryIds: selectedCategories,
            accountIds: selectedAccountIds,
            period: period,
            currency: currency.code,
            customStart: customStartDate,
            customEnd: customEndDate,
            createdAt: editingBudget?.createdAt,
            isNew: editingBudget == nil
        )
    }

    private struct HistoryKey: Equatable {
        let draft: BudgetSuggestion.Draft
        let transactions: Int
    }

    private var historyKey: HistoryKey {
        HistoryKey(draft: draft, transactions: dataStore.transactions.count)
    }

    private var suggestionChips: [BudgetSuggestion.Chip] {
        BudgetSuggestion.chips(for: history)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                categoriesSection
                amountSection
                periodSection

                Section {
                    // The suggestion is the placeholder: what an empty field saves.
                    TextField(suggestedName.text, text: $budgetName)
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text(String(localized: "common.name"))
                } footer: {
                    if budgetName.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(String(localized: "budget.form.name.footer"))
                    }
                }

                advancedSection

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
                                    .accessibilityHidden(true)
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
                            .foregroundStyle(Color.expense)
                            .font(.caption)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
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
            .onChange(of: historyKey, initial: true) { recomputeHistory() }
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

    // MARK: - Preview

    /// The budget as it will look: «🛒 Продукты / 8 000 ₽ в месяц · ≈ 267 ₽
    /// в день / В прошлом месяце на это ушло 7 340 ₽».
    private var preview: some View {
        let layout = isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            iconStack
            VStack(alignment: .leading, spacing: 4) {
                Text(effectiveName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(isAccessibilitySize ? nil : 2)
                if let costLine {
                    Text(costLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                if let historyLine {
                    Text(historyLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// The picked categories, one per name (mine and a partner's «Продукты»
    /// are one), in tap order.
    private var pickedCategories: [Category] {
        let byId = Dictionary(allCategories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [Category] = []
        for id in selectedCategories {
            guard let category = byId[id],
                  !out.contains(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) else { continue }
            out.append(category)
        }
        return out
    }

    /// Up to three overlapping category icons; 📊 for all categories (as on
    /// the budget card).
    private var iconStack: some View {
        let picked = Array(pickedCategories.prefix(3))
        return HStack(spacing: -iconSize * 0.28) {
            if picked.isEmpty {
                iconCircle("📊", hex: "#3B82F6")
            } else {
                ForEach(Array(picked.enumerated()), id: \.element.id) { index, category in
                    iconCircle(category.icon, hex: category.color)
                        .zIndex(Double(picked.count - index))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func iconCircle(_ icon: String, hex: String) -> some View {
        EntityIconTile(icon, ink: .colored(hex, wash: 0.18), side: iconSize, font: .title2)
            .background(Circle().fill(Color(.systemGroupedBackground)))
            .overlay(Circle().strokeBorder(Color(.systemGroupedBackground), lineWidth: 2))
    }

    /// «8 000 ₽ в месяц · ≈ 267 ₽ в день» once the amount reads.
    private var costLine: String? {
        guard let amountKopecks else { return nil }
        let price = SubscriptionMoney.perPeriod(exactMoney(amountKopecks), period)
        // A one-day range has no «per day» to add.
        guard let daily = BudgetSuggestion.perDay(amountKopecks, draft: draft), daily != amountKopecks else {
            return price
        }
        let perDay = String(format: String(localized: "budget.form.perDay"), roundMoney(daily))
        // Large text: one fact per line rather than a «·» that wraps anywhere.
        return isAccessibilitySize ? "\(price)\n\(perDay)" : "\(price) · \(perDay)"
    }

    /// «В прошлом месяце на это ушло 7 340 ₽» when the history has it.
    private var historyLine: String? {
        guard let last = history.lastPeriod, last > 0 else { return nil }
        let format = switch period {
        case .weekly: String(localized: "budget.form.history.weekly")
        case .monthly: String(localized: "budget.form.history.monthly")
        case .quarterly: String(localized: "budget.form.history.quarterly")
        case .yearly: String(localized: "budget.form.history.yearly")
        case .custom: String(localized: "budget.form.history.custom")
        }
        return String(format: format, roundMoney(last))
    }

    // MARK: - Categories

    private var chipCategories: [Category] {
        orderedCategories.isEmpty ? expenseCategories : orderedCategories
    }

    private var canFold: Bool { chipCategories.count > foldLimit + 2 }

    private var visibleCategories: [Category] {
        guard canFold, !showAllCategories else { return chipCategories }
        return BudgetSuggestion.foldedChips(chipCategories, limit: foldLimit) { isPicked($0) }
    }

    private func isPicked(_ category: Category) -> Bool {
        BudgetSuggestion.isPicked(category, picked: selectedCategories, allCategories: allCategories)
    }

    private var categoriesSection: some View {
        Section {
            ChipFlow(spacing: 8) {
                chip(String(localized: "budget.allCategories"), icon: nil, isOn: selectedCategories.isEmpty) {
                    selectedCategories = []
                }
                ForEach(visibleCategories) { category in
                    chip(category.name, icon: category.icon, iconHex: category.color, isOn: isPicked(category)) {
                        selectedCategories = BudgetSuggestion.toggled(
                            category, picked: selectedCategories, allCategories: allCategories
                        )
                    }
                }
                if canFold {
                    let hidden = chipCategories.count - visibleCategories.count
                    if showAllCategories || hidden > 0 {
                        foldChip(hidden: hidden)
                    }
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text(String(localized: "budget.categories"))
        }
    }

    private func chip(_ title: String, icon: String?, iconHex: String? = nil, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticManager.selection()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    EntityIcon(icon, hex: iconHex, .subheadline)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(isAccessibilitySize ? 3 : 1)
                    .multilineTextAlignment(.leading)
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, isAccessibilitySize ? 8 : 0)
            .frame(minHeight: 44)
            .background(chipShape.fill(isOn ? Color.accent.opacity(0.15) : Color(.tertiarySystemFill)))
            // Selection outline: state, not decoration.
            .overlay(chipShape.strokeBorder(isOn ? Color.accent : .clear, lineWidth: 1.5))
            .contentShape(chipShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func foldChip(hidden: Int) -> some View {
        Button {
            HapticManager.selection()
            withAnimation(reduceMotion ? nil : .snappy) { showAllCategories.toggle() }
        } label: {
            Text(showAllCategories
                 ? String(localized: "budget.form.categories.less")
                 : String(format: String(localized: "budget.form.categories.more"), hidden))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Capsules; rounded rectangles once a title may wrap.
    private var chipShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isAccessibilitySize ? 14 : 22, style: .continuous)
    }

    // MARK: - Amount

    private var amountSection: some View {
        Section {
            amountRow
            if showsAmountError {
                Label(String(localized: "subscriptions.amount.invalid"), systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.expense)
            }
            if !suggestionChips.isEmpty {
                ChipFlow(spacing: 8) {
                    ForEach(suggestionChips) { suggestionChip($0) }
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text(String(localized: "common.amount"))
        } footer: {
            if showsCurrencyHint {
                Text(String(format: String(localized: "budget.amount.currencyHint %@"), currency.code))
            }
        }
    }

    @ViewBuilder
    private var amountRow: some View {
        let field = TextField(String(localized: "common.amount"), text: $amountText, prompt: Text(verbatim: "0"))
            .keyboardType(.decimalPad)
            .font(.largeTitle.weight(.semibold))
            .monospacedDigit()
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                field
                ActiveCurrencyPicker(selection: $currency)
                    .frame(minHeight: 44)
            }
        } else {
            HStack(spacing: 12) {
                field
                ActiveCurrencyPicker(selection: $currency)
            }
            .frame(minHeight: 56)
            // The separator under the row starts at its edge, not under the
            // currency.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }

    /// «7 400 ₽ / как в прошлом месяце» — a tap fills the amount.
    private func suggestionChip(_ chip: BudgetSuggestion.Chip) -> some View {
        let isOn = amountKopecks == chip.amount
        return Button {
            HapticManager.selection()
            amountText = BudgetSuggestion.editableText(chip.amount)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(exactMoney(chip.amount))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(chipLabel(chip))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isOn ? Color.accent.opacity(0.15) : Color(.tertiarySystemFill)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isOn ? Color.accent : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "budget.form.suggest.hint"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func chipLabel(_ chip: BudgetSuggestion.Chip) -> String {
        switch chip.kind {
        case .lastPeriod:
            switch period {
            case .weekly: String(localized: "budget.form.suggest.last.weekly")
            case .monthly: String(localized: "budget.form.suggest.last.monthly")
            case .quarterly: String(localized: "budget.form.suggest.last.quarterly")
            case .yearly: String(localized: "budget.form.suggest.last.yearly")
            case .custom: String(localized: "budget.form.suggest.last.custom")
            }
        case .average(let count):
            switch period {
            case .weekly: String(localized: "budget.form.suggest.avg.weekly.\(count)")
            case .monthly: String(localized: "budget.form.suggest.avg.monthly.\(count)")
            case .quarterly: String(localized: "budget.form.suggest.avg.quarterly.\(count)")
            case .yearly: String(localized: "budget.form.suggest.avg.yearly.\(count)")
            case .custom: String(localized: "budget.form.suggest.avg.custom.\(count)")
            }
        }
    }

    /// The «stored in RUB, converted on the fly» note matters only when some
    /// account is in another currency.
    private var showsCurrencyHint: Bool {
        let code = currency.code.uppercased()
        return accounts.contains { $0.currency.uppercased() != code }
    }

    /// An amount as typed: kopecks only when it has them.
    private func exactMoney(_ minor: Int64) -> String {
        appViewModel.currencyManager.formatInCurrency(minor.displayAmount, currency: currency, wholeUnits: minor % 100 == 0)
    }

    /// A derived amount: whole units from 100 up («≈ 267 ₽ в день»), cents
    /// below («≈ 3,33 $ в день»).
    private func roundMoney(_ minor: Int64) -> String {
        appViewModel.currencyManager.formatInCurrency(minor.displayAmount, currency: currency, wholeUnits: abs(minor) >= 100_00)
    }

    // MARK: - Period

    private var periodSection: some View {
        Section {
            periodPicker
            if period == .custom {
                DatePicker(String(localized: "common.start"), selection: $customStartDate, displayedComponents: .date)
                DatePicker(String(localized: "common.end"), selection: $customEndDate, displayedComponents: .date)
            }
        } header: {
            Text(String(localized: "common.period"))
        } footer: {
            Text(periodFooter)
        }
    }

    @ViewBuilder
    private var periodPicker: some View {
        let picker = Picker(String(localized: "common.period"), selection: $period.withHaptic()) {
            Text(String(localized: "period.week")).tag(BillingPeriod.weekly)
            Text(String(localized: "period.monthShort")).tag(BillingPeriod.monthly)
            Text(String(localized: "period.quarterShort")).tag(BillingPeriod.quarterly)
            Text(String(localized: "period.yearShort")).tag(BillingPeriod.yearly)
            Text(String(localized: "budget.form.period.custom")).tag(BillingPeriod.custom)
        }
        // Five segments don't fit at accessibility sizes. The section
        // header already says «Период».
        if isAccessibilitySize {
            picker.pickerStyle(.menu).labelsHidden()
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    /// «Текущий период: 29 нояб. – 28 дек.» — a monthly budget is 30 days
    /// from the day it's created, not a calendar month.
    private var periodFooter: String {
        let window = BudgetSuggestion.currentWindow(for: draft)
        let df = AppDateFormatters.dayMonth
        return String(format: String(localized: "budget.form.period.window"),
                      "\(df.string(from: window.start)) – \(df.string(from: window.end))")
    }

    // MARK: - More options

    private var advancedSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAdvanced) {
                typePicker
                Toggle(String(localized: "budget.rollover"), isOn: $rolloverEnabled)
                thresholds
                // Accounts (multi-select)
                if !accounts.isEmpty || !selectedAccountIds.isEmpty {
                    accountSelection
                }
                TextField(String(localized: "budget.descriptionOptional"), text: $budgetDescription, axis: .vertical)
                    .lineLimit(1...4)
            } label: {
                Text(String(localized: "budget.form.more"))
            }
        }
    }

    /// Strict / flexible — a label for the user; the limit is counted the
    /// same way (the server never reads `budget_type`).
    private var typePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            let picker = Picker(String(localized: "budget.form.type"), selection: $budgetType.withHaptic()) {
                ForEach(BudgetType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            if isAccessibilitySize {
                picker.pickerStyle(.menu)
            } else {
                picker.pickerStyle(.segmented)
            }
            Text(budgetType.description)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var thresholds: some View {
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
                .buttonStyle(.plain)
                .disabled(alertThresholds.count >= 4)
                .accessibilityLabel(String(localized: "budget.alertThresholds"))
            }

            ForEach(alertThresholds.indices, id: \.self) { index in
                HStack {
                    Text("\(alertThresholds[index])%")
                        .font(.caption.monospacedDigit())
                        .fixedSize()
                    Slider(
                        value: Binding(
                            get: { Double(alertThresholds[index]) },
                            set: { alertThresholds[index] = Int($0) }
                        ),
                        in: 10...100,
                        step: 5
                    )
                    .tint(.orange)
                    .accessibilityLabel(String(localized: "budget.alertThresholds"))
                    .accessibilityValue(Text(verbatim: "\(alertThresholds[index])%"))

                    if alertThresholds.count > 1 {
                        Button {
                            alertThresholds.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.red)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "common.delete"))
                    }
                }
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
                accountRow(title: iconSet.title(account.icon, account.name),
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
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    // MARK: - History

    /// What the draft's categories cost in the last full periods, with the
    /// card's own rules (`BudgetSuggestion.history`).
    private func recomputeHistory() {
        let draft = self.draft
        let viewerId = dataStore.profile?.id
        // The server's author rule: the owner's and members' rows; nil (no
        // rule) before the profile has loaded.
        let members: Set<String>? = viewerId.map { viewer in
            BudgetMath.memberIds(
                for: BudgetSuggestion.budget(for: draft),
                viewerId: viewer,
                budgetMembers: editingBudget.flatMap { dataStore.budgetMembersByBudget[$0.id] }
            )
        }
        history = BudgetSuggestion.history(
            draft: draft,
            transactions: dataStore.transactions,
            categories: allCategories,
            externalRows: externalRows(for: draft),
            currencyContext: dataStore.currencyContext,
            members: members
        )
    }

    /// A shared budget's partner rows. The server picked them by the STORED
    /// categories and accounts, so they count only while the form has those.
    private func externalRows(for draft: BudgetSuggestion.Draft) -> [BudgetMath.ExternalSpendRow] {
        guard let budget = editingBudget,
              Set(draft.categoryIds) == Set(budget.categoryIds ?? []),
              Set(draft.accountIds) == Set(budget.accountIds ?? []) else { return [] }
        return dataStore.externalSpendByBudget[budget.id] ?? []
    }

    // MARK: - Prefill and save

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
        orderedCategories = BudgetSuggestion.orderedByUse(expenseCategories, transactions: dataStore.transactions)

        if let budget = editingBudget {
            // Editing keeps the stored name; an empty one (legacy rows)
            // shows the suggestion and saves it.
            budgetName = budget.budgetName ?? ""
            budgetDescription = budget.budgetDescription ?? ""
            period = budget.billingPeriod
            budgetType = budget.budgetTypeEnum
            selectedCategories = budget.categoryIds ?? []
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
            } else {
                currency = cm.dataCurrency
            }
            amountText = BudgetSuggestion.editableText(budget.amount)
            // Settings the budget has stay in sight.
            showAdvanced = BudgetSuggestion.opensMoreOptions(budget)
        } else {
            // New budget: pick a sensible default currency based on the
            // account selection and user's display currency.
            currency = defaultCurrencyForNewBudget()
        }
    }

    private func save() async {
        guard let kopecks = amountKopecks else {
            errorMessage = String(localized: "common.enterAmount")
            return
        }

        isSaving = true
        // The amount is stored in the **picker's currency** (no FX at write
        // time), in main units. `BudgetMath.spentAmount` uses
        // `budget.currency` to FX-normalize transaction amounts on the fly
        // when computing metrics — so a USD budget with RUB transactions
        // gets correct numbers without any pre-conversion here.
        let amountForDB = Decimal(kopecks) / 100
        let currencyCode = currency.code
        let cats = selectedCategories.isEmpty ? nil : selectedCategories
        // Every linked account is saved (B: editing used to keep only the
        // first). On update "all accounts" must be an explicit empty array —
        // a nil is omitted from the JSON and would leave the old links in
        // place; the DB trigger turns [] into NULL.
        let accountIds: [String]? = selectedAccountIds.isEmpty ? nil : selectedAccountIds
        // An empty name saves the suggested one («Продукты + ещё 2»).
        let name = effectiveName
        let description = budgetDescription.trimmingCharacters(in: .whitespacesAndNewlines)

        let df = AppDateFormatters.isoDate

        do {
            if let budget = editingBudget {
                // Update existing budget. A nil description is omitted from
                // the JSON (kept as is) — clearing a stored one sends "".
                let hadDescription = !(budget.budgetDescription ?? "").isEmpty
                let input = UpdateBudgetInput(
                    name: name,
                    description: description.isEmpty ? (hadDescription ? "" : nil) : description,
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
                    name: name,
                    description: description.isEmpty ? nil : description,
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

/// Chips that wrap onto as many lines as they need. A chip wider than the
/// row (accessibility sizes) gets the row's width and wraps its text instead
/// of running off the edge.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: width.isFinite ? width : widest, height: y + rowHeight))
    }
}
