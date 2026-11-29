import SwiftUI
import AppIntents

/// «Новые оплаты» — Apple Pay payments the Shortcuts automation handed
/// over, waiting to be filed (`PendingPaymentsStore`). Each comes prepared:
/// category and account guessed from the merchant, the amount, the card;
/// «Записать» books it as is, «Изменить» opens the full form.
struct PendingPaymentsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dismiss) private var dismiss
    /// Presented as a sheet (Home): a close button.
    var showsClose = false

    @State private var editing: PendingPayment?
    @State private var saving: Set<UUID> = []
    @State private var errorMessage: String?

    private var store: PendingPaymentsStore { .shared }

    var body: some View {
        let context = QuickEntryContext(dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
        let items = store.items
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
                        row(payment, context: context)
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
                    Text(String(localized: "payments.section.footer"))
                }

                if items.count > 1, items.allSatisfy({ PendingPaymentPlanner.draft(for: $0, context: context).isReadyToSave }) {
                    Section {
                        Button {
                            Task { await recordAll(items, context: context) }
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
                prefill: PendingPaymentPlanner.formPrefill(for: payment, context: context)
            ) {
                store.remove(payment.id)
                await appViewModel.dataStore.loadAll()
            }
            // «Отменить» in the saved toast puts the payment back.
            .onUndoSave { store.add(payment) }
        }
        .onAppear { store.reload() }
        // This sheet stays open after «Записать»: the toast shows here.
        .undoToastHost()
    }

    // MARK: Row

    private func row(_ payment: PendingPayment, context: QuickEntryContext) -> some View {
        let draft = PendingPaymentPlanner.draft(for: payment, context: context)
        let category = context.displayCategory(draft.categoryId)
        let account = context.account(draft.accountId)
        let isSaving = saving.contains(payment.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Text(category?.icon ?? "💳")
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .background(Color(hex: category?.color ?? "#94A3B8").opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(payment.merchant ?? String(localized: "payments.noMerchant"))
                        .font(.headline)
                        .lineLimit(1)
                    Text([category?.name ?? String(localized: "payments.noCategory"), account?.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text([AppDateFormatters.dayMonth.string(from: payment.date) + ", " + AppDateFormatters.shortTime.string(from: payment.date), payment.card]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(CurrencyManager.signed(amountText(payment, account: account), prefix: "-"))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                Button {
                    Task { await record(payment, draft: draft) }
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
    }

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
    private func record(_ payment: PendingPayment, draft: QuickEntryDraft) async {
        guard draft.isReadyToSave else { editing = payment; return }
        guard let created = await file(payment, draft: draft) else {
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
    private func recordAll(_ items: [PendingPayment], context: QuickEntryContext) async {
        var filed: [(payment: PendingPayment, id: String)] = []
        for payment in items {
            let draft = PendingPaymentPlanner.draft(for: payment, context: context)
            guard draft.isReadyToSave, let created = await file(payment, draft: draft) else { break }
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
    private func file(_ payment: PendingPayment, draft: QuickEntryDraft) async -> Transaction? {
        saving.insert(payment.id)
        defer { saving.remove(payment.id) }
        do {
            let submitter = QuickEntrySubmitter(dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
            let created = try await submitter.submit(draft)
            CardAccountMemory.remember(card: payment.card, accountId: draft.accountId)
            withAnimation { store.remove(payment.id) }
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
    @Environment(\.openURL) private var openURL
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

            Section {
                Button {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .accessibilityHidden(true)
                        Text(String(localized: "payments.setup.openShortcuts"))
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if guide.offersReadyShortcut(), let url = ApplePaySetupGuide.readyShortcutURL {
                readyShortcut(url)
            }

            ForEach(guide.groups, id: \.titleKey) { group in
                steps(String(localized: String.LocalizationValue(group.titleKey)), keys: group.stepKeys, from: group.first)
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
            : String(localized: "payments.setup.status.steps")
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

    /// iOS 27: the shortcut with its trigger, added in one tap; the steps
    /// below stay for doing it by hand.
    private func readyShortcut(_ url: URL) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    SettingsIconTile(systemName: "square.and.arrow.down.fill", color: .indigo)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "payments.setup.ready.title"))
                            .font(.headline)
                        Text(String(localized: "payments.setup.ready.body"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    openURL(url)
                } label: {
                    Text(String(localized: "payments.setup.ready.add"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
            }
            .padding(.vertical, 4)
        } footer: {
            Text(String(localized: "payments.setup.ready.manual"))
        }
    }

    private func steps(_ title: String, keys: [String], from first: Int) -> some View {
        Section(title) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: "\(first + index)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(markdown: String(localized: String.LocalizationValue(key)))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .noMidWordHyphens()
                }
                .padding(.vertical, 2)
            }
        }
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
