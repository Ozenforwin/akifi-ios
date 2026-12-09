import SwiftUI
import AppIntents

/// «Новые оплаты» — Apple Pay payments the Shortcuts automation handed
/// over, waiting to be filed (`PendingPaymentsStore`). Each comes prepared:
/// category and account guessed from the merchant, the amount, the card.
/// Both can be changed in the row; «Записать» books it, «Изменить» opens
/// the full form. Nothing is filed without «Записать».
struct PendingPaymentsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Presented as a sheet (Home): a close button.
    var showsClose = false

    @State private var editing: PendingPayment?
    /// Category / account picked in a row, until it is filed.
    @State private var choices: [UUID: PendingPaymentPlanner.Choice] = [:]
    @State private var saving: Set<UUID> = []
    @State private var errorMessage: String?

    private var store: PendingPaymentsStore { .shared }

    var body: some View {
        let context = QuickEntryContext(dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
        let items = store.items
        let shared = sharedAccountIds(context)
        let plans = Dictionary(items.map { ($0.id, plan(for: $0, context: context, shared: shared)) },
                               uniquingKeysWith: { first, _ in first })
        let needsCategory = plans.values.contains { $0.categoryOrigin == .none }
        List {
            Section {
                PendingPaymentsHeaderCard(count: items.count, totalText: totalText(items))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if items.isEmpty {
                Section {
                    Text(String(localized: "payments.empty"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(items) { payment in
                        row(payment, plan: plans[payment.id] ?? plan(for: payment, context: context, shared: shared), context: context)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    HapticManager.medium()
                                    withAnimation { store.remove(payment.id) }
                                } label: {
                                    Label(String(localized: "common.delete"), systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text(String(localized: "payments.section.waiting"))
                } footer: {
                    // Says where the categories came from only when they did:
                    // a new merchant asks for one instead (device feedback
                    // 2026-11-29 — «Lotte Mart» showed «Без категории» under
                    // «Akifi подставил по вашим записям»).
                    Text(needsCategory ? String(localized: "payments.section.footer.pick") : String(localized: "payments.section.footer"))
                }

                // «Записать все» never files a payment without a category.
                if items.count > 1, plans.values.allSatisfy({ $0.draft.isReadyToSave && $0.draft.categoryId != nil }) {
                    Section {
                        Button {
                            Task { await recordAll(items, plans: plans) }
                        } label: {
                            Text(String(format: String(localized: "payments.recordAll"), items.count))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.akifiPrimary)
                        .controlSize(.large)
                        .disabled(!saving.isEmpty)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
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

            Section {
                NavigationLink {
                    ApplePaySetupView()
                } label: {
                    Label(String(localized: "payments.setup.link"), systemImage: "gearshape.2")
                }
            }
        }
        .navigationTitle(String(localized: "payments.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(String(localized: "common.close"))
                }
            }
        }
        .sheet(item: $editing) { payment in
            TransactionFormView(
                categories: appViewModel.dataStore.displayCategories,
                accounts: appViewModel.dataStore.accounts,
                prefill: PendingPaymentPlanner.formPrefill(for: payment, context: context, sharedAccountIds: sharedAccountIds(context), choice: choices[payment.id] ?? .init())
            ) {
                store.remove(payment.id)
                choices[payment.id] = nil
                await appViewModel.dataStore.loadAll()
            }
            // «Отменить» in the saved toast puts the payment back.
            .onUndoSave { store.add(payment) }
            // What the card was filed as this time — account and «Оплачено
            // с» — is what «Записать» does next time.
            .onCreateSave { accountId, source in
                CardAccountMemory.remember(card: payment.card, accountId: accountId, paymentSourceId: source)
            }
        }
        .onAppear { store.reload() }
        // This sheet stays open after «Записать»: the toast shows here.
        .undoToastHost()
    }

    // MARK: Row

    private func row(_ payment: PendingPayment, plan: PendingPaymentPlanner.Plan, context: QuickEntryContext) -> some View {
        let draft = plan.draft
        let category = context.displayCategory(draft.categoryId)
        let account = context.account(draft.accountId)
        let isSaving = saving.contains(payment.id)
        let isLarge = dynamicTypeSize.isAccessibilitySize
        // At accessibility sizes the two buttons stack, full width.
        let buttons = isLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                categoryBadge(category)
                VStack(alignment: .leading, spacing: 3) {
                    // Only the merchant shares a line with the amount; the
                    // lines under it get the full width (a VND amount used
                    // to cut all three).
                    titleLine(
                        payment.merchant ?? String(localized: "payments.noMerchant"),
                        amount: CurrencyManager.signed(amountText(payment, account: account), prefix: "-")
                    )
                    Text([AppDateFormatters.dayMonth.string(from: payment.date) + ", " + AppDateFormatters.shortTime.string(from: payment.date), payment.card]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(isLarge ? 3 : 1)
                }
            }
            .accessibilityElement(children: .combine)

            // Category and account, each changeable before «Записать».
            choiceChips(payment, draft: draft, category: category, account: account,
                        source: context.account(plan.paymentSourceId), context: context, isSaving: isSaving)

            buttons {
                if category == nil, draft.isReadyToSave {
                    // A new merchant: the category first — a pick fills
                    // the row, «Записать» then files it.
                    categoryMenu(payment, draft: draft, context: context, isSaving: isSaving)
                } else {
                    Button {
                        Task { await record(payment, draft: draft, paymentSourceId: plan.paymentSourceId) }
                    } label: {
                        Group {
                            if isSaving {
                                ProgressView()
                            } else {
                                Text(String(localized: "payments.record"))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: Self.actionMinHeight)
                    }
                    .buttonStyle(.akifiPrimary)
                    .disabled(!draft.isReadyToSave || isSaving)
                }

                Button {
                    editing = payment
                } label: {
                    Text(String(localized: "payments.edit"))
                        .frame(maxWidth: .infinity, minHeight: Self.actionMinHeight)
                }
                .buttonStyle(.akifiSecondary)
                .disabled(isSaving)
            }
            // Full-height targets (they were `.small`, ~28 pt).
            .controlSize(.regular)
        }
        .padding(.vertical, 4)
        // The same separator inset whether the badge is an emoji or «?»
        // (List lines it up with the row's first Text otherwise).
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// The category's icon; «?» when the payment still needs one.
    @ViewBuilder
    private func categoryBadge(_ category: Category?) -> some View {
        Group {
            if let category {
                Text(category.icon)
                    .font(.title3)
            } else {
                Image(systemName: "questionmark")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.warning)
            }
        }
        .frame(width: 40, height: 40)
        .background((category.map { Color(hex: $0.color) } ?? Color.warning).opacity(0.15), in: Circle())
        .accessibilityHidden(true)
    }

    /// Merchant (up to two lines) and the amount, which is never cut; at
    /// accessibility sizes the amount goes under the merchant.
    @ViewBuilder
    private func titleLine(_ title: String, amount: String) -> some View {
        let amountText = Text(amount)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Color.expense)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(3)
                amountText
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                amountText
                    .fixedSize()
            }
        }
    }

    /// The row's category and account as two menus («🍔 Ресторан ▾»,
    /// «💵 Семейный ▾»), and «из IBT BANK» under them when the card pays
    /// from another account. «Без категории» in the warning colour.
    @ViewBuilder
    private func choiceChips(_ payment: PendingPayment, draft: QuickEntryDraft, category: Category?, account: Account?, source: Account?, context: QuickEntryContext, isSaving: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 6) {
            layout {
                Menu {
                    categoryMenuContent(payment, draft: draft, context: context)
                } label: {
                    if let category {
                        QuickEntryChipLabel(icon: category.icon, title: category.name, isSelected: false, showsChevron: true)
                    } else {
                        QuickEntryChipLabel(systemImage: "questionmark", title: String(localized: "payments.noCategory"), isSelected: false, showsChevron: true, isWarning: true)
                    }
                }
                .accessibilityLabel(String(localized: "payments.pickCategory") + ", " + (category?.name ?? String(localized: "payments.noCategory")))

                Menu {
                    Picker(String(localized: "common.account"), selection: Binding(
                        get: { draft.accountId ?? "" },
                        set: { id in
                            HapticManager.selection()
                            choices[payment.id, default: .init()].accountId = id
                        }
                    )) {
                        ForEach(context.accounts) { item in
                            Text(verbatim: "\(item.icon) \(item.name)").tag(item.id)
                        }
                    }
                } label: {
                    if let account {
                        QuickEntryChipLabel(icon: account.icon, title: account.name, isSelected: false, showsChevron: true)
                    } else {
                        QuickEntryChipLabel(systemImage: "creditcard", title: String(localized: "quickEntry.error.noAccount"), isSelected: false, showsChevron: true, isWarning: true)
                    }
                }
                .disabled(context.accounts.isEmpty)
                .accessibilityLabel(String(format: String(localized: "quickEntry.sheet.account.a11y"), account?.name ?? String(localized: "quickEntry.error.noAccount")))
            }
            .disabled(isSaving)
            // A menu in a List row: only its own tap opens it.
            .buttonStyle(.borderless)

            if let source {
                Text(String(format: String(localized: "tx.row.from"), source.name))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func plan(for payment: PendingPayment, context: QuickEntryContext, shared: Set<String>) -> PendingPaymentPlanner.Plan {
        PendingPaymentPlanner.plan(for: payment, context: context, sharedAccountIds: shared, choice: choices[payment.id] ?? .init())
    }

    /// Accounts shared with someone — where «Оплачено с» applies.
    private func sharedAccountIds(_ context: QuickEntryContext) -> Set<String> {
        let store = appViewModel.dataStore
        return Set(store.accounts.filter {
            AccountSharingIndex.isShared($0, dataStore: store, currentUserId: context.currentUserId)
        }.map(\.id))
    }

    /// «Категория» in place of «Записать» while the payment has none: the
    /// categories it most likely goes to, then all of them. A pick fills the
    /// row; «Записать» files it.
    private func categoryMenu(_ payment: PendingPayment, draft: QuickEntryDraft, context: QuickEntryContext, isSaving: Bool) -> some View {
        Menu {
            categoryMenuContent(payment, draft: draft, context: context)
        } label: {
            Group {
                if isSaving {
                    ProgressView()
                } else {
                    // One line, as tall as «Изменить»; the chevron says it's a menu.
                    HStack(spacing: 4) {
                        Text(String(localized: "payments.pickCategory"))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.actionMinHeight)
        }
        .akifiPrimaryMenuButton()
        .disabled(isSaving)
    }

    /// The likely categories first, then all of them («Часто» and «Все
    /// категории» when there are many).
    @ViewBuilder
    private func categoryMenuContent(_ payment: PendingPayment, draft: QuickEntryDraft, context: QuickEntryContext) -> some View {
        let all = context.displayCategories(for: .expense)
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let likely = draft.suggestions.compactMap { byId[$0.categoryId] }
        if all.count <= Self.inlineCategoryLimit {
            // Few categories: all of them, the likely ones first.
            let rest = all.filter { cat in !likely.contains { $0.id == cat.id } }
            ForEach(likely + rest) { categoryButton($0, payment: payment) }
        } else {
            Section(String(localized: "payments.pickCategory.frequent")) {
                ForEach(likely.isEmpty ? Array(all.prefix(5)) : likely) { categoryButton($0, payment: payment) }
            }
            Menu(String(localized: "payments.pickCategory.all")) {
                ForEach(all) { categoryButton($0, payment: payment) }
            }
        }
    }

    private func categoryButton(_ category: Category, payment: PendingPayment) -> some View {
        Button {
            HapticManager.selection()
            withAnimation { choices[payment.id, default: .init()].categoryId = category.id }
        } label: {
            Text(verbatim: "\(category.icon) \(category.name)")
        }
    }

    /// Up to this many categories go straight into the menu; more get a
    /// «Часто» section and an «Все категории» submenu.
    private static let inlineCategoryLimit = 8

    private func amountText(_ payment: PendingPayment, account: Account?) -> String {
        let currency = payment.currencyCode.flatMap { Currency(code: $0) } ?? account?.currencyCode ?? appViewModel.currencyManager.dataCurrency
        return appViewModel.currencyManager.formatInCurrency(payment.amount, currency: currency)
    }

    /// «3 оплаты» — and their sum when they share a currency.
    private func totalText(_ items: [PendingPayment]) -> String? {
        let codes = Set(items.map { $0.currencyCode ?? "" })
        guard items.count > 0, codes.count == 1, let code = codes.first, let currency = Currency(code: code) else { return nil }
        let total = items.reduce(Decimal(0)) { $0 + $1.amount }
        return appViewModel.currencyManager.formatInCurrency(total, currency: currency)
    }

    // MARK: Filing

    /// Row height of «Записать» / «Изменить» inside the button's own
    /// padding: the buttons end up ≥ 44 pt.
    private static let actionMinHeight: CGFloat = 30

    /// «Записать»: books one payment; «Записано: Кафе 300 ₽ · Отменить».
    /// With «Оплачено с» it is the expense and its auto-transfer; «Отменить»
    /// takes the whole triplet back.
    private func record(_ payment: PendingPayment, draft: QuickEntryDraft, paymentSourceId: String?) async {
        guard draft.isReadyToSave else { editing = payment; return }
        guard let created = await file(payment, draft: draft, paymentSourceId: paymentSourceId) else {
            HapticManager.error()
            return
        }
        HapticManager.success()
        let context = QuickEntryContext(dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
        UndoToastCenter.shared.showSaved(
            label: QuickEntrySheetModel.label(for: draft, context: context),
            transactionIds: [created.id],
            dataStore: appViewModel.dataStore,
            onUndo: { store.add(payment) }
        )
    }

    /// «Записать все»: one success haptic and one toast for the lot (it
    /// used to buzz once per payment). «Отменить» takes them all back.
    private func recordAll(_ items: [PendingPayment], plans: [PendingPayment.ID: PendingPaymentPlanner.Plan]) async {
        var filed: [(payment: PendingPayment, id: String)] = []
        for payment in items {
            guard let plan = plans[payment.id], plan.draft.isReadyToSave,
                  let created = await file(payment, draft: plan.draft, paymentSourceId: plan.paymentSourceId) else { break }
            filed.append((payment, created.id))
        }
        guard !filed.isEmpty else {
            HapticManager.error()
            return
        }
        // Some went, then one failed (its error is shown): a warning.
        if errorMessage == nil { HapticManager.success() } else { HapticManager.warning() }
        UndoToastCenter.shared.showSaved(
            text: String(localized: "payments.toast.recorded \(filed.count)"),
            transactionIds: filed.map(\.id),
            dataStore: appViewModel.dataStore,
            onUndo: { for item in filed { store.add(item.payment) } }
        )
    }

    /// Writes one payment like quick entry does and takes it out of the
    /// inbox. Nil (and the error shown) when the save failed.
    private func file(_ payment: PendingPayment, draft: QuickEntryDraft, paymentSourceId: String?) async -> Transaction? {
        saving.insert(payment.id)
        defer { saving.remove(payment.id) }
        do {
            let submitter = QuickEntrySubmitter(dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
            let created = try await submitter.submit(draft, paymentSourceId: paymentSourceId)
            // Whatever the card was filed to this time is where it books
            // next time; a later move of the operation teaches it too.
            CardAccountMemory.remember(card: payment.card, accountId: draft.accountId, paymentSourceId: paymentSourceId)
            CardAccountMemory.noteFiled(transactionId: created.id, card: payment.card)
            withAnimation { store.remove(payment.id) }
            choices[payment.id] = nil
            errorMessage = nil
            return created
        } catch {
            errorMessage = FormErrorMessage.text(for: error)
            return nil
        }
    }
}

/// «Новые оплаты · Apple Pay» — the count and, when they share a currency,
/// the sum waiting to be filed.
struct PendingPaymentsHeaderCard: View {
    let count: Int
    let totalText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "wave.3.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "payments.title"))
                        .font(.headline)
                    Text(String(localized: "payments.subtitle"))
                        .font(.subheadline)
                        .opacity(0.85)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 2) {
                // With a sum the label says how many; without one the big
                // number does, and the label doesn't repeat it.
                Text(count == 0
                     ? String(localized: "payments.allFiled")
                     : (totalText != nil
                        ? String(localized: "payments.waiting \(count)")
                        : String(localized: "payments.section.waiting")))
                    .font(.subheadline)
                    .opacity(0.85)
                Text(verbatim: count == 0 ? "✓" : (totalText ?? "\(count)"))
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
            }
        }
        .foregroundStyle(.white)
        .frame(minHeight: 170, alignment: .topLeading)
        .accountColorCard(AccountCardLook(colorHex: "#1E293B", tint: 100, texture: "grid"))
        .accessibilityElement(children: .combine)
    }
}

/// Settings → «Быстрые кнопки» (after the same screen in another app):
/// the Apple Pay automation — its status, six steps, a check — and the
/// ways to open a new entry with one press.
struct ApplePaySetupView: View {
    @AppStorage("tutorial_applePay_seen") private var seen = false
    /// Set by `RecordPaymentIntent` — the only sign the automation works
    /// (apps can't ask Shortcuts which automations exist).
    @AppStorage(PaymentIntentSupport.lastPaymentKey) private var lastPayment: Double = 0
    @State private var showInbox = false
    /// The steps for this iOS (the harness passes one to show the other).
    var guide: ApplePaySetupGuide = .current

    private var store: PendingPaymentsStore { .shared }

    var body: some View {
        List {
            Section {
                statusCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            ForEach(guide.groups, id: \.titleKey) { group in
                ApplePaySetupSteps(group: group)
            }

            if !guide.manualGroups.isEmpty {
                Section {
                    NavigationLink {
                        ApplePayManualSetupView(guide: guide)
                    } label: {
                        Label(String(localized: "payments.setup.manual.link"), systemImage: "hand.point.up.left")
                    }
                } footer: {
                    Text(String(localized: "payments.setup.manual.footer"))
                }
            }

            Section {
                Button {
                    showInbox = true
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        SettingsIconTile(systemName: "tray.and.arrow.down.fill", color: .green)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "payments.setup.check.title"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(String(localized: "payments.setup.check.body"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if store.count > 0 {
                            Text(verbatim: "\(store.count)")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.accent, in: Capsule())
                        }
                    }
                }
                .buttonStyle(.plain)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "payments.setup.cardMemory"))
                    Text(String(localized: "payments.setup.russianCards"))
                }
            }

            Section {
                HStack(spacing: 12) {
                    SettingsIconTile(systemName: "plus.square.fill", color: .purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "payments.setup.newEntry.title"))
                            .font(.headline)
                        Text(String(localized: "payments.setup.newEntry.body"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
                NavigationLink {
                    QuickLaunchHelpView()
                } label: {
                    Label(String(localized: "payments.setup.howToLaunch"), systemImage: "bolt.fill")
                }
            } header: {
                Text(String(localized: "payments.setup.newEntry.section"))
            }
        }
        .navigationTitle(String(localized: "payments.setup.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInbox) {
            NavigationStack { PendingPaymentsView(showsClose: true) }
        }
        .onAppear { seen = true }
    }

    /// «Расход после Apple Pay · Автоматизация: не настроена / работает».
    private var statusCard: some View {
        let working = lastPayment > 0
        let status = working
            ? String(localized: "payments.setup.status.working")
            : String(localized: "payments.setup.status.off")
        let foot = working
            ? String(format: String(localized: "payments.setup.status.last"),
                     AppDateFormatters.dayMonth.string(from: Date(timeIntervalSince1970: lastPayment)))
            : String(localized: "payments.setup.status.stepCount \(guide.stepCount)")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "payments.setup.card.title"))
                        .font(.headline)
                    Text(String(localized: "payments.setup.card.subtitle"))
                        .font(.subheadline)
                        .opacity(0.85)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "payments.setup.status.label"))
                    .font(.subheadline)
                    .opacity(0.85)
                Text(status)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Divider().overlay(.white.opacity(0.3))
            Text(foot)
                .font(.subheadline)
                .opacity(0.85)
        }
        .foregroundStyle(.white)
        .accountColorCard(AccountCardLook(colorHex: working ? "#16A36B" : "#6D4BD8", tint: 100, texture: nil))
        .accessibilityElement(children: .combine)
    }
}

/// One group of the Apple Pay setup: numbered steps, each with its button
/// (add the ready shortcut, open «Команды») and the real screen with the
/// thing to tap ringed — in the app's language, like the text.
struct ApplePaySetupSteps: View {
    let group: ApplePaySetupGuide.Group
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section(String(localized: String.LocalizationValue(group.titleKey))) {
            ForEach(Array(group.steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(verbatim: "\(group.first + index)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        Text(markdown: String(localized: String.LocalizationValue(step.key)))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .noMidWordHyphens()
                    }
                    if let action = step.action {
                        actionButton(action)
                    }
                    if let image = step.image {
                        // A picture of «Команды», not a control: smaller,
                        // on a grey mat, so nobody taps its buttons here.
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        Image(ApplePaySetupGuide.imageName(image, language: AppLanguage.code))
                            .resizable()
                            .scaledToFit()
                            .clipShape(shape)
                            .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                            .frame(maxWidth: 280)
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .background(Color(.systemGray5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func actionButton(_ action: ApplePaySetupGuide.Action) -> some View {
        let title: String
        let icon: String
        let url: URL?
        switch action {
        case .addReadyShortcut(let link):
            title = String(localized: "payments.setup.ready.add")
            icon = "square.and.arrow.down.fill"
            url = link
        case .openShortcuts:
            title = String(localized: "payments.setup.openShortcuts")
            icon = "square.stack.3d.up.fill"
            url = URL(string: "shortcuts://")
        }
        return Button {
            if let url { openURL(url) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .accessibilityHidden(true)
                Text(title)
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.akifiPrimary)
        .controlSize(.large)
    }
}

/// The shortcut built by hand, for when the ready one's link doesn't open.
struct ApplePayManualSetupView: View {
    let guide: ApplePaySetupGuide

    var body: some View {
        List {
            ForEach(guide.manualGroups, id: \.titleKey) { group in
                ApplePaySetupSteps(group: group)
            }
        }
        .navigationTitle(String(localized: "payments.setup.manual.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// «Как запускать»: one press to a new entry — the Action button, Control
/// Center, Back Tap, Siri.
struct QuickLaunchHelpView: View {
    private let items: [(icon: String, color: Color, title: String, body: String)] = [
        ("button.horizontal.top.press.fill", .orange, "payments.launch.action.title", "payments.launch.action.body"),
        ("switch.2", .blue, "payments.launch.control.title", "payments.launch.control.body"),
        ("hand.tap.fill", .pink, "payments.launch.backTap.title", "payments.launch.backTap.body"),
        ("mic.fill", .purple, "payments.launch.siri.title", "payments.launch.siri.body"),
    ]

    var body: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 12) {
                    SettingsIconTile(systemName: item.icon, color: item.color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: String.LocalizationValue(item.title)))
                            .font(.headline)
                        Text(markdown: String(localized: String.LocalizationValue(item.body)))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .noMidWordHyphens()
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle(String(localized: "payments.setup.howToLaunch"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Home's «N новых оплат» card, shown only while payments wait.
struct PendingPaymentsHomeEntry: View {
    @State private var showInbox = false
    private var store: PendingPaymentsStore { .shared }

    var body: some View {
        if store.count > 0 {
            Button {
                showInbox = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "wave.3.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color(hex: "#1E293B"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "payments.home.title \(store.count)"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(String(localized: "payments.home.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .akifiCard()
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showInbox) {
                NavigationStack { PendingPaymentsView(showsClose: true) }
            }
        }
    }
}

private extension Text {
    /// An already localized string with **bold** marks (not looked up again
    /// as a key).
    init(markdown text: String) {
        self.init((try? AttributedString(markdown: text)) ?? AttributedString(text))
    }
}

private extension View {
    /// Text with bold runs gets hyphenated by the Russian rules
    /// («Автомати-зация», «Немед-ленный»); typeset by the English ones it
    /// breaks only between words. Reading and VoiceOver are unaffected.
    func noMidWordHyphens() -> some View {
        typesettingLanguage(Locale.Language(identifier: "en"))
    }
}
