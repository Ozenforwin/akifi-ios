import SwiftUI

struct AccountFormView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss

    let editingAccount: Account?
    let onSave: () async -> Void

    @State private var name = ""
    @State private var selectedIcon = "💳"
    @State private var selectedColor = "#A78BFA"
    @State private var selectedCurrency: CurrencyCode = .rub
    @State private var initialBalanceText = ""
    /// What `prefill()` put into the balance field. Equal on save → the user
    /// did not touch the balance and `initial_balance` is left alone.
    @State private var prefilledBalanceText: String?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showShareSheet = false
    @State private var showDeleteConfirmation = false
    @State private var isDeleting = false
    /// The «Обложка» flow — one per form (see `AccountCoverFlow`).
    @State private var coverFlow = AccountCoverFlow()
    /// «Насыщенность», 0…100 (whole numbers; 0 = the light wash).
    @State private var cardTint: Double = 0
    /// «Текстура»: a stored key, nil = none.
    @State private var cardTexture: String?
    /// What `prefill()` loaded — unchanged on save → not sent.
    @State private var prefilledAppearance = AccountRepository.CardAppearance()
    /// The form as it opened — anything different asks before it is thrown
    /// away (UX audit, 2026-11-29: a swipe down lost every edit).
    @State private var initialSnapshot: Snapshot?
    @State private var showDiscardConfirmation = false
    /// The balance field shows its digits grouped («412 350») until it is
    /// being edited.
    @FocusState private var isBalanceFocused: Bool

    private let accountRepo = AccountRepository()

    static let icons = ["💳", "🏦", "💰", "👛", "💵", "🪙", "💎", "🏠", "🚗", "✈️", "🎓", "📱"]
    /// The colours with their names (VoiceOver reads the name).
    static let palette: [(hex: String, nameKey: String)] = [
        ("#4ADE80", "account.color.green"), ("#60A5FA", "account.color.blue"),
        ("#F472B6", "account.color.pink"), ("#FBBF24", "account.color.yellow"),
        ("#A78BFA", "account.color.violet"), ("#FB923C", "account.color.orange"),
        ("#F87171", "account.color.red"), ("#34D399", "account.color.emerald"),
        ("#38BDF8", "account.color.sky"), ("#C084FC", "account.color.lilac"),
    ]

    private var isEditing: Bool { editingAccount != nil }

    init(editingAccount: Account? = nil, onSave: @escaping () async -> Void) {
        self.editingAccount = editingAccount
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                // Live preview: the card as Home will show it, following
                // every field below (Vladimir, 2026-11-28, after another
                // app's account form).
                Section {
                    AccountCardView(account: draftAccount, balance: previewBalance)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(localized: "account.card.preview"))
                        .accessibilityValue(Text(verbatim: draftAccount.name))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .akifiAnimation(.fade, value: draftAccount.color)
                }

                Section(String(localized: "common.name")) {
                    TextField(String(localized: "account.namePlaceholder"), text: $name)
                }

                Section {
                    HStack {
                        TextField("0", text: balanceFieldText)
                            .keyboardType(.decimalPad)
                            .focused($isBalanceFocused)
                            .monospacedDigit()
                        Text(selectedCurrency.symbol)
                            .foregroundStyle(.secondary)
                    }
                    if shouldShowBasePreview {
                        HStack {
                            Text(String(localized: "account.balance.approxInBase"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(basePreview)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(String(localized: "account.balance"))
                } footer: {
                    // ADR-001: amount field is always in account.currency. No
                    // FX at save time. Display-only preview in base currency
                    // appears above when the two differ.
                    Text(String(localized: "account.balance.hint"))
                        .font(.caption)
                }

                Section {
                    HStack {
                        Text(String(localized: "settings.currency"))
                            .foregroundStyle(isCurrencyLocked ? .secondary : .primary)
                        Spacer()
                        if isCurrencyLocked {
                            // ADR-001: locked editing case — render the
                            // current code as plain text, not a Menu trigger,
                            // so the user can't open it and silently fail
                            // a change. The footer below explains why.
                            Text("\(selectedCurrency.symbol)  \(selectedCurrency.code)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            ActiveCurrencyPicker(selection: $selectedCurrency)
                        }
                    }
                    .frame(minHeight: 44)
                } header: {
                    Text(String(localized: "settings.currency"))
                } footer: {
                    if isCurrencyLocked {
                        // ADR-001: changing `account.currency` while the
                        // account still has rows would leave every
                        // `tx.amount_native` in the OLD currency while the
                        // account is now in a new one — producing the
                        // VND-as-RUB phantom on history. Blocked here and,
                        // since 20261117120000, by a server trigger (23514;
                        // a non-owner gets 42501).
                        Text(String(localized: isCurrencyOwnerOnly
                                    ? "account.currency.ownerOnly.hint"
                                    : "account.currency.locked.hint"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                // Buttons, not tap gestures (UX audit, 2026-11-29): VoiceOver
                // can pick an icon or a colour, and hears which one is chosen.
                Section(String(localized: "categories.icon")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.icons, id: \.self) { icon in
                            iconButton(icon)
                        }
                    }
                }

                Section(String(localized: "categories.color")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 8) {
                        ForEach(Self.palette, id: \.hex) { color in
                            colorButton(hex: color.hex, name: String(localized: String.LocalizationValue(color.nameKey)))
                        }
                    }
                }

                cardAppearanceSection

                // Cover photo (1.6.0) — an existing account only (the object
                // lives in the account's folder). Owner: pick / crop /
                // remove; members of a shared account: see it.
                if let acc = editingAccount, AccountCoverPolicy.supportsCover(acc) {
                    AccountCoverSection(account: acc, flow: coverFlow)
                }

                // Shared-account management — only for existing accounts.
                // Routes into ShareAccountView which exposes invite flow +
                // per-member split weights (used by settlement). We show it
                // unconditionally for edit mode; ShareAccountView itself
                // handles the "no members yet" case gracefully.
                if isEditing, let acc = editingAccount {
                    Section(String(localized: "account.sharing.section")) {
                        Button {
                            showShareSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2.fill")
                                    .foregroundStyle(Color.accent)
                                    .frame(width: 28, height: 28)
                                    .background(Color.accent.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(localized: "account.sharing.membersAndSplits"))
                                        .foregroundStyle(.primary)
                                    Text(String(localized: "account.sharing.membersAndSplits.subtitle"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .sheet(isPresented: $showShareSheet) {
                            ShareAccountView(account: acc)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }

                if let acc = editingAccount {
                    // Destructive action — separate section at the bottom so
                    // it's visually far from Save. `DELETE FROM accounts`
                    // cascades into transactions (migration 20260422160000),
                    // which is exactly what the confirmation text promises.
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            HStack {
                                Image(systemName: "trash")
                                Text(String(localized: "account.deleteAccount"))
                            }
                        }
                        .disabled(isDeleting || isSaving)
                    }
                    .confirmationDialog(
                        String(localized: "account.deleteConfirm.title"),
                        isPresented: $showDeleteConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "account.deleteConfirm.action"), role: .destructive) {
                            Task { await deleteAccount(acc) }
                        }
                        Button(String(localized: "common.cancel"), role: .cancel) { }
                    } message: {
                        Text(deleteConfirmationMessage(for: acc))
                    }
                }
            }
            .accountCoverFlow(coverFlow, account: editingAccount)
            // «Изменить счёт»: «Редактировать счёт» was cut to «Редактирова…»
            // between the two toolbar buttons.
            .navigationTitle(isEditing ? String(localized: "account.editTitle") : String(localized: "account.new"))
            .navigationBarTitleDisplayMode(.inline)
            // Edits are not lost to a swipe down: it is off while there are
            // any, and «Отмена» asks first.
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog(
                String(localized: "account.discard.title"),
                isPresented: $showDiscardConfirmation,
                titleVisibility: .visible
            ) {
                Button(String(localized: "account.discard.confirm"), role: .destructive) { dismiss() }
                Button(String(localized: "account.discard.keep"), role: .cancel) { }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) {
                        if isDirty {
                            showDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? String(localized: "common.save") : String(localized: "common.create")) {
                        Task { await save() }
                    }
                    .disabled(name.isEmpty || isSaving)
                }
            }
            .onAppear {
                guard initialSnapshot == nil else { return }
                prefill()
                initialSnapshot = currentSnapshot
            }
        }
    }

    // MARK: - Icon and colour choices

    private func iconButton(_ icon: String) -> some View {
        let isSelected = selectedIcon == icon
        return Button {
            if !isSelected { HapticManager.selection() }
            selectedIcon = icon
        } label: {
            EntityIcon(icon, hex: selectedColor, .title)
                .frame(width: 48, height: 48)
                .background(isSelected ? Color(hex: selectedColor).opacity(0.3) : .clear)
                .clipShape(Circle())
                .overlay { Circle().stroke(isSelected ? Color(hex: selectedColor) : .clear, lineWidth: 2) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A 36 pt swatch in a 44 pt target, named for VoiceOver.
    private func colorButton(hex: String, name: String) -> some View {
        let isSelected = selectedColor == hex
        return Button {
            if !isSelected { HapticManager.selection() }
            selectedColor = hex
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 36, height: 36)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Balance field

    /// Raw while typing; «412 350» otherwise.
    private var balanceFieldText: Binding<String> {
        Binding(
            get: { isBalanceFocused ? initialBalanceText : Self.groupedBalanceText(initialBalanceText) },
            set: { newValue in
                // Only typing writes; the grouped form is display only.
                guard isBalanceFocused else { return }
                initialBalanceText = newValue
            }
        )
    }

    /// «412350» → «412 350», «640.55» → «640,55» (the locale's separators,
    /// the fraction digits as typed). Anything that is not a plain number
    /// comes back unchanged. Display only: the field's text — what is
    /// saved — stays the raw digits.
    static func groupedBalanceText(_ raw: String, locale: Locale = .current) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.wholeMatch(of: /-?\d+([.,]\d{0,2})?/) != nil else { return raw }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        let fractionDigits = normalized.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        return formatter.string(from: value as NSDecimalNumber) ?? raw
    }

    // MARK: - Unsaved changes

    /// What the user can change in the form (the cover applies at once and
    /// is not part of it).
    struct Snapshot: Equatable {
        var name: String
        var icon: String
        var color: String
        var currency: String
        var balanceText: String
        var tint: Int
        var texture: String?
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name, icon: selectedIcon, color: selectedColor, currency: selectedCurrency.code,
            balanceText: initialBalanceText, tint: Int(cardTint.rounded()), texture: cardTexture
        )
    }

    private var isDirty: Bool { Self.hasUnsavedChanges(initial: initialSnapshot, current: currentSnapshot) }

    /// Unsaved edits: anything differs from how the form opened (nothing
    /// before it has opened). Pure, unit-tested.
    static func hasUnsavedChanges(initial: Snapshot?, current: Snapshot) -> Bool {
        guard let initial else { return false }
        return initial != current
    }

    // MARK: - Card appearance

    /// «Карта»: how strongly it is coloured and its texture. Saved with the
    /// form, shared with every member like the colour.
    private var cardAppearanceSection: some View {
        Section {
            tintRow
            textureRow
        } header: {
            Text(String(localized: "account.card.section"))
        } footer: {
            Text(String(localized: String.LocalizationValue(cardFooterKey)))
        }
    }

    private var cardFooterKey: String {
        editingAccount?.coverPath != nil ? "account.card.footer.cover" : "account.card.footer"
    }

    /// Whole percent, a detent tick every quarter.
    private var tintBinding: Binding<Double> {
        Binding(
            get: { cardTint },
            set: { newValue in
                let rounded = newValue.rounded()
                if Int(rounded) / 25 != Int(cardTint) / 25 { HapticManager.selection() }
                cardTint = rounded
            }
        )
    }

    private var tintRow: some View {
        AccountCardTintRow(tint: tintBinding, accent: Color(hex: selectedColor))
    }

    private var textureRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "account.card.texture.title"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    textureSwatch(nil)
                    ForEach(AccountCardTexture.allCases) { texture in
                        textureSwatch(texture)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }
        }
    }

    /// One texture choice: the colour (at least clearly coloured, so the
    /// pattern shows) with the texture, its name under it.
    private func textureSwatch(_ texture: AccountCardTexture?) -> some View {
        // A key from a newer app selects no swatch (and is kept on save).
        let isSelected = cardTexture == texture?.rawValue
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let look = AccountCardLook(colorHex: selectedColor, tint: max(Int(cardTint), 70), texture: texture?.rawValue)
        let title = String(localized: String.LocalizationValue(texture?.titleKey ?? "account.card.texture.none"))
        return Button {
            if !isSelected { HapticManager.selection() }
            cardTexture = texture?.rawValue
        } label: {
            VStack(spacing: 4) {
                AccountCardColorFill(look: look, shape: shape)
                    .frame(width: 64, height: 42)
                    .overlay {
                        shape.strokeBorder(isSelected ? Color.accent : .clear, lineWidth: 2)
                    }
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 0 and nil look the same: nil, so an untouched default stays null.
    private var currentAppearance: AccountRepository.CardAppearance {
        let tint = Int(cardTint.rounded())
        return AccountRepository.CardAppearance(tint: tint == 0 ? nil : tint, texture: cardTexture)
    }

    /// The account as the form would save it — what the preview shows.
    private var draftAccount: Account {
        var account = editingAccount ?? Account(
            id: "draft", userId: appViewModel.dataStore.profile?.id ?? "",
            name: "", icon: selectedIcon, color: selectedColor, initialBalance: 0
        )
        account.name = name.trimmingCharacters(in: .whitespaces).isEmpty
            ? String(localized: "account.namePlaceholder")
            : name
        account.icon = selectedIcon
        account.color = selectedColor
        account.currency = selectedCurrency.code.lowercased()
        account.cardTint = currentAppearance.tint
        account.cardTexture = cardTexture
        return account
    }

    /// The balance in the base currency, as the Home card shows it: the
    /// stored one while the field is untouched, else the typed amount.
    private var previewBalance: Int64 {
        if let account = editingAccount, initialBalanceText == prefilledBalanceText {
            return appViewModel.dataStore.balance(for: account)
        }
        guard let parsed = parsedBalance else { return 0 }
        let cm = appViewModel.currencyManager
        return NetWorthCalculator.convert(
            amount: Int64((parsed * 100).rounded()),
            from: selectedCurrency.code.uppercased(),
            to: cm.dataCurrency.code.uppercased(),
            rates: cm.rates.mapValues { Decimal($0) }
        )
    }

    // MARK: - Preview (base currency approx)

    /// Currency picker is locked in edit mode whenever the account has
    /// at least one transaction. Changing `account.currency` under a
    /// populated account silently mis-denominates the entire history —
    /// see Scenario 7 in `project_multi_currency_plan.md`. Fresh accounts
    /// and account creation are unaffected.
    private var isCurrencyLocked: Bool {
        guard let account = editingAccount else { return false }
        return isCurrencyOwnerOnly
            || appViewModel.dataStore.transactions.contains { $0.accountId == account.id }
    }

    /// Someone else's account shared with me: only its owner may change the
    /// currency (server trigger raises 42501 otherwise).
    private var isCurrencyOwnerOnly: Bool {
        guard let account = editingAccount, let uid = appViewModel.dataStore.profile?.id else { return false }
        return account.userId != uid
    }

    /// The value to send as `accounts.currency`: the stored string when the
    /// selection did not change (case-insensitively), so an edit of an
    /// account stored as "USD" does not even send a case-only change.
    private func currencyToSave(for account: Account) -> String {
        account.currency.caseInsensitiveCompare(selectedCurrency.code) == .orderedSame
            ? account.currency
            : selectedCurrency.code.lowercased()
    }

    /// Only show the base-currency preview when the user's base differs from
    /// the account's currency. Avoids redundant "≈ 100 ₽" under "100 ₽".
    private var shouldShowBasePreview: Bool {
        let base = appViewModel.currencyManager.dataCurrency
        return base != selectedCurrency && parsedBalance != nil
    }

    private var parsedBalance: Double? {
        let raw = initialBalanceText.replacingOccurrences(of: ",", with: ".")
        return Double(raw)
    }

    private var basePreview: String {
        guard let parsed = parsedBalance else { return "" }
        // FX: account currency → base currency.
        let cm = appViewModel.currencyManager
        let baseCode = cm.dataCurrency.code.uppercased()
        let fromCode = selectedCurrency.code.uppercased()
        let kopecks = Int64((parsed * 100).rounded())
        let fxRates = cm.rates.mapValues { Decimal($0) }
        let converted = NetWorthCalculator.convert(
            amount: kopecks,
            from: fromCode,
            to: baseCode,
            rates: fxRates
        )
        let display = Decimal(converted) / 100
        return "≈ \(cm.formatInCurrency(display, currency: cm.dataCurrency))"
    }

    // MARK: - Prefill

    private func prefill() {
        guard let account = editingAccount else { return }
        name = account.name
        selectedIcon = account.icon
        selectedColor = account.color
        selectedCurrency = account.currencyCode
        cardTint = Double(account.cardTint ?? 0)
        cardTexture = account.cardTexture
        prefilledAppearance = AccountRepository.CardAppearance(
            tint: account.cardTint == 0 ? nil : account.cardTint,
            texture: account.cardTexture
        )

        // ADR-001 / M1: the field is in account.currency, so prefill it from
        // `nativeBalance(for:)`. `balance(for:)` is FX-normalised into the
        // BASE currency (carousel contract) — prefilling with it showed a
        // $640 account as "59200" and a plain rename then saved that number
        // back as dollars.
        initialBalanceText = Self.balanceText(appViewModel.dataStore.nativeBalance(for: account))
        prefilledBalanceText = initialBalanceText
    }

    /// Kopecks → editable text ("640", "640.55"); POSIX "." so the save
    /// path's parser reads back exactly the same kopecks.
    static func balanceText(_ kopecks: Int64) -> String {
        if kopecks % 100 == 0 { return "\(kopecks / 100)" }
        return String(format: "%.2f", Double(kopecks) / 100.0)
    }

    // MARK: - Save

    private func save() async {
        isSaving = true
        do {
            // ADR-001: `initialBalanceText` is ALWAYS in `selectedCurrency`.
            // No FX conversion — the field label already shows the account's
            // own symbol.
            let enteredKopecks = Decimal(
                string: initialBalanceText.replacingOccurrences(of: ",", with: ".")
            )?.kopecks ?? 0

            if let account = editingAccount {
                // The user typed the DESIRED total balance. We back into
                // `initial_balance` by subtracting the net of all
                // transactions — both in account currency (`nativeNet`
                // uses the exact sign rules of `rebuildCaches`, legacy
                // `.transfer` rows included).
                //
                // Untouched field (rename, icon, colour) → do not send
                // `initial_balance` at all: a save that did not intend to
                // change money must not be able to (M1).
                let newBalance: Int64?
                if initialBalanceText == prefilledBalanceText {
                    newBalance = nil
                } else {
                    let net = appViewModel.dataStore.nativeNet(for: account)
                    let newInitial = NativeBalance.initialBalance(forDesiredBalance: enteredKopecks, net: net)
                    newBalance = newInitial != account.initialBalance ? newInitial : nil
                }
                try await accountRepo.update(
                    id: account.id,
                    name: name,
                    icon: selectedIcon,
                    color: selectedColor,
                    currency: currencyToSave(for: account),
                    initialBalance: newBalance,
                    appearance: currentAppearance != prefilledAppearance ? currentAppearance : nil
                )
            } else {
                // New account: entered value IS the initial balance in
                // account currency (whole units — the column is a bigint).
                _ = try await accountRepo.create(
                    name: name,
                    icon: selectedIcon,
                    color: selectedColor,
                    initialBalance: NativeBalance.initialBalance(forDesiredBalance: enteredKopecks, net: 0),
                    currency: selectedCurrency.code.lowercased(),
                    cardTint: currentAppearance.tint,
                    cardTexture: currentAppearance.texture
                )
                AnalyticsService.logCreateAccount()
            }
            HapticManager.success()
            await onSave()
            dismiss()
        } catch {
            HapticManager.error()
            errorMessage = FormErrorMessage.text(for: error)
        }
        isSaving = false
    }

    // MARK: - Delete

    /// Number of transactions that will be removed by the CASCADE FK
    /// when this account is deleted.
    private func txCountForAccount(_ account: Account) -> Int {
        appViewModel.dataStore.transactions.filter { $0.accountId == account.id }.count
    }

    /// Compose the warning text. Deposits attached to the account also
    /// cascade-delete (FK `deposits.account_id` CASCADE), but the
    /// `DataStore` doesn't surface deposits as a live collection — they
    /// live in `DepositsViewModel`. Since accounts of type `.deposit`
    /// are managed from the Deposits tab anyway, the `withDeposits`
    /// branches remain in localizations for a future refactor but the
    /// current message only cites the transaction count.
    private func deleteConfirmationMessage(for account: Account) -> String {
        let tx = txCountForAccount(account)
        if tx > 0 {
            return String(
                format: String(localized: "account.deleteConfirm.withTx %lld"),
                tx
            )
        }
        return String(localized: "account.deleteConfirm.empty")
    }

    private func deleteAccount(_ account: Account) async {
        isDeleting = true
        do {
            // The cover first: once the row is gone the storage policies
            // can't tell who owns the folder. Best effort, bounded — never
            // blocks the deletion.
            let live = appViewModel.dataStore.accounts.first { $0.id == account.id } ?? account
            if AccountCoverPolicy.canEdit(live, viewerId: appViewModel.dataStore.profile?.id) {
                await appViewModel.accountCovers.purgeObjects(of: live)
            }
            try await accountRepo.delete(id: account.id)
            HapticManager.medium()
            await onSave()
            dismiss()
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
        }
        isDeleting = false
    }
}

/// «Насыщенность»: the slider with its value, pale … rich.
private struct AccountCardTintRow: View {
    @Binding var tint: Double
    let accent: Color

    private var percent: String { "\(Int(tint)) %" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(localized: "account.card.tint.title"))
                Spacer(minLength: 8)
                Text(verbatim: percent)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 10) {
                Image(systemName: "drop")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                // No `step:` — iOS 26 would draw 101 ticks as a dotted line.
                Slider(value: $tint, in: 0...100)
                    .tint(accent)
                    .accessibilityLabel(String(localized: "account.card.tint.title"))
                    .accessibilityValue(Text(verbatim: percent))
                Image(systemName: "drop.fill")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
        }
    }
}
