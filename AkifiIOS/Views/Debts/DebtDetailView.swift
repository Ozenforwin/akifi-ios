import SwiftUI

/// One person: balance, the two actions that fit it, «Долг погашен» /
/// archive state, history of movements (the legs on the debt account),
/// close / reopen / delete.
struct DebtDetailView: View {
    let accountId: String

    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var activeAction: DebtAction?
    @State private var editingLeg: Transaction?
    @State private var showEditDetails = false
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String?
    /// A movement waiting for «Удалить?» (it used to go on the first tap).
    @State private var pendingDeleteLeg: Transaction?

    private var dataStore: DataStore { appViewModel.dataStore }
    private var debts: DebtsStore { appViewModel.debts }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    var body: some View {
        Group {
            if let entry = debts.entry(accountId: accountId, dataStore: dataStore) {
                content(entry)
            } else {
                ContentUnavailableView(String(localized: "debts.notFound"), systemImage: "person.crop.circle.badge.questionmark")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ entry: DebtEntry) -> some View {
        let movements = DebtMath.movements(accountId: accountId, transactions: dataStore.transactions)
        let kinds = DebtMath.movementActions(
            initialBalance: dataStore.account(withId: accountId)?.initialBalance ?? 0,
            legs: movements
        )
        List {
            Section {
                header(entry)
            }

            if entry.isOpen {
                // Paid off: close it here — the one place (the movement
                // form used to ask in an alert over itself).
                if entry.balance == 0 && entry.hasDetails && !movements.isEmpty {
                    Section {
                        settledCard
                    } footer: {
                        Text(String(localized: "debts.close.hint"))
                    }
                }
                Section {
                    actionRow(entry)
                }
            } else if entry.hasDetails {
                Section {
                    Button {
                        Task { await setClosed(false) }
                    } label: {
                        Label(String(localized: "debts.reopen"), systemImage: "arrow.uturn.backward")
                    }
                } footer: {
                    Text(String(localized: "debts.closed.footer"))
                }
            }

            if !entry.hasDetails {
                Section {
                    Button {
                        showEditDetails = true
                    } label: {
                        Label(String(localized: "debts.details.missing"), systemImage: "square.and.pencil")
                    }
                }
            }

            Section(String(localized: "debts.history")) {
                if movements.isEmpty {
                    Text(String(localized: "debts.history.empty"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(movements) { leg in
                        Button {
                            editingLeg = leg
                        } label: {
                            DebtMovementRow(
                                leg: leg,
                                action: kinds[leg.id] ?? (DebtMath.signedEffect(leg) >= 0 ? .lend : .gotRepaid),
                                currency: entry.currency
                            )
                        }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeleteLeg = leg
                            } label: {
                                Label(String(localized: "common.delete"), systemImage: "trash")
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Color.expense)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(entry.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showEditDetails = true
                    } label: {
                        Label(String(localized: "debts.editDetails"), systemImage: "pencil")
                    }
                    if entry.hasDetails {
                        Button {
                            Task { await setClosed(!entry.isClosed) }
                        } label: {
                            if entry.isClosed {
                                Label(String(localized: "debts.reopen"), systemImage: "arrow.uturn.backward")
                            } else {
                                Label(String(localized: "debts.close"), systemImage: "checkmark.circle")
                            }
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label(String(localized: "debts.delete"), systemImage: "trash")
                    }
                } label: {
                    Label(String(localized: "common.more"), systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $activeAction) { action in
            DebtMovementSheet(debtAccountId: accountId, action: action)
        }
        .sheet(item: $editingLeg) { leg in
            DebtMovementSheet(debtAccountId: accountId, editing: leg)
        }
        .sheet(isPresented: $showEditDetails) {
            DebtFormSheet(mode: .edit(entry))
        }
        .confirmationDialog(
            String(localized: "debts.movement.delete.title"),
            isPresented: Binding(
                get: { pendingDeleteLeg != nil },
                set: { if !$0 { pendingDeleteLeg = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeleteLeg
        ) { leg in
            Button(String(localized: "common.delete"), role: .destructive) {
                Task {
                    // DataStore reports a failure in the top banner.
                    if await dataStore.deleteTransaction(leg) {
                        HapticManager.medium()
                    } else {
                        HapticManager.error()
                    }
                }
            }
        } message: { _ in
            Text(String(localized: "debts.movement.delete.message"))
        }
        .confirmationDialog(
            String(localized: "debts.delete.title"),
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button(String(localized: "debts.delete"), role: .destructive) {
                Task { await deletePerson() }
            }
            if entry.isOpen && entry.hasDetails {
                Button(String(localized: "debts.close")) {
                    Task { await setClosed(true) }
                }
            }
        } message: {
            Text(String(localized: "debts.delete.message"))
        }
    }

    // MARK: - Header

    private func header(_ entry: DebtEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                DebtAvatar(name: entry.name, color: entry.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(DebtFormat.directionCaption(entry.direction))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(DebtFormat.amount(entry.balance, currency: entry.currency, cm: cm))
                        .font(.largeTitle)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(DebtFormat.color(entry.direction))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
            }
            if entry.isOverdue {
                Label(String(localized: "debts.overdue"), systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.warning)
            }
            // «Вернуть до» means nothing once nobody owes anything.
            if entry.isOpen, entry.balance != 0, let due = DebtFormat.dueDate(entry.dueDate) {
                Label(String(localized: "debts.dueDate.short \(due)"), systemImage: entry.remind ? "bell" : "calendar")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let contact = entry.contact {
                Label(contact, systemImage: "phone")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let note = entry.note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if entry.isClosed {
                Label(String(localized: "debts.closed"), systemImage: "archivebox")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    /// «Долг погашен» + «Закрыть долг».
    private var settledCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "debts.settled.title"), systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(Color.income)
            Button {
                Task { await setClosed(true) }
            } label: {
                Text(String(localized: "debts.close"))
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.income)
        }
        .padding(.vertical, 6)
    }

    /// Two buttons that fit the balance (`DebtMath.suggestedActions`): the
    /// repayment first and filled while someone owes, then more of the same
    /// debt; at zero a new loan either way.
    private func actionRow(_ entry: DebtEntry) -> some View {
        let actions = DebtMath.suggestedActions(balance: entry.balance)
        return HStack(spacing: 10) {
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                let prominent = index == 0 && entry.balance != 0
                Button {
                    activeAction = action
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(DebtActionButtonStyle(prominent: prominent))
                .tint(action.movesIntoDebt ? Color.accent : Color.income)
            }
        }
        .buttonStyle(.borderless)
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
    }

    private func setClosed(_ closed: Bool) async {
        do {
            try await debts.setClosed(accountId: accountId, closed: closed, dataStore: dataStore)
            errorMessage = nil
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
        }
    }

    private func deletePerson() async {
        do {
            try await debts.delete(accountId: accountId, dataStore: dataStore)
            dismiss()
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
        }
    }
}

/// `.borderedProminent` for the main action, `.bordered` for the other.
private struct DebtActionButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            // White icon too: the list tinted it the fill's own colour.
            content.buttonStyle(.borderedProminent).foregroundStyle(.white)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

/// One movement of a debt: what it was («Дал в долг», «Мне вернули»…),
/// when, through which real account, and the amount from the wallet's
/// side — «−» left my account, «+» came in (it showed the debt's own sign,
/// so a loan read «+25 000», and «Деньги ему / от него» whoever it was).
struct DebtMovementRow: View {
    let leg: Transaction
    let action: DebtAction
    let currency: String
    @Environment(AppViewModel.self) private var appViewModel

    var body: some View {
        let dataStore = appViewModel.dataStore
        let partner = dataStore.derivedCache.transactionIndex(for: dataStore).transferPartner(of: leg)
        let realAccount = dataStore.account(withId: partner?.accountId)
        let amount = DebtFormat.amount(DebtMath.signedEffect(leg), currency: currency, cm: appViewModel.currencyManager)
        HStack(spacing: 12) {
            Image(systemName: action.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(action.isMoneyIn ? Color.income : Color.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(.body)
                HStack(spacing: 4) {
                    Text(DebtFormat.movementDate(leg.date))
                        .layoutPriority(1)
                    if let realAccount {
                        Text("· \(realAccount.name)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text((action.isMoneyIn ? "+" : "−") + amount)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(action.isMoneyIn ? Color.income : Color.primary)
                if leg.status == "pending" {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .accessibilityLabel(String(localized: "tx.pendingSync"))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
