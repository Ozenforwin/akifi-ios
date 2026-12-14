import SwiftUI

/// The onboarding after sign-in (2026-11-29 redesign), with Аки as the
/// guide: he says hello in the middle of the screen, then moves to the top
/// corner and talks the user through currency → where the finances are
/// kept (ADR-004) → first account (the card
/// above the form updates live) → first expense, typed into a real
/// quick-entry line and saved through quick entry's own write path. No
/// notification step — the app asks in context later (budgets, debts).
///
/// Steps change only with the buttons (no swipe paging: a swipe back used
/// to re-submit the account form and create a second account). Going back
/// to the account step after the account exists shows it, not an empty
/// form.
///
/// Before any of it, the gate (`OnboardingGate`) waits for the first load:
/// a returning user with accounts on the server never sees it.
struct OnboardingView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var akiSpace

    @State private var step: OnboardingStep = .greeting
    @State private var movingForward = true
    @State private var akiMood: AkiMood = .happy
    /// Bumped on every answer — Аки hops.
    @State private var akiBounce = 0
    /// Аки's line on the currency step after a choice.
    @State private var currencyRemark: String?
    @State private var showCurrencyPicker = false
    @State private var pickerSelection: Currency = .rub

    // Storage step
    @State private var storage = FinanceStorageMode.server
    @State private var isApplyingStorage = false
    @State private var isRestoring = false

    // Account step
    @State private var draft = OnboardingAccountDraft()
    @State private var createdAccount: Account?
    @State private var isCreatingAccount = false
    @State private var accountError: String?

    // First expense step
    @State private var expenseModel: QuickEntrySheetModel?
    @State private var savedExpense: QuickEntrySaved?
    @State private var isSavingExpense = false
    @State private var largeExpense: TransactionGuards.LargeExpenseDecision?
    @State private var confetti = 0

    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, balance, expense }

    #if DEBUG
    /// UI harness: the screen opened on a given step with fixture state.
    private let harness: OnboardingHarnessSetup?

    init(harness: OnboardingHarnessSetup? = nil) {
        self.harness = harness
    }
    #else
    init() {}
    #endif

    private var dataStore: DataStore { appViewModel.dataStore }
    private var currencyManager: CurrencyManager { appViewModel.currencyManager }

    private var steps: [OnboardingStep] {
        OnboardingStep.steps(
            offersStorage: BetaAccess.isAllowed(userId: appViewModel.authManager.currentUser?.id.uuidString)
        )
    }

    /// The first load hasn't answered yet: whether this user is new is
    /// still unknown.
    private var isWaitingForData: Bool {
        !appViewModel.isInitialLoadComplete && !appViewModel.gaveUpWaitingForInitialLoad
    }

    var body: some View {
        ZStack {
            if isWaitingForData {
                waitingView
                    .transition(.opacity)
            } else {
                flow
                    .transition(.opacity)
            }
            ConfettiBurst(trigger: confetti)
                .ignoresSafeArea()
        }
        .background { AuthBackdrop() }
        .animation(WelcomeMotion.crossfade, value: isWaitingForData)
        // No tab view above sets the app tint yet.
        .tint(Color.accent)
        .sheet(isPresented: $showCurrencyPicker, onDismiss: {
            select(pickerSelection)
        }) {
            CurrencyPickerView(selection: $pickerSelection)
        }
        .confirmationDialog(
            String(localized: "transaction.confirmLargeExpense.title"),
            isPresented: Binding(get: { largeExpense != nil }, set: { if !$0 { largeExpense = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "onboarding.expense.confirmLarge")) {
                largeExpense = nil
                Task { await saveExpense(confirmingLargeExpense: true) }
            }
            Button(String(localized: "common.cancel"), role: .cancel) { largeExpense = nil }
        }
        .onAppear(perform: applyHarnessIfNeeded)
    }

    // MARK: - Waiting for the first load

    /// A returning user's data may be on its way: Аки waits with a spinner
    /// instead of greeting them as new. Bounded — after a while the gate
    /// decides without the server (`AppViewModel.stopWaitingForInitialLoad`).
    private var waitingView: some View {
        VStack(spacing: 20) {
            AkiAnimatedView(mood: .calm)
                .frame(width: 140, height: 140)
            ProgressView()
            Text(String(localized: "onboarding.loading"))
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            appViewModel.stopWaitingForInitialLoad()
        }
    }

    // MARK: - Flow

    private var flow: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 20) {
                        if step == .greeting {
                            greeting
                                .frame(minHeight: max(proxy.size.height - 40, 0))
                        } else {
                            guide
                            stepBody
                                .id(step)
                                .transition(stepTransition)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
                // The field being typed into stays above the keyboard.
                .onChange(of: focus) { _, field in
                    guard let field else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(320))
                        withAnimation(WelcomeMotion.animation(WelcomeMotion.snappy, reduceMotion: reduceMotion)) {
                            // The phrase field in the middle: the card above it, the
                            // first row of chips under it.
                            reader.scrollTo(field, anchor: field == .expense ? .center : .bottom)
                        }
                    }
                }
            }
        }
        .akifiSafeAreaBar(edge: .top, spacing: 8) { topBar }
        // Bars, not insets: content scrolls under them with the system
        // edge effect (on iOS 18 they sit on the bar material).
        .akifiSafeAreaBar(edge: .bottom, spacing: 8) { bottomBar }
        // The number pad has no Return key.
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(String(localized: "common.done")) { focus = nil }
                    .fontWeight(.semibold)
            }
        }
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .akifiGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .opacity(step.showsBack ? 1 : 0)
            .disabled(!step.showsBack || isCreatingAccount || isSavingExpense)
            .accessibilityLabel(String(localized: "common.back"))
            .accessibilityHidden(!step.showsBack)

            // Segmented progress: one segment per step.
            HStack(spacing: 6) {
                ForEach(steps, id: \.self) { item in
                    Capsule()
                        .fill(item <= step ? Color.accent : Color.primary.opacity(0.14))
                        .frame(height: 6)
                }
            }
            .animation(WelcomeMotion.snappy, value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: String(localized: "onboarding.progress"), (steps.firstIndex(of: step) ?? 0) + 1, steps.count)))

            // Balances the back button so the bar stays centred.
            Color.clear.frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
    }

    // MARK: Аки

    /// Big in the middle, saying hello. Tapping anywhere on him continues.
    private var greeting: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            Button {
                advance()
            } label: {
                VStack(spacing: 28) {
                    AkiAnimatedView(mood: .happy)
                        .frame(width: greetingAkiSize, height: greetingAkiSize)
                        .matchedGeometryEffect(id: "aki", in: akiSpace)
                    AkiSpeechBubble(
                        text: String(localized: "onboarding.aki.greeting"),
                        tail: .top,
                        font: .title3.weight(.semibold)
                    )
                    .frame(maxWidth: 420)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "onboarding.greeting.hint"))
            Spacer(minLength: 0)
        }
    }

    private var greetingAkiSize: CGFloat { typeSize.isAccessibilitySize ? 150 : 210 }

    /// Small in the top corner, talking about the current step.
    private var guide: some View {
        HStack(alignment: .top, spacing: 8) {
            AkiAnimatedView(mood: akiMood, bounce: akiBounce)
                .frame(width: 76, height: 76)
                .matchedGeometryEffect(id: "aki", in: akiSpace)
            AkiSpeechBubble(text: akiLine, tail: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
        }
        .padding(.top, 4)
    }

    private var akiLine: String {
        switch step {
        case .greeting:
            return String(localized: "onboarding.aki.greeting")
        case .currency:
            return currencyRemark ?? String(format: String(localized: "onboarding.aki.currency"), currencyManager.selectedCurrency.localizedName)
        case .storage:
            return String(localized: storage == .device ? "onboarding.aki.storageDevice" : "onboarding.aki.storage")
        case .account:
            if let createdAccount {
                return String(format: String(localized: "onboarding.aki.accountCreated"), createdAccount.name)
            }
            return String(localized: "onboarding.aki.account")
        case .firstExpense:
            if savedExpense != nil { return String(localized: "onboarding.aki.expenseSaved") }
            if createdAccount == nil { return String(localized: "onboarding.aki.noAccount") }
            return String(localized: "onboarding.aki.expense")
        }
    }

    // MARK: Step bodies

    @ViewBuilder
    private var stepBody: some View {
        switch step {
        case .greeting:
            EmptyView()
        case .currency:
            currencyStep
        case .storage:
            storageStep
        case .account:
            accountStep
        case .firstExpense:
            expenseStep
        }
    }

    // MARK: Currency

    private var currencyChoices: [Currency] {
        DefaultCurrency.onboardingChoices(
            selected: currencyManager.selectedCurrency,
            regional: DefaultCurrency.resolve(locale: .current)
        )
    }

    private var currencyStep: some View {
        let selected = currencyManager.selectedCurrency
        return VStack(spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 96), spacing: 12)], spacing: 12) {
                ForEach(currencyChoices) { currency in
                    Button {
                        select(currency)
                    } label: {
                        CurrencyChip(currency: currency, isSelected: currency == selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: currency.localizedName))
                    .accessibilityAddTraits(currency == selected ? .isSelected : [])
                }
            }

            Button {
                pickerSelection = selected
                showCurrencyPicker = true
            } label: {
                Label(String(localized: "onboarding.currency.other"), systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 18)
                    .akifiGlass(interactive: true)
            }
            .buttonStyle(.plain)
        }
    }

    private func select(_ currency: Currency) {
        let changed = currency != currencyManager.selectedCurrency
        currencyManager.selectedCurrency = currency
        currencyManager.dataCurrency = currency
        guard changed else { return }
        HapticManager.selection()
        currencyRemark = String(format: String(localized: "onboarding.aki.currencyChosen"), currency.symbol, currency.localizedName)
        akiBounce += 1
    }

    // MARK: Where the finances are kept

    private var storageStep: some View {
        VStack(spacing: 12) {
            storageOption(.server, icon: "icloud.fill", title: "financeStorage.option.server", text: "financeStorage.option.server.text")
            storageOption(.device, icon: "iphone", title: "financeStorage.option.device", text: "financeStorage.option.device.text")

            if storage == .device {
                VStack(alignment: .leading, spacing: 4) {
                    Label(String(localized: "onboarding.storage.warning"), systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if createdAccount == nil {
                        Button(String(localized: "financeStorage.copy.restore")) {
                            Task {
                                await setStorage(.device)
                                isRestoring = true
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .transition(.opacity)
            }
        }
        // The account is already there — moving it is Settings' job.
        .disabled(createdAccount != nil || isApplyingStorage)
        .animation(WelcomeMotion.animation(WelcomeMotion.snappy, reduceMotion: reduceMotion), value: storage)
        .onAppear { if let userId = FinanceStorage.shared.userId { storage = FinanceStorage.shared.choice(of: userId) ?? storage } }
        .modifier(FinanceRestore(isPresented: $isRestoring) {
            await dataStore.loadAll()
            if !dataStore.accounts.isEmpty { finish() }
        })
    }

    private func storageOption(_ mode: FinanceStorageMode, icon: String, title: String.LocalizationValue, text: String.LocalizationValue) -> some View {
        let isSelected = storage == mode
        return Button {
            guard !isSelected else { return }
            HapticManager.selection()
            storage = mode
            akiBounce += 1
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(Color.accent))
                    .frame(width: 48, height: 48)
                    .background(isSelected ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.accent.opacity(0.14)), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: title))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(String(localized: text))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accent) : AnyShapeStyle(.tertiary))
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.accent.opacity(isSelected ? 1 : 0), lineWidth: 2)
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func applyStorage() async {
        if createdAccount == nil { await setStorage(storage) }
        advance()
    }

    private func setStorage(_ mode: FinanceStorageMode) async {
        guard !isApplyingStorage, let userId = FinanceStorage.shared.userId,
              FinanceStorage.shared.choice(of: userId) != mode else { return }
        isApplyingStorage = true
        defer { isApplyingStorage = false }
        let moved = FinanceStorage.shared.mode != mode
        FinanceStorage.shared.choose(mode)
        FinanceStorage.remember(mode)
        AnalyticsService.logEvent("finance_storage_chosen", params: ["type": mode.rawValue])
        // Starter categories, or what is already in the other place.
        if moved { await dataStore.loadAll() }
    }

    // MARK: Account

    private var accountStep: some View {
        VStack(spacing: 18) {
            accountCard

            if createdAccount == nil {
                accountForm
                    .transition(.opacity)
            } else {
                Label(String(localized: "onboarding.account.created"), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.income)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: createdAccount?.id)
    }

    /// The card above the form: what the user types, live — or the
    /// created account with its real balance.
    private var accountCard: some View {
        Group {
            if let createdAccount {
                OnboardingAccountCard(
                    name: createdAccount.name,
                    isPlaceholderName: false,
                    icon: createdAccount.icon,
                    colorHex: createdAccount.color,
                    balance: dataStore.nativeBalance(for: createdAccount),
                    currency: createdAccount.currencyCode,
                    lastEntry: savedExpense.map { lastEntryText($0) },
                    compact: focus != nil
                )
            } else {
                OnboardingAccountCard(
                    name: draft.trimmedName.isEmpty ? String(localized: draft.kind.titleKey.placeholderKey) : draft.trimmedName,
                    isPlaceholderName: draft.trimmedName.isEmpty,
                    icon: draft.icon,
                    colorHex: draft.colorHex,
                    balance: draft.balanceKopecks,
                    currency: currencyManager.dataCurrency,
                    lastEntry: nil,
                    compact: focus != nil
                )
            }
        }
    }

    private var accountForm: some View {
        VStack(spacing: 14) {
            OnboardingField(systemImage: "pencil") {
                TextField(String(localized: "onboarding.account.namePlaceholder"), text: $draft.name)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.next)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .balance }
            }
            .id(Field.name)

            OnboardingField(systemImage: "banknote") {
                HStack {
                    TextField(String(localized: "onboarding.account.balancePlaceholder"), text: Binding(
                        get: { draft.balanceText },
                        set: { draft.balanceText = OnboardingAccountDraft.sanitizedBalance($0) }
                    ))
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .balance)
                    .accessibilityLabel(String(localized: "onboarding.account.balance"))
                    Text(verbatim: currencyManager.dataCurrency.symbol)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .id(Field.balance)

            Picker(String(localized: "onboarding.account.kind"), selection: $draft.kind.withHaptic()) {
                ForEach(OnboardingAccountDraft.Kind.allCases) { kind in
                    Text(String(localized: String.LocalizationValue(kind.titleKey))).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: draft.kind) { _, _ in akiBounce += 1 }

            HStack(spacing: 4) {
                ForEach(Array(OnboardingAccountDraft.colors.enumerated()), id: \.element) { index, hex in
                    Button {
                        guard draft.colorHex != hex else { return }
                        HapticManager.selection()
                        draft.colorHex = hex
                        akiBounce += 1
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 32, height: 32)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color.primary.opacity(draft.colorHex == hex ? 0.85 : 0), lineWidth: 2.5)
                                    .padding(-5)
                            }
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(String(format: String(localized: "onboarding.account.color"), index + 1, OnboardingAccountDraft.colors.count)))
                    .accessibilityAddTraits(draft.colorHex == hex ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .animation(WelcomeMotion.snappy, value: draft.colorHex)

            if let accountError {
                Label(accountError, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func createAccount() async {
        guard draft.canCreate, createdAccount == nil, !isCreatingAccount else { return }
        focus = nil
        isCreatingAccount = true
        accountError = nil
        defer { isCreatingAccount = false }
        do {
            // In the currency chosen on the previous step (M3), with the
            // balance typed here, looking like the card above the form.
            let account = try await AccountRepository().create(
                name: draft.trimmedName,
                icon: draft.icon,
                color: draft.colorHex,
                initialBalance: NativeBalance.initialBalance(forDesiredBalance: draft.balanceKopecks, net: 0),
                currency: AccountStepView.firstAccountCurrency(currencyManager.dataCurrency),
                accountType: draft.accountType,
                cardTint: OnboardingAccountDraft.cardTint,
                cardTexture: nil
            )
            AnalyticsService.logCreateAccount()
            await dataStore.loadAll()
            HapticManager.success()
            withAnimation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion)) {
                createdAccount = dataStore.accounts.first { $0.id == account.id } ?? account
                akiMood = .party
            }
        } catch {
            // Stay on this step: a silent `try?` left the user with no
            // account and no idea why.
            HapticManager.error()
            accountError = FormErrorMessage.text(for: error)
        }
    }

    // MARK: First expense

    @ViewBuilder
    private var expenseStep: some View {
        if let createdAccount {
            VStack(spacing: 18) {
                OnboardingAccountCard(
                    name: createdAccount.name,
                    isPlaceholderName: false,
                    icon: createdAccount.icon,
                    colorHex: createdAccount.color,
                    balance: dataStore.nativeBalance(for: createdAccount),
                    currency: createdAccount.currencyCode,
                    lastEntry: savedExpense.map { lastEntryText($0) },
                    compact: focus != nil
                )

                if savedExpense == nil, let expenseModel {
                    OnboardingQuickEntryLine(
                        model: expenseModel,
                        focus: $focus,
                        focusValue: Field.expense,
                        isSaving: isSavingExpense,
                        onSave: { Task { await saveExpense() } },
                        onChooseCategory: { id in
                            // Amount → category = done, like the sheet.
                            if expenseModel.chooseCategory(id) { Task { await saveExpense() } }
                        }
                    )
                    .transition(.opacity)
                } else if savedExpense != nil {
                    Label(String(localized: "onboarding.expense.done"), systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Color.income)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: savedExpense?.id)
        }
    }

    /// «☕ Кофе −300 ₽» on the card once the entry is saved.
    private func lastEntryText(_ saved: QuickEntrySaved) -> String {
        let icon = saved.transaction.categoryId.flatMap { id in dataStore.categories.first { $0.id == id }?.icon } ?? "🧾"
        return "\(icon) \(saved.label)"
    }

    /// The same write path as quick entry (`QuickEntrySheetModel.save` →
    /// `QuickEntrySubmitter` → `DataStore.addTransaction`).
    private func prepareExpenseModel() {
        guard expenseModel == nil, let createdAccount else { return }
        let request = QuickEntryRequest(mode: .expense, source: .addButton, accountId: createdAccount.id)
        let submitter = QuickEntrySubmitter(dataStore: dataStore, currencyManager: currencyManager)
        let model = QuickEntrySheetModel(
            context: QuickEntryContext(dataStore: dataStore, currencyManager: currencyManager),
            request: request,
            submitter: submitter,
            speech: SpeechQuickEntry()
        )
        #if DEBUG
        if let submit = harness?.submit { model.submit = submit }
        if let phrase = harness?.phrase { model.text = phrase }
        #endif
        expenseModel = model
    }

    private func saveExpense(confirmingLargeExpense: Bool = false) async {
        guard let model = expenseModel, !isSavingExpense else { return }
        focus = nil
        isSavingExpense = true
        defer { isSavingExpense = false }
        switch await model.save(confirmingLargeExpense: confirmingLargeExpense) {
        case .saved(let saved):
            HapticManager.success()
            withAnimation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion)) {
                savedExpense = saved
                akiMood = .party
            }
            confetti += 1
        case .needsLargeExpenseConfirmation(let decision):
            largeExpense = decision
        case .notReady:
            break
        case .failed:
            HapticManager.error()
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 6) {
            switch step {
            case .greeting:
                primaryButton(String(localized: "onboarding.greeting.start")) { advance() }
            case .currency:
                primaryButton(String(localized: "common.next")) {
                    // An untouched choice is saved too (the old «Далее»
                    // left it unsaved, and the default could change).
                    select(currencyManager.selectedCurrency)
                    advance()
                }
            case .storage:
                primaryButton(String(localized: "common.next"), isLoading: isApplyingStorage) {
                    Task { await applyStorage() }
                }
            case .account:
                if createdAccount != nil {
                    primaryButton(String(localized: "common.next")) { advance() }
                } else {
                    primaryButton(String(localized: "onboarding.account.create"), isLoading: isCreatingAccount, isEnabled: draft.canCreate) {
                        Task { await createAccount() }
                    }
                    secondaryButton(String(localized: "common.skip")) { advance() }
                }
            case .firstExpense:
                if savedExpense != nil || createdAccount == nil {
                    primaryButton(String(localized: "onboarding.finish")) { finish() }
                } else {
                    primaryButton(String(localized: "onboarding.expense.save"), isLoading: isSavingExpense, isEnabled: expenseModel?.canSave ?? false) {
                        Task { await saveExpense() }
                    }
                    secondaryButton(String(localized: "common.skip")) { finish() }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private func primaryButton(_ title: String, isLoading: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(.headline)
                    .opacity(isLoading ? 0 : 1)
                if isLoading { ProgressView() }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.akifiPrimary)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(!isEnabled || isLoading)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(.medium))
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
    }

    // MARK: Navigation

    private func advance() {
        guard let next = step.next(in: steps) else { return }
        HapticManager.light()
        focus = nil
        movingForward = true
        if next == .firstExpense { prepareExpenseModel() }
        withAnimation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion)) {
            step = next
            akiMood = next == .firstExpense ? (savedExpense != nil ? .party : .calm) : .happy
        }
    }

    private func goBack() {
        guard let previous = step.previous(in: steps) else { return }
        HapticManager.light()
        focus = nil
        movingForward = false
        withAnimation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion)) {
            step = previous
            akiMood = .happy
        }
    }

    private func finish() {
        HapticManager.success()
        withAnimation(WelcomeMotion.crossfade) {
            appViewModel.completeOnboarding()
        }
    }

    private func applyHarnessIfNeeded() {
        #if DEBUG
        guard let harness, step == .greeting else { return }
        draft = harness.draft
        createdAccount = harness.createdAccount
        step = harness.step
        akiMood = harness.step == .firstExpense ? .calm : .happy
        if harness.step == .firstExpense { prepareExpenseModel() }
        if harness.focusesField {
            Task {
                try? await Task.sleep(for: .seconds(0.8))
                focus = harness.step == .firstExpense ? .expense : .balance
            }
        }
        // The chip tap: lights the category (and with `saves`, saves —
        // amount → category = done, like the sheet).
        if let categoryId = harness.categoryId, let model = expenseModel {
            Task {
                try? await Task.sleep(for: .seconds(0.6))
                let ready = model.chooseCategory(categoryId)
                if harness.saves, ready { await saveExpense() }
            }
        } else if harness.saves {
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                await saveExpense()
            }
        }
        #endif
    }
}

// MARK: - Pieces

/// The `accounts.currency` of the first account — kept under this name for
/// the M3 test.
enum AccountStepView {
    /// `accounts.currency` for the first account: the currency picked on the
    /// currency step (stored as the data currency), lowercase like every
    /// other account write.
    static func firstAccountCurrency(_ chosen: Currency) -> String {
        chosen.code.lowercased()
    }
}

private extension String {
    /// «onboarding.account.kind.card» → «onboarding.account.kind.card.placeholder».
    var placeholderKey: String.LocalizationValue { String.LocalizationValue(self + ".placeholder") }
}

/// A big currency chip: the symbol, the code under it. Solid, not glass —
/// nine glass tiles in a scroll view refracted each other into a blur.
private struct CurrencyChip: View {
    let currency: Currency
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(verbatim: currency.symbol)
                .font(.largeTitle.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(verbatim: currency.code)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .frame(maxWidth: .infinity, minHeight: 84)
        .background(
            isSelected ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .scaleEffect(isSelected ? 1.04 : 1)
        .animation(WelcomeMotion.snappy, value: isSelected)
    }
}

/// A glass field row with a leading symbol.
private struct OnboardingField<Content: View>: View {
    let systemImage: String
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 54

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            content
                .font(.body)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: minHeight)
        .akifiGlass(in: RoundedRectangle(cornerRadius: AuthTextField.cornerRadius, style: .continuous))
    }
}

/// The first account as a real card (the account colour at full
/// strength, the card's ink): name, balance — which ticks as it changes —
/// and the entry just recorded.
struct OnboardingAccountCard: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let isPlaceholderName: Bool
    let icon: String
    let colorHex: String
    /// Kopecks of `currency`.
    let balance: Int64
    let currency: Currency
    let lastEntry: String?
    /// A strip instead of a bank card while the keyboard is up, so the
    /// field being typed into stays in view under it.
    var compact = false

    @ScaledMetric(relativeTo: .title3) private var iconTileSize: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var contentMinHeight: CGFloat = 150

    /// Width ÷ height: a bank card, or a strip.
    private var aspect: CGFloat { compact ? 3.4 : AccountCoverCrop.cardAspect }

    private var balanceText: String {
        let text = appViewModel.currencyManager.formatInCurrency(Decimal(balance) / 100, currency: currency)
        return balance < 0 ? CurrencyManager.signed(text, prefix: "-") : text
    }

    var body: some View {
        let look = AccountCardLook(colorHex: colorHex, tint: OnboardingAccountDraft.cardTint, texture: nil)
        let palette = AccountCardPalette.forLook(look, scheme: scheme)
        BankCardProportionLayout(aspect: aspect) {
            VStack(alignment: .leading, spacing: compact ? 4 : 10) {
                HStack(spacing: 12) {
                    EntityIconTile(icon, ink: palette.iconInk(hex: colorHex), side: iconTileSize, radius: 10)
                        .contentTransition(.opacity)
                    Text(verbatim: name)
                        .font(.headline)
                        .foregroundStyle(palette.primary.opacity(isPlaceholderName ? 0.6 : 1))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)

                if let lastEntry {
                    Text(verbatim: lastEntry)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.controlFill, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Text(verbatim: balanceText)
                    .font(compact ? .title.weight(.semibold) : .largeTitle.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(balance)))
            }
            .frame(minHeight: compact ? 0 : contentMinHeight, alignment: .topLeading)
            .accountColorCard(look)
        }
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: compact)
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: balance)
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: colorHex)
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: lastEntry)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [name, balanceText, lastEntry].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// Quick entry inside the onboarding: the phrase field («кофе 300»), the
/// live summary under it and the category chips — the sheet's model and
/// chips, so the entry is saved exactly like one from «+».
private struct OnboardingQuickEntryLine<FocusValue: Hashable>: View {
    @Bindable var model: QuickEntrySheetModel
    var focus: FocusState<FocusValue?>.Binding
    let focusValue: FocusValue
    let isSaving: Bool
    let onSave: () -> Void
    let onChooseCategory: (String) -> Void

    @ScaledMetric(relativeTo: .title3) private var fieldHeight: CGFloat = 58

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                TextField(String(localized: "onboarding.expense.placeholder"), text: $model.text)
                    .font(.title3.weight(.semibold))
                    .submitLabel(.done)
                    .focused(focus, equals: focusValue)
                    .onSubmit { if model.canSave { onSave() } }
                    .accessibilityLabel(String(localized: "onboarding.expense.field"))
                if isSaving {
                    ProgressView()
                } else {
                    Button(action: onSave) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title)
                            .foregroundStyle(model.canSave ? Color.accent : Color.secondary.opacity(0.4))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canSave)
                    .accessibilityLabel(String(localized: "onboarding.expense.save"))
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: fieldHeight)
            .akifiGlass(in: RoundedRectangle(cornerRadius: AuthTextField.cornerRadius, style: .continuous))
            // The scroll target while typing (not the chips under it).
            .id(focusValue)

            Text(verbatim: model.isEmpty ? String(localized: "onboarding.expense.hint") : model.summary.segments.joined(separator: " · "))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .contentTransition(.opacity)

            // A new user has no history to guess the category from yet.
            if model.draft.amount != nil, model.draft.categoryId == nil {
                Text(String(localized: "onboarding.expense.pickCategory"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accent)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }

            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            // The chips wrap instead of scrolling sideways: a horizontal
            // list inside the vertical one would fight it.
            FlowChips(spacing: 8) {
                ForEach(model.categoryChips) { chip in
                    Button {
                        HapticManager.selection()
                        onChooseCategory(chip.category.id)
                    } label: {
                        QuickEntryChipLabel(icon: chip.category.icon, iconHex: chip.category.color, title: chip.category.name, isSelected: chip.isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chip.isSelected ? .isSelected : [])
                }
            }
            .animation(WelcomeMotion.snappy, value: model.draft.categoryId)
        }
    }
}

/// Chips laid out in rows that wrap.
private struct FlowChips: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

#if DEBUG
/// UI harness: where the onboarding opens and with what
/// (`UIHarnessOnboarding.swift`).
struct OnboardingHarnessSetup {
    var step: OnboardingStep
    var draft = OnboardingAccountDraft()
    var createdAccount: Account?
    /// Typed into the first-expense line.
    var phrase: String?
    /// Save the typed expense a moment after the screen appears.
    var saves = false
    /// A category chip tapped after the phrase.
    var categoryId: String?
    /// The keyboard up on the balance field (account step) or the
    /// phrase field (first expense).
    var focusesField = false
    /// Replaces the network write.
    var submit: (@MainActor (QuickEntryDraft) async throws -> Transaction)?
}
#endif
