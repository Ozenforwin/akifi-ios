import SwiftUI

struct TransferFormView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    let accounts: [Account]
    let editingTransaction: Transaction?
    let onSave: () async -> Void

    @State private var calculatorState = CalculatorState()
    @State private var fromAccountId: String?
    @State private var toAccountId: String?
    @State private var date = Date()
    @State private var description = ""
    /// Entry currency (M4): follows the SOURCE account until the user picks
    /// one in the picker.
    @State private var entryCurrency = EntryCurrencyState(.rub)
    private var selectedCurrency: CurrencyCode { entryCurrency.currency }
    private var currencyPickerSelection: Binding<CurrencyCode> {
        Binding(
            get: { entryCurrency.currency },
            set: { entryCurrency.userSelected($0) }
        )
    }
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Entry as loaded in `prefillIfEditing` — when amount, currency and
    /// both accounts are unchanged on save, each leg keeps its stored
    /// amounts and frozen rate instead of being re-priced today (M10).
    @State private var baseline: Baseline?

    private struct Baseline: Equatable {
        let amount: Decimal?
        let currency: CurrencyCode
        let fromAccountId: String?
        let toAccountId: String?
    }

    private var isEditing: Bool { editingTransaction != nil }

    /// Editing a legacy one-row transfer (M15): only the row's own side is
    /// known, and it is updated in place — "Update" used to insert a new
    /// pair and leave the old row, debiting the account twice.
    private var legacyRow: Transaction? {
        guard let tx = editingTransaction, tx.isLegacySingleRowTransfer else { return nil }
        return tx
    }

    /// The keypad: open for a new transfer, folded while editing one; a
    /// tap on the amount opens or folds it.
    @State private var showCalculator: Bool
    @State private var showDatePicker = false
    @State private var showFullCurrencyPicker = false
    /// The comment is being typed: the keypad gives way to the keyboard.
    @FocusState private var commentFocused: Bool
    /// Balances in each account's own currency, read once on open.
    @State private var nativeBalances: [String: Decimal] = [:]
    @State private var hiddenBalances: Set<String> = []
    /// An expense or an income picked in the pills (see `transferForm`).
    @State private var switchedOperation: SwitchedOperation?
    /// Height of the area above the keypad — the column fills it.
    @State private var scrollHeight: CGFloat = 0
    /// Set when this form sits inside the expense form.
    private var switchHandler: (@MainActor (TransactionType, OperationDraft) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The values the form opened with — closing asks first once they
    /// changed.
    @State private var openingValues: FormSnapshot?
    /// Entry currency from a prefill (quick entry said «€20»).
    private var prefillCurrency: CurrencyCode?

    private struct FormSnapshot: Equatable {
        var amount: Decimal?
        var currency: CurrencyCode
        var fromAccountId: String?
        var toAccountId: String?
        var date: Date
        var description: String
    }

    /// - `prefill`: a NEW transfer's opening values (quick entry's
    ///   «Перевод», the «+» menu over an account). Without one «откуда» is
    ///   the primary account.
    init(accounts: [Account], editingTransaction: Transaction? = nil, prefill: TransferFormPrefill? = nil, onSave: @escaping () async -> Void) {
        // Money accounts only (contract §A7): a debt movement is edited in
        // its own sheet (see `body`).
        let moneyAccounts = accounts.moneyAccounts
        self.accounts = moneyAccounts
        self.editingTransaction = editingTransaction
        self.onSave = onSave
        _showCalculator = State(initialValue: editingTransaction == nil)
        guard editingTransaction == nil else { return }
        // A new transfer never opens with nothing chosen.
        let ends = FormAccountDefaults.transferEnds(fromRequested: prefill?.fromAccountId, accounts: moneyAccounts)
        _fromAccountId = State(initialValue: ends.from)
        _toAccountId = State(initialValue: ends.to)
        if let amount = prefill?.amount, amount > 0 {
            let calculator = CalculatorState()
            calculator.setValue(amount)
            _calculatorState = State(initialValue: calculator)
        }
        if let date = prefill?.date { _date = State(initialValue: date) }
        if let note = prefill?.description { _description = State(initialValue: note) }
        prefillCurrency = prefill?.currencyCode.flatMap(CurrencyCode.init(code:))
    }

    private var snapshot: FormSnapshot {
        FormSnapshot(
            amount: calculatorState.getResult(),
            currency: selectedCurrency,
            fromAccountId: fromAccountId,
            toAccountId: toAccountId,
            date: date,
            description: description
        )
    }

    private var isDirty: Bool {
        FormDiscardGuard.isDirty(baseline: openingValues, current: snapshot)
    }

    /// Picking the other end's account swaps the two — a transfer to
    /// itself is never selectable.
    private var fromSelection: Binding<String?> {
        Binding(
            get: { fromAccountId },
            set: { newId in
                if newId != nil, newId == toAccountId { toAccountId = fromAccountId }
                fromAccountId = newId
            }
        )
    }

    private var toSelection: Binding<String?> {
        Binding(
            get: { toAccountId },
            set: { newId in
                if newId != nil, newId == fromAccountId { fromAccountId = toAccountId }
                toAccountId = newId
            }
        )
    }

    private func setKeypadShown(_ shown: Bool) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showCalculator = shown }
    }

    private var isValid: Bool {
        guard let amount = calculatorState.getResult(), amount > 0 else { return false }
        if let legacy = legacyRow {
            return (legacy.movesMoneyOut ? fromAccountId : toAccountId) != nil
        }
        return fromAccountId != nil &&
               toAccountId != nil &&
               fromAccountId != toAccountId
    }

    var body: some View {
        // M2: the two legs of an auto-transfer belong to their main expense
        // (`create_expense_with_auto_transfer` writes all three rows). This
        // form used to re-price both legs at today's rate and leave the
        // expense alone — money out of thin air on the shared account.
        // Open the expense instead; when RLS hides it, read-only.
        if let leg = editingTransaction,
           let debt = DebtTransferBuilder.debtAccount(
               of: leg,
               accounts: appViewModel.dataStore.account(withId:),
               transactions: appViewModel.dataStore.transactions
           ) {
            // A «Долги» movement: both legs, the person fixed, the real
            // account from the money accounts.
            NavigationStack {
                DebtMovementForm(debtAccountId: debt.id, mode: .edit(leg)) { dismiss() }
            }
        } else if let leg = editingTransaction, leg.isAutoTransferLeg {
            if let main = appViewModel.dataStore.mainExpense(forAutoTransferLeg: leg) {
                TransactionFormView(
                    categories: appViewModel.dataStore.displayCategories,
                    accounts: accounts,
                    editingTransaction: main,
                    onSave: onSave
                )
            } else {
                autoTransferLegReadOnly
            }
        } else {
            transferForm
        }
    }

    /// Shown for an auto-transfer leg whose main expense this device cannot
    /// see (it lives on an account RLS hides).
    private var autoTransferLegReadOnly: some View {
        NavigationStack {
            Form {
                Section {
                    Text(String(
                        format: String(localized: "tx.autoTransfer.legReadOnly.body"),
                        Self.expenseName(fromLegDescription: editingTransaction?.description)
                    ))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle(String(localized: "tx.autoTransfer.legReadOnly.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
            }
        }
    }

    /// The RPC titles legs "Авто-перевод: <expense description>".
    static func expenseName(fromLegDescription description: String?) -> String {
        let prefix = "Авто-перевод: "
        guard let description, !description.isEmpty else { return String(localized: "transaction.transfer") }
        return description.hasPrefix(prefix) ? String(description.dropFirst(prefix.count)) : description
    }

    // MARK: - Switching type

    /// Inside the expense form: the type pills hand the draft back to it.
    func switchesType(_ handler: @escaping @MainActor (TransactionType, OperationDraft) -> Void) -> TransferFormView {
        var form = self
        form.switchHandler = handler
        return form
    }

    /// An expense or an income chosen in the pills of a transfer opened on
    /// its own (the «+» menu, quick entry's «Перевод»).
    private struct SwitchedOperation {
        let type: TransactionType
        let draft: OperationDraft
    }

    private var draft: OperationDraft {
        OperationDraft(
            amount: calculatorState.getResult(),
            currencyCode: entryCurrency.userPicked ? selectedCurrency.code : nil,
            accountId: fromAccountId,
            date: date,
            description: description
        )
    }

    private func selectType(_ type: TransactionType) {
        guard type != .transfer else { return }
        commentFocused = false
        if let switchHandler {
            switchHandler(type, draft)
        } else {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                switchedOperation = SwitchedOperation(type: type, draft: draft)
            }
        }
    }

    private func returnFromOperation(_ draft: OperationDraft) {
        if let amount = draft.amount, amount > 0 { calculatorState.setValue(amount) }
        if let id = draft.accountId, accounts.contains(where: { $0.id == id }) {
            fromSelection.wrappedValue = id
        }
        if let code = draft.currencyCode.flatMap(CurrencyCode.init(code:)) {
            entryCurrency.userSelected(code)
        }
        date = draft.date
        description = draft.description
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { switchedOperation = nil }
    }

    private var transferForm: some View {
        Group {
            if let switchedOperation {
                TransactionFormView(
                    categories: appViewModel.dataStore.displayCategories,
                    accounts: accounts,
                    prefill: TransactionFormPrefill(
                        type: switchedOperation.type,
                        amount: switchedOperation.draft.amount,
                        currencyCode: switchedOperation.draft.currencyCode,
                        accountId: switchedOperation.draft.accountId,
                        categoryId: nil,
                        date: switchedOperation.draft.date,
                        description: switchedOperation.draft.description
                    ),
                    onSave: onSave
                )
                .switchesType { _, draft in returnFromOperation(draft) }
                .transition(.opacity)
            } else {
                transferContent
                    .transition(.opacity)
            }
        }
    }

    // MARK: - The form

    private var fromAccount: Account? { fromAccountId.flatMap { id in accounts.first(where: { $0.id == id }) } }
    private var toAccount: Account? { toAccountId.flatMap { id in accounts.first(where: { $0.id == id }) } }

    /// A legacy one-row transfer shows only its own side (M15).
    private var showsFrom: Bool { legacyRow.map { $0.movesMoneyOut } ?? true }
    private var showsTo: Bool { legacyRow.map { !$0.movesMoneyOut } ?? true }

    private var transferContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FormCloseButton(isDirty: isDirty) { dismiss() }
                Spacer(minLength: 0)
                FormTypePills(
                    selection: .transfer,
                    types: isEditing ? [.transfer] : [.expense, .income, .transfer]
                ) { selectType($0) }
                Spacer(minLength: 0)
                FormDateMenu(date: $date, showsPicker: $showDatePicker)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(isEditing ? String(localized: "common.editing") : String(localized: "transaction.transfer"))

            // Free height spreads around the blocks, not into one hole over
            // the keypad (as in the expense form).
            ScrollView {
                VStack(spacing: 0) {
                    FormGap(max: 24)
                    VStack(spacing: 10) {
                        if showsFrom {
                            sourceBlock
                        }
                        if showsTo {
                            if showsFrom {
                                destinationBlock
                                    .overlay(alignment: .top) { swapButton.offset(y: -27) }
                            } else {
                                sourceBlockForLegacyIncome
                            }
                        }
                    }
                    FormGap(min: 12, max: 32)
                    commentField
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.top, 8)
                    }
                    FormGap(max: 24)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: scrollHeight)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scrollHeight = $0 }

            VStack(spacing: 10) {
                if showCalculator && !commentFocused {
                    FormAmountKeypad(state: calculatorState, showsOperators: false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Button {
                    commentFocused = false
                    Task { await save() }
                } label: {
                    ZStack {
                        // «Сохранить» for an edit — «Обновить» read as "refresh".
                        Text(isEditing ? String(localized: "common.save") : String(localized: "transfer.submit"))
                            .opacity(isLoading ? 0 : 1)
                        if isLoading { ProgressView() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)
                .disabled(!isValid || isLoading)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: commentFocused)
        .onAppear {
            guard openingValues == nil else { return }
            prefillIfEditing()
            openingValues = snapshot
            loadBalances()
        }
        // A swipe down no longer throws away what was typed.
        .interactiveDismissDisabled(isDirty)
        .onChange(of: fromAccountId) { _, newId in
            // New transfer: the amount is in the source account's currency
            // until the user picks another (M4).
            guard !isEditing else { return }
            entryCurrency.follow(
                accountCurrency: newId.flatMap { id in accounts.first(where: { $0.id == id }) }?.currencyCode
            )
        }
        .sheet(isPresented: $showDatePicker) {
            FormDatePickerSheet(date: $date, showsTime: false)
        }
    }

    // MARK: Blocks

    /// «Откуда»: the account, «Останется», the amount being typed and its
    /// currency.
    private var sourceBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                accountMenu(selection: fromSelection, account: fromAccount, title: String(localized: "transfer.from"))
                Spacer(minLength: 8)
                if let remaining = remainingText {
                    balanceCaption(String(localized: "transfer.form.remaining"), remaining)
                }
            }
            HStack(alignment: .center, spacing: 8) {
                currencyMenu
                FormAmountDisplay(
                    state: calculatorState,
                    currency: selectedCurrency,
                    maxFontSize: 40
                ) {
                    commentFocused = false
                    setKeypadShown(!showCalculator)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.accent.opacity(0.55), lineWidth: 1.5))
    }

    /// A legacy one-row income transfer: only «Куда» is known — it takes
    /// the amount itself.
    private var sourceBlockForLegacyIncome: some View {
        VStack(alignment: .leading, spacing: 8) {
            accountMenu(selection: toSelection, account: toAccount, title: String(localized: "transfer.to"))
            HStack(spacing: 8) {
                currencyMenu
                FormAmountDisplay(
                    state: calculatorState,
                    currency: selectedCurrency,
                    tint: .income,
                    maxFontSize: 40
                ) {
                    setKeypadShown(!showCalculator)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    /// «Куда»: the account, «Станет», the rate when the currencies differ,
    /// and what arrives — in green.
    private var destinationBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                accountMenu(selection: toSelection, account: toAccount, title: String(localized: "transfer.to"))
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if let after = becomesText {
                        balanceCaption(String(localized: "transfer.form.becomes"), after)
                    }
                    if let rate = rateText {
                        Text(rate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            Text(arrivingText)
                .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(calculatorState.getResult() == nil ? Color.secondary.opacity(0.6) : Color.income)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: arrivingText)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground).opacity(0.6)))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
    }

    private var swapButton: some View {
        Button {
            HapticManager.selection()
            withAnimation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.2)) {
                let from = fromAccountId
                fromAccountId = toAccountId
                toAccountId = from
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(.systemGroupedBackground)))
                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(fromAccountId == nil || toAccountId == nil)
        .accessibilityLabel(String(localized: "transfer.form.swap"))
    }

    private func balanceCaption(_ title: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    /// The account card; a tap lists the money accounts — picking the
    /// other end's account swaps the two.
    private func accountMenu(selection: Binding<String?>, account: Account?, title: String) -> some View {
        Menu {
            Picker(selection: selection) {
                ForEach(accounts) { account in
                    // One Text per row: menu rows drop a second one.
                    Text(verbatim: "\(account.icon) \(account.name)").tag(account.id as String?)
                }
            } label: {
                EmptyView()
            }
        } label: {
            if let account {
                FormAccountCard(account: account, balance: balanceText(account))
            } else {
                Text(String(localized: "common.notSelected"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 132, height: FormAccountCard.height)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    )
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(account?.name ?? String(localized: "common.notSelected"))
    }

    /// The entry currency; it follows «Откуда» until picked by hand (M4).
    private var currencyMenu: some View {
        Menu {
            ForEach(UserCurrencyPreferences.shared.activeCurrencies) { c in
                Button {
                    currencyPickerSelection.wrappedValue = c
                } label: {
                    if c == selectedCurrency {
                        Label("\(c.symbol)  \(c.code)", systemImage: "checkmark")
                    } else {
                        Text("\(c.symbol)  \(c.code)")
                    }
                }
            }
            Divider()
            Button {
                showFullCurrencyPicker = true
            } label: {
                Label(String(localized: "currencyPicker.allCurrencies"), systemImage: "ellipsis.circle")
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedCurrency.code)
                    .font(.footnote.weight(.semibold))
                    .monospaced()
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "common.currency"))
        .accessibilityValue("\(selectedCurrency.symbol) \(selectedCurrency.localizedName)")
        .sheet(isPresented: $showFullCurrencyPicker) {
            CurrencyPickerView(selection: currencyPickerSelection)
        }
    }

    private var commentField: some View {
        TextField(String(localized: "transfer.comment"), text: $description)
            .focused($commentFocused)
            .submitLabel(.done)
            .onSubmit { commentFocused = false }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    // MARK: Numbers

    private func loadBalances() {
        let store = appViewModel.dataStore
        var balances: [String: Decimal] = [:]
        for account in accounts {
            balances[account.id] = store.nativeBalance(for: account).displayAmount
        }
        nativeBalances = balances
        hiddenBalances = HiddenBalancesStore.get()
    }

    private func balanceText(_ account: Account) -> String {
        FormAccountBalance.text(
            nativeBalances[account.id],
            account: account,
            hidden: hiddenBalances,
            currencyManager: appViewModel.currencyManager
        )
    }

    /// The typed amount in `account`'s currency; nil without a rate.
    private func amount(in account: Account) -> Decimal? {
        let amount = calculatorState.getResult() ?? 0
        guard account.currencyCode != selectedCurrency else { return amount }
        return PriceScanMath.convert(
            amount, from: selectedCurrency.code, to: account.currencyCode.code,
            rates: appViewModel.currencyManager.rates
        )
    }

    private func format(_ value: Decimal, _ account: Account) -> String {
        let text = appViewModel.currencyManager.formatInCurrency(value, currency: account.currencyCode)
        return value < 0 ? CurrencyManager.signed(text, prefix: "-") : text
    }

    /// «Останется» on «Откуда» after this transfer — a new one only (an
    /// edited transfer is already in the balance).
    private var remainingText: String? {
        guard !isEditing, let account = fromAccount, !hiddenBalances.contains(account.id),
              let balance = nativeBalances[account.id], let moved = amount(in: account) else { return nil }
        return format(TransferFormNumbers.after(balance: balance, moved: moved, incoming: false), account)
    }

    /// «Станет» on «Куда» after this transfer.
    private var becomesText: String? {
        guard !isEditing, let account = toAccount, !hiddenBalances.contains(account.id),
              let balance = nativeBalances[account.id], let moved = amount(in: account) else { return nil }
        return format(TransferFormNumbers.after(balance: balance, moved: moved, incoming: true), account)
    }

    /// «1 $ ≈ 82,1 ₽», with the rate's age when it is old.
    private var rateText: String? {
        guard let account = toAccount, account.currencyCode != selectedCurrency else { return nil }
        let cm = appViewModel.currencyManager
        guard let line = PriceScanMath.rateLine(from: selectedCurrency, to: account.currencyCode, rates: cm.rates) else {
            return String(format: String(localized: "priceScan.noRate %@"), account.currencyCode.code)
        }
        switch PriceScanMath.rateAge(from: selectedCurrency.code, to: account.currencyCode.code, quotedAt: cm.rateQuotedAt) {
        case .fresh:
            return line
        case .stale(let date):
            return line + " · " + String(format: String(localized: "priceScan.rate.stale %@"), AppDateFormatters.dayMonth.string(from: date))
        case .approximate:
            return line + " · " + String(localized: "priceScan.rate.approximate")
        }
    }

    /// What arrives on «Куда», in its currency.
    private var arrivingText: String {
        guard let account = toAccount else {
            return TransactionFormView.formatRawAmount(calculatorState.getResult() ?? 0, currency: selectedCurrency)
        }
        guard let value = amount(in: account) else { return "—" }
        return format(value, account)
    }

    private func prefillIfEditing() {
        guard let tx = editingTransaction else {
            // Quick entry named another currency («€20»): kept as if picked
            // by hand (it then survives a change of the source account).
            if let prefillCurrency {
                entryCurrency.userSelected(prefillCurrency)
                return
            }
            // M4: the source account's currency, not the display currency.
            let source = fromAccountId.flatMap { id in accounts.first(where: { $0.id == id }) }
            entryCurrency.load(source?.currencyCode ?? appViewModel.currencyManager.selectedCurrency)
            return
        }

        let cm = appViewModel.currencyManager
        let dataStore = appViewModel.dataStore

        description = tx.description ?? ""

        // D8: keep the stored time — see `TransactionFormDates`.
        if let txDate = TransactionFormDates.parse(rawDateTime: tx.rawDateTime, fallbackDate: tx.date) {
            date = txDate
        }

        // Resolve the transfer pair. Source = expense leg, destination = income leg.
        let pair: Transaction?
        if let groupId = tx.transferGroupId {
            pair = dataStore.transactions.first { $0.transferGroupId == groupId && $0.id != tx.id }
        } else {
            pair = nil
        }
        let sourceLeg: Transaction
        let destLeg: Transaction?
        if tx.isLegacySingleRowTransfer {
            // M15: one row, one known side.
            sourceLeg = tx
            destLeg = nil
            if tx.movesMoneyOut {
                fromAccountId = tx.accountId
            } else {
                toAccountId = tx.accountId
            }
        } else if tx.movesMoneyOut {
            sourceLeg = tx
            destLeg = pair
            fromAccountId = tx.accountId
            toAccountId = pair?.accountId
        } else {
            sourceLeg = pair ?? tx
            destLeg = pair == nil ? nil : tx
            fromAccountId = pair?.accountId ?? tx.accountId
            toAccountId = tx.accountId
        }

        // Recover the user's original entry. If a leg has `foreignAmount`/
        // `foreignCurrency`, that's the user's input verbatim. Otherwise the
        // entry was in the source account's currency — derive from
        // `sourceLeg.amountNative` + that account's currency.
        let entryLeg = (sourceLeg.foreignAmount != nil ? sourceLeg : (destLeg?.foreignAmount != nil ? destLeg : nil)) ?? sourceLeg
        if let foreign = entryLeg.foreignAmount,
           let foreignCur = entryLeg.foreignCurrency,
           let code = Currency(code: foreignCur.uppercased()) {
            entryCurrency.load(code)
            calculatorState.setValue(abs(foreign))
        } else {
            // Fall back to the source leg's account currency.
            let srcAccount = dataStore.account(withId: sourceLeg.accountId)
            let srcCode = srcAccount?.currencyCode ?? cm.dataCurrency
            entryCurrency.load(srcCode)
            calculatorState.setValue(abs(sourceLeg.amountNative.displayAmount))
        }

        baseline = Baseline(
            amount: calculatorState.getResult(),
            currency: selectedCurrency,
            fromAccountId: fromAccountId,
            toAccountId: toAccountId
        )
    }

    private func save() async {
        if let legacy = legacyRow {
            await saveLegacyRow(legacy)
            return
        }
        guard let amountValue = calculatorState.getResult(),
              amountValue > 0,
              let fromId = fromAccountId,
              let toId = toAccountId else {
            errorMessage = String(localized: "transfer.fillAllFields")
            return
        }

        // D8: write the full wall-clock timestamp. The picker edits only the
        // day, so an edit keeps the stored time (it used to write the bare
        // date — midnight — on every save).
        let dateStr = TransactionFormDates.string(from: date)
        let desc = description.isEmpty ? nil : description

        // ADR-001: each leg of the transfer must be stored in its OWN
        // account's currency. Cross-currency entry currency lives in
        // `foreign_*`. Using a single base-currency value for both legs
        // (the prior behavior) wrote 39 747 RUB into a USD leg which
        // the read-path then summed as USD, sending the destination
        // balance ~75× too far in the wrong direction.
        let cm = appViewModel.currencyManager
        let dataStore = appViewModel.dataStore
        guard let fromAccount = accounts.first(where: { $0.id == fromId }),
              let toAccount = accounts.first(where: { $0.id == toId }) else {
            errorMessage = String(localized: "transfer.fillAllFields")
            return
        }

        // Existing legs when editing. Source = expense leg, destination =
        // income leg (same resolution as `prefillIfEditing`).
        var expenseLeg: Transaction?
        var incomeLeg: Transaction?
        if let tx = editingTransaction, let groupId = tx.transferGroupId {
            let pair = dataStore.transactions.first { $0.transferGroupId == groupId && $0.id != tx.id }
            if tx.movesMoneyOut {
                expenseLeg = tx
                incomeLeg = pair
            } else {
                expenseLeg = pair ?? tx
                incomeLeg = pair != nil ? tx : nil
            }
        }

        // M10: nothing about the money changed → keep both legs as stored.
        let unchanged = isEditing && baseline == Baseline(
            amount: amountValue,
            currency: selectedCurrency,
            fromAccountId: fromId,
            toAccountId: toId
        )

        // M3: a leg whose currency cannot be converted is refused, never
        // written 1:1. M5: only real, recent quotes are frozen into a leg.
        let rates = await cm.ratesForWrite([
            selectedCurrency.code, fromAccount.currencyCode.code, toAccount.currencyCode.code,
        ])
        let fromLeg: LegFields
        let toLeg: LegFields
        do {
            fromLeg = try Self.legFields(
                amountValue: amountValue, entryCurrency: selectedCurrency, account: fromAccount,
                rates: rates, unchangedLeg: unchanged ? expenseLeg : nil
            )
            toLeg = try Self.legFields(
                amountValue: amountValue, entryCurrency: selectedCurrency, account: toAccount,
                rates: rates, unchangedLeg: unchanged ? incomeLeg : nil
            )
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
            return
        }

        isLoading = true
        do {
            // Always source user_id from the live Supabase session.
            // `dataStore.profile?.id` can be stale right after sign-in or
            // token refresh, and mismatch → RLS violation on INSERT.
            let userId = try await SupabaseManager.shared.currentUserId()
            // The new legs — «Записано · Отменить» deletes the pair.
            var created: [String] = []

            if let tx = editingTransaction, tx.transferGroupId != nil {
                // Editing: update both sides of the transfer
                let expenseTxId = expenseLeg?.id ?? tx.id
                let incomeTxId = incomeLeg?.id

                try await dataStore.updateTransaction(id: expenseTxId, UpdateTransactionInput(
                    amount: fromLeg.amountInAccount,
                    amount_native: fromLeg.amountInAccount,
                    currency: fromLeg.currencyLabel,
                    foreign_amount: fromLeg.foreignAmount,
                    foreign_currency: fromLeg.foreignCurrency,
                    fx_rate: fromLeg.fxRate,
                    date: dateStr,
                    description: desc,
                    account_id: fromId,
                    replaceCurrencyFields: true
                ))

                if let incomeId = incomeTxId {
                    try await dataStore.updateTransaction(id: incomeId, UpdateTransactionInput(
                        amount: toLeg.amountInAccount,
                        amount_native: toLeg.amountInAccount,
                        currency: toLeg.currencyLabel,
                        foreign_amount: toLeg.foreignAmount,
                        foreign_currency: toLeg.foreignCurrency,
                        fx_rate: toLeg.fxRate,
                        date: dateStr,
                        description: desc,
                        account_id: toId,
                        replaceCurrencyFields: true
                    ))
                }
            } else {
                // Creating new transfer
                let groupId = UUID().uuidString

                let outLeg = try await dataStore.addTransaction(CreateTransactionInput(
                    user_id: userId,
                    account_id: fromId,
                    amount: fromLeg.amountInAccount,
                    amount_native: fromLeg.amountInAccount,
                    currency: fromLeg.currencyLabel,
                    foreign_amount: fromLeg.foreignAmount,
                    foreign_currency: fromLeg.foreignCurrency,
                    fx_rate: fromLeg.fxRate,
                    type: TransactionType.expense.rawValue,
                    date: dateStr,
                    description: desc,
                    category_id: nil,
                    merchant_name: nil,
                    transfer_group_id: groupId
                ))
                created.append(outLeg.id)
                let inLeg = try await dataStore.addTransaction(CreateTransactionInput(
                    user_id: userId,
                    account_id: toId,
                    amount: toLeg.amountInAccount,
                    amount_native: toLeg.amountInAccount,
                    currency: toLeg.currencyLabel,
                    foreign_amount: toLeg.foreignAmount,
                    foreign_currency: toLeg.foreignCurrency,
                    fx_rate: toLeg.fxRate,
                    type: TransactionType.income.rawValue,
                    date: dateStr,
                    description: desc,
                    category_id: nil,
                    merchant_name: nil,
                    transfer_group_id: groupId
                ))
                created.append(inLeg.id)
            }
            await onSave()
            HapticManager.success()
            showSavedToast(created: created, amount: amountValue, from: fromAccount, to: toAccount)
            dismiss()
        } catch {
            HapticManager.error()
            errorMessage = FormErrorMessage.text(for: error)
        }

        isLoading = false
    }

    /// «Записано: Тинькофф → Наличные 5 000 ₽ · Отменить» for a new
    /// transfer, «Изменения сохранены» for an edit.
    private func showSavedToast(created: [String], amount: Decimal, from: Account?, to: Account?) {
        guard !created.isEmpty else {
            UndoToastCenter.shared.showChangesSaved()
            return
        }
        let title = [from?.name, to?.name].compactMap { $0 }.joined(separator: " → ")
        UndoToastCenter.shared.showSaved(
            label: UndoToastSchedule.label(
                title: title.isEmpty ? String(localized: "transaction.transfer") : title,
                amount: TransactionFormView.formatRawAmount(amount, currency: selectedCurrency)
            ),
            transactionIds: created,
            dataStore: appViewModel.dataStore
        )
    }

    /// Per-leg amount + foreign-currency fields, derived from the user's
    /// entry (amountValue in entryCurrency) projected onto a single account.
    /// `foreign_*` is set only when entryCurrency ≠ account.currency.
    struct LegFields: Equatable {
        let amountInAccount: Decimal
        let currencyLabel: String
        let foreignAmount: Decimal?
        let foreignCurrency: String?
        let fxRate: Decimal?
    }

    /// - `unchangedLeg`: the stored leg on this account when the caller saw
    ///   amount, currency and accounts unchanged → its amounts and frozen
    ///   rate are kept verbatim (M10).
    /// - Throws `MissingFXRateError` when the entry has to be converted and
    ///   a rate is missing (M3) — no 1:1 leg is ever produced.
    static func legFields(
        amountValue: Decimal,
        entryCurrency: CurrencyCode,
        account: Account,
        rates: [String: Double],
        unchangedLeg: Transaction? = nil
    ) throws -> LegFields {
        let accountCode = account.currencyCode
        let currencyLabel = accountCode.code
        if let stored = unchangedLeg, stored.accountId == account.id {
            return LegFields(
                amountInAccount: stored.amountNative.displayAmount,
                currencyLabel: currencyLabel,
                foreignAmount: stored.foreignAmount,
                foreignCurrency: stored.foreignCurrency,
                fxRate: stored.fxRate
            )
        }
        if entryCurrency == accountCode {
            return LegFields(
                amountInAccount: amountValue,
                currencyLabel: currencyLabel,
                foreignAmount: nil,
                foreignCurrency: nil,
                fxRate: nil
            )
        }
        let amountInAccount = try TransactionMath.convertForStorage(
            amountValue, from: entryCurrency.code, to: accountCode.code, rates: rates
        )
        let fxRate: Decimal? = amountValue != 0 ? (amountInAccount / amountValue) : nil
        return LegFields(
            amountInAccount: amountInAccount,
            currencyLabel: currencyLabel,
            foreignAmount: amountValue,
            foreignCurrency: entryCurrency.code,
            fxRate: fxRate
        )
    }

    static func legFields(amountValue: Decimal, entryCurrency: CurrencyCode, account: Account, cm: CurrencyManager) throws -> LegFields {
        try legFields(amountValue: amountValue, entryCurrency: entryCurrency, account: account, rates: cm.writeRates())
    }

    // MARK: - Legacy one-row transfer (M15)

    private func saveLegacyRow(_ stored: Transaction) async {
        let accountId = stored.movesMoneyOut ? fromAccountId : toAccountId
        guard let amountValue = calculatorState.getResult(), amountValue > 0,
              let accountId,
              let account = accounts.first(where: { $0.id == accountId }) else {
            errorMessage = String(localized: "transfer.fillAllFields")
            return
        }
        let cm = appViewModel.currencyManager
        let unchanged = baseline == Baseline(
            amount: amountValue, currency: selectedCurrency,
            fromAccountId: fromAccountId, toAccountId: toAccountId
        )
        let rates = await cm.ratesForWrite([selectedCurrency.code, account.currencyCode.code])
        let input: UpdateTransactionInput
        do {
            input = try Self.legacyRowUpdate(
                stored: stored,
                amountValue: amountValue,
                entryCurrency: selectedCurrency,
                account: account,
                rates: rates,
                unchanged: unchanged,
                date: TransactionFormDates.string(from: date),
                description: description.isEmpty ? nil : description
            )
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
            return
        }
        isLoading = true
        do {
            try await appViewModel.dataStore.updateTransaction(id: stored.id, input)
            await onSave()
            HapticManager.success()
            UndoToastCenter.shared.showChangesSaved()
            dismiss()
        } catch {
            HapticManager.error()
            errorMessage = FormErrorMessage.text(for: error)
        }
        isLoading = false
    }

    /// The in-place update of a legacy one-row transfer: still ONE `.transfer`
    /// row whose sign is its direction (`NativeBalance.signedAmount`), on
    /// `account` (the user may move it to another account of the same side).
    /// No second leg is created — the counter-account was never recorded and
    /// its balance never moved.
    static func legacyRowUpdate(
        stored: Transaction,
        amountValue: Decimal,
        entryCurrency: CurrencyCode,
        account: Account,
        rates: [String: Double],
        unchanged: Bool,
        date: String,
        description: String?
    ) throws -> UpdateTransactionInput {
        let leg = try legFields(
            amountValue: amountValue, entryCurrency: entryCurrency, account: account,
            rates: rates, unchangedLeg: unchanged ? stored : nil
        )
        let sign: Decimal = stored.movesMoneyOut ? -1 : 1
        let native = sign * abs(leg.amountInAccount)
        return UpdateTransactionInput(
            amount: native,
            amount_native: native,
            currency: leg.currencyLabel,
            foreign_amount: leg.foreignAmount.map { sign * abs($0) },
            foreign_currency: leg.foreignCurrency,
            fx_rate: leg.fxRate.map { abs($0) },
            date: date,
            description: description,
            account_id: account.id,
            replaceCurrencyFields: true
        )
    }

    /// DISPLAY-ONLY conversion (same contract as
    /// `TransactionFormView.crossConvert`): returns the input unchanged when
    /// either rate is missing. Never used to build a leg — see `legFields`.
    static func crossConvert(amount: Decimal, from: CurrencyCode, to: CurrencyCode, using cm: CurrencyManager) -> Decimal {
        guard from != to else { return amount }
        guard let fromRate = cm.rates[from.code], fromRate > 0,
              let toRate   = cm.rates[to.code],   toRate > 0 else {
            return amount
        }
        return amount / Decimal(fromRate) * Decimal(toRate)
    }
}
