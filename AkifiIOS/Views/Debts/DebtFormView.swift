import SwiftUI

/// Sheet wrapper for adding a person or editing a debt's details.
struct DebtFormSheet: View {
    let mode: DebtForm.Mode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DebtForm(mode: mode) { dismiss() }
        }
    }
}

/// «Дал в долг» / «Взял в долг» for a new person — кому, сколько, с какого
/// счёта, срок — in one sheet (contract §A5: `create_debt`, then the first
/// transfer); or editing a debt's details. A new debt always starts with
/// money and is kept in the amount's currency.
struct DebtForm: View {
    enum Mode {
        /// `initial`: preselected first movement (quick add «Дал/Взял в долг»).
        case create(initial: DebtAction?)
        case edit(DebtEntry)
    }

    let mode: Mode
    /// false when pushed (quick add): the back button is there, and a
    /// second «Отмена» squeezed the title to «Дал в…».
    var showsCancel = true
    let onDone: () -> Void

    @Environment(AppViewModel.self) private var appViewModel
    @State private var name = ""
    @State private var contact = ""
    @State private var currency: Currency = .rub
    @State private var hasDueDate = false
    @State private var dueDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var remind = false
    @State private var note = ""
    @State private var firstAction: DebtAction?
    @State private var amountText = ""
    @State private var realAccountId: String?
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// A debt `create_debt` already wrote — a retry only records the movement.
    @State private var createdAccount: Account?
    /// «Уже есть в «Долгах»» picked: the money goes on this person's debt
    /// (reopened if archived) instead of a second person of the same name.
    @State private var existingTarget: DebtEntry?
    @State private var didPrefill = false
    @FocusState private var nameFocused: Bool

    private var dataStore: DataStore { appViewModel.dataStore }
    private var debts: DebtsStore { appViewModel.debts }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    private var isCreate: Bool {
        if case .create = mode { return true }
        return false
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var amount: Decimal? { DebtFormat.parseAmount(amountText) }

    /// Debts already in «Долги» under the typed name.
    private var nameMatches: [DebtEntry] {
        guard isCreate, createdAccount == nil, existingTarget == nil else { return [] }
        return DebtMath.matches(name: trimmedName, in: debts.entries(dataStore: dataStore))
    }

    private var isValid: Bool {
        if existingTarget != nil { return amount != nil && realAccountId != nil }
        guard (1...120).contains(trimmedName.count), contact.count <= 200, note.count <= 2000 else { return false }
        // A debt always starts with money: «Я дал» / «Я взял» и сумма.
        if isCreate { return amount != nil && realAccountId != nil }
        return true
    }

    private var action: DebtAction { firstAction ?? .lend }

    var body: some View {
        Form {
            if isCreate {
                // «Я дал» / «Я взял», кому, сколько, с какого счёта — one
                // sheet. The person is created on save; the debt is kept in
                // the amount's currency (no separate currency choice, no
                // «без суммы» — device feedback 2026-11-28).
                Section {
                    Picker(String(localized: "debts.form.first"), selection: Binding(
                        get: { action },
                        set: { firstAction = $0; HapticManager.selection() }
                    )) {
                        Text(String(localized: "debts.form.first.lend")).tag(DebtAction.lend)
                        Text(String(localized: "debts.form.first.borrow")).tag(DebtAction.borrow)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(createdAccount != nil)
                }
            }

            if let existingTarget {
                Section {
                    DebtRow(entry: existingTarget)
                    Button(String(localized: "debts.form.existing.separate")) {
                        self.existingTarget = nil
                        HapticManager.selection()
                    }
                } footer: {
                    Text(existingTarget.isClosed
                         ? String(localized: "debts.form.existing.reopens")
                         : String(localized: "debts.form.existing.selected"))
                }
            } else {
                Section {
                    TextField(String(localized: "debts.form.name"), text: $name)
                        .textContentType(.name)
                        .focused($nameFocused)
                        .disabled(createdAccount != nil)
                    TextField(String(localized: "debts.form.contact"), text: $contact)
                        .textContentType(.telephoneNumber)
                }
            }

            if !nameMatches.isEmpty {
                Section {
                    ForEach(nameMatches) { entry in
                        Button {
                            useExisting(entry)
                        } label: {
                            DebtRow(entry: entry)
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text(String(localized: "debts.form.existing.header"))
                } footer: {
                    Text(String(localized: "debts.form.existing.footer"))
                }
            }

            if isCreate {
                moneySection
            }

            if existingTarget == nil {
                detailsSections
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Color.expense)
                }
            }
        }
        .navigationTitle(isCreate ? action.title : String(localized: "debts.editDetails"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { onDone() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "common.save")) {
                    Task { await save() }
                }
                .disabled(!isValid || isSaving)
            }
        }
        .onAppear(perform: prefill)
    }

    /// Due date, reminder, note — a new person's or the edited one's.
    @ViewBuilder
    private var detailsSections: some View {
        Section {
            Toggle(String(localized: "debts.form.dueDate"), isOn: $hasDueDate.animation())
            if hasDueDate {
                DatePicker(String(localized: "debts.form.dueDate.date"), selection: $dueDate, displayedComponents: .date)
                Toggle(String(localized: "debts.form.remind"), isOn: $remind)
            }
        } footer: {
            if hasDueDate && remind {
                Text(String(localized: "debts.form.remind.footer"))
            }
        }

        Section(String(localized: "debts.form.note")) {
            TextField(String(localized: "debts.form.note.placeholder"), text: $note, axis: .vertical)
                .lineLimit(2...6)
        }
    }

    /// Switches the form to «write into this person's debt».
    private func useExisting(_ entry: DebtEntry) {
        existingTarget = entry
        nameFocused = false
        if let code = Currency(code: entry.currency) { currency = code }
        realAccountId = DebtMath.defaultRealAccountId(
            for: action, debtAccountId: entry.accountId, transactions: dataStore.transactions,
            moneyAccountIds: Set(dataStore.accounts.map(\.id))
        ) ?? realAccountId
        HapticManager.selection()
    }

    @ViewBuilder
    private var moneySection: some View {
        Section {
            HStack {
                TextField(String(localized: "debts.amount.placeholder"), text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.title3.monospacedDigit())
                ActiveCurrencyPicker(selection: $currency)
                    .disabled(createdAccount != nil)
            }
            Picker(action == .lend ? String(localized: "debts.account.from") : String(localized: "debts.account.to"),
                   selection: $realAccountId) {
                ForEach(dataStore.accounts) { acc in
                    Text("\(acc.icon) \(acc.name)").tag(acc.id as String?)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text(String(localized: "common.amount"))
        } footer: {
            if createdAccount != nil {
                Text(String(localized: "debts.form.retryMovement"))
            } else if existingTarget == nil {
                // The currency is fixed for a NEW debt; an existing one
                // keeps its own and converts the amount.
                Text(String(localized: "debts.form.amount.footer"))
            }
        }
    }

    private func prefill() {
        guard !didPrefill else { return }
        didPrefill = true
        realAccountId = (dataStore.accounts.first(where: \.isPrimary) ?? dataStore.accounts.first)?.id
        switch mode {
        case .create(let initial):
            firstAction = initial ?? .lend
            currency = cm.dataCurrency
            nameFocused = true
        case .edit(let entry):
            name = entry.name
            contact = entry.contact ?? ""
            currency = Currency(code: entry.currency) ?? cm.dataCurrency
            if let day = AppDateFormatters.day(entry.dueDate) {
                hasDueDate = true
                dueDate = day
            }
            remind = entry.remind
            note = entry.note ?? ""
        }
    }

    /// The money of the form on a person already in «Долги» (reopened
    /// first when archived: a closed debt takes no movements on its screen).
    private func recordOnExisting(_ target: DebtEntry) async throws {
        guard let amount,
              let account = dataStore.account(withId: target.accountId),
              let real = dataStore.accounts.first(where: { $0.id == realAccountId }) else {
            throw DebtTransferError.notADebtAccount
        }
        if target.isClosed {
            try await debts.setClosed(accountId: target.accountId, closed: false, dataStore: dataStore)
        }
        try await debts.record(
            action, amount: amount, entryCurrency: currency, debtAccount: account,
            realAccount: real, counterpartyName: target.name, date: Date(), comment: nil,
            dataStore: dataStore, currencyManager: cm
        )
    }

    private var dueDateString: String? {
        hasDueDate ? AppDateFormatters.localDate.string(from: dueDate) : nil
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            switch mode {
            case .edit(let entry):
                try await debts.updateDetails(
                    accountId: entry.accountId, name: trimmedName, contact: contact,
                    dueDate: dueDateString, remind: hasDueDate && remind, note: note, dataStore: dataStore
                )
                onDone()
            case .create:
                if let target = existingTarget {
                    try await recordOnExisting(target)
                    HapticManager.success()
                    onDone()
                    return
                }
                let account: Account
                if let createdAccount {
                    account = createdAccount
                } else {
                    account = try await debts.createDebt(
                        DebtsStore.NewDebt(
                            name: trimmedName, currency: currency.code, contact: contact,
                            dueDate: dueDateString, remind: hasDueDate && remind, note: note
                        ),
                        dataStore: dataStore
                    )
                    createdAccount = account
                }
                if let amount,
                   let real = dataStore.accounts.first(where: { $0.id == realAccountId }) {
                    try await debts.record(
                        action, amount: amount, entryCurrency: currency, debtAccount: account,
                        realAccount: real, counterpartyName: trimmedName, date: Date(), comment: nil,
                        dataStore: dataStore, currencyManager: cm
                    )
                } else {
                    await debts.refresh(dataStore: dataStore)
                }
                HapticManager.success()
                onDone()
            }
        } catch {
            // `create_debt` succeeded but the movement failed: the person
            // stays at 0 («в расчёте»); the form keeps it and a second Save
            // only retries the movement (contract §A5).
            errorMessage = FormErrorMessage.text(for: error)
        }
    }
}

/// Entry point for quick add («+» / FAB): opens «Дал в долг» / «Взял в долг»
/// (or any of the four actions) directly. Pick an existing person or add a
/// new one — the first movement is recorded in the same flow.
///
/// For the Liquid Glass / quick-add stream (this stream does not edit
/// `ContentView` / `FABView`): add a case to the sheet router and present
///
/// ```swift
/// case .debt(let action):
///     DebtQuickActionSheet(action: action)   // .lend or .borrow
/// ```
///
/// It reads `AppViewModel` from the environment like every other sheet and
/// dismisses itself after saving.
struct DebtQuickActionSheet: View {
    let action: DebtAction
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = appViewModel.debts.entries(dataStore: appViewModel.dataStore).filter(\.isOpen)
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        DebtForm(mode: .create(initial: action == .lend || action == .borrow ? action : nil), showsCancel: false) { dismiss() }
                    } label: {
                        Label(String(localized: "debts.addPerson"), systemImage: "person.badge.plus")
                    }
                }
                if !entries.isEmpty {
                    Section(String(localized: "debts.quick.people")) {
                        ForEach(entries) { entry in
                            NavigationLink {
                                DebtMovementForm(debtAccountId: entry.accountId, mode: .new(action), showsCancel: false) { dismiss() }
                            } label: {
                                DebtRow(entry: entry)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(action.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
            }
            .task { await appViewModel.debts.refresh(dataStore: appViewModel.dataStore) }
        }
    }
}
