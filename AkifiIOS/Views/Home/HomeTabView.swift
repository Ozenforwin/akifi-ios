import SwiftUI

struct HomeTabView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(CurrentAccountContext.self) private var currentAccountContext
    @State private var viewModel = HomeViewModel()
    /// A lesson asked for in Settings → «Обучение» runs on Home's tabs:
    /// Settings (pushed on this stack) closes first.
    @Environment(SpotlightManager.self) private var spotlight: SpotlightManager?
    /// Settings → «Карты счетов»: the carousel or the deck.
    @AppStorage(AccountCardsStyle.storageKey) private var cardsStyle: AccountCardsStyle = .carousel
    @State private var showAddAccount = false
    @State private var showProfile = false
    /// «Уведомления» — the bell in the top bar.
    @State private var showNotifications = false
    @State private var showShareAccount = false
    @State private var showSearch = false
    @State private var editingAccount: Account?
    @State private var sharingAccount: Account?
    @State private var editingTransaction: Transaction?
    @State private var showBankImport = false
    @State private var showReceiptScanner = false
    @State private var showAddTransaction = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dataStore: DataStore { appViewModel.dataStore }
    /// Static, not an instance stored on the view: a class instance in a
    /// View's stored properties makes every value of the view "different",
    /// so each MainTabView pass re-ran this whole body (P4).
    private static let accountRepo = AccountRepository()

    /// Before the user has data (`HomeFirstRun`): the demo only once the
    /// first load is done; the user's own account card as soon as there is
    /// one, operations or not.
    private var firstRun: HomeFirstRun.Input {
        HomeFirstRun.Input(
            hasAccounts: !dataStore.accounts.isEmpty,
            hasTransactions: !dataStore.transactions.isEmpty,
            isFirstLoadRunning: !appViewModel.isInitialLoadComplete
        )
    }

    /// No operations yet (and the first load is done): the demo blocks.
    private var isNewUser: Bool { HomeFirstRun.showsDemoBlocks(firstRun) }

    /// The first load after sign-in runs with nothing in memory: redacted
    /// placeholders, not the demo.
    private var isFirstLoadSkeleton: Bool { HomeFirstRun.showsSkeleton(firstRun) }

    private var selectedAccount: Account? {
        viewModel.selectedAccount(from: dataStore.accounts)
    }

    /// Shared = the account has more than one member in `account_members`
    /// (B7). Until the membership snapshot is loaded (first launch offline)
    /// fall back to the old signal — someone else has rows on it — read from
    /// the memoized index instead of scanning every transaction per render.
    private func isSharedAccount(_ account: Account) -> Bool {
        let viewerId = dataStore.profile?.id
        if let shared = dataStore.accountMembership.isShared(account.id, viewerId: viewerId) {
            return shared
        }
        return dataStore.profilesMap.count > 1
            && dataStore.derivedCache.transactionIndex(for: dataStore).accountsWithOtherAuthors.contains(account.id)
    }

    /// Latest 10 rows (one per transfer group) for the carousel's account,
    /// memoized per data revision.
    private var recentTransactionsForAccount: [Transaction] {
        dataStore.derivedCache.recentTransactions(for: dataStore, accountId: selectedAccount?.id)
    }

    /// Changes when the signed-in user or the set of accounts changes —
    /// both can change who is a member of what.
    private var membershipTrigger: String {
        (dataStore.profile?.id ?? "") + "|" + dataStore.accounts.map(\.id).sorted().joined(separator: ",")
    }

    /// Whether the account card has scrolled away (`HomePinnedAccountBar`).
    /// An object only the overlay reads: flipping it mid-scroll used to run
    /// this whole body — cards, rows, top bar — at that very frame.
    @State private var pinnedAccount = HomePinnedAccountState()

    /// Holding an account card: the cards become a list to rearrange.
    @State private var reorder = AccountReorderModel()
    @State private var cardHitMap = AccountCardHitMap()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // 0. Header — the navigation bar (title, avatar, assistant,
                    //    notifications and currency, see `HomeTabToolbar`).

                    // 1. Account Carousel
                    accountSection
                        .zIndex(1)

                    VStack(spacing: 12) {
                        // 1b. Shortcuts: the shared account's overview, «Долги»,
                        //     new Apple Pay payments — pills, not cards.
                        if !isNewUser {
                            HomeQuickActions(sharedAccount: selectedAccount.flatMap { isSharedAccount($0) ? $0 : nil })
                        }

                        // 2. Streak
                        StreakBadgeView()

                        // 3. AI Insights
                        InsightCardsView()
                            .spotlight(.insightCards)

                        // 4. Savings
                        HomeSavingsSnapshotView()

                        // NOTE: Net Worth shortcut moved to Settings with a BETA
                        // badge — data quality is still rough (sums look
                        // duplicative when user has no assets/liabilities) and
                        // it doesn't deserve prime Home real estate yet.

                        // 4c. Deposits shortcut — aggregate principal+accrued
                        //     and nearest maturity countdown. Hidden until
                        //     the user has at least one deposit.
                        if !isNewUser && dataStore.accounts.contains(where: { $0.accountType == .deposit }) {
                            NavigationLink(destination: DepositListView()) {
                                DepositsShortcutCard()
                            }
                            .buttonStyle(.plain)
                        }

                        // 6. Summary Cards
                        summarySection

                        // NOTE: "Отчёты" (Reports, PDF export) and "Челленджи"
                        // (Savings Challenges) have been moved to Settings with a
                        // BETA badge — functionality is still rough around the
                        // edges and doesn't deserve premium Home real estate yet.

                        // 7. Recent Transactions
                        transactionsSection
                    }
                    .homeBehindReorder(reorder.isEditing) { doneReordering() }
                }
                .padding(.horizontal)
                .padding(.top, 4)
                .homeFirstLoadPlaceholder(isFirstLoadSkeleton)
            }
            // The system insets content for the tab bar; this is only the
            // room the floating «+» needs so the last row can scroll clear.
            .contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
            // Once the account card has scrolled away, its name and balance
            // stay pinned under the title (Vladimir, 2026-11-29). An overlay,
            // not a safe-area inset: the content must not jump when it shows.
            .scrollIndicators(.hidden)
            // The large coloured sums of the month card showed through the
            // collapsed glass header (UX audit, 2026-11-29): iOS 26's hard
            // scroll edge keeps the title bar legible.
            .akifiHardScrollEdge(.top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                HomePinnedAccountBar.isPinned(offset: geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { [pinnedAccount] _, pinned in
                withAkifiMotion(.reveal, reduceMotion: reduceMotion) { pinnedAccount.isPinned = pinned }
            }
            .overlay(alignment: .top) {
                HomePinnedAccountOverlay(state: pinnedAccount, account: isNewUser || reorder.isEditing ? nil : selectedAccount)
            }
            .background(Color(.systemGroupedBackground))
            .refreshable {
                await dataStore.loadAll()
                await NoSpendDaysStore.shared.refresh(userId: dataStore.profile?.id)
                await dataStore.accountMembership.refresh(viewerId: dataStore.profile?.id, force: true)
                // «Доступно сегодня» comes from the server's budget numbers;
                // an explicit pull asks for them again (Y2).
                await BudgetMetricsStore.shared.refresh(dataStore: dataStore, force: true)
            }
            .task(id: membershipTrigger) {
                await dataStore.accountMembership.refresh(viewerId: dataStore.profile?.id)
            }
            .onChange(of: scenePhase) { _, phase in
                // Left in the middle of it: keep what was arranged.
                if phase == .background { finishReorder() }
                // A partner accepting an invite changes membership without
                // touching our account list — re-check on return to the app.
                guard phase == .active else { return }
                Task { await dataStore.accountMembership.refresh(viewerId: dataStore.profile?.id) }
                Task { await NotificationFeedStore.shared.refresh() }
            }
            .akifiAnimation(.fade, value: isNewUser)
            .navigationTitle(String(localized: "tab.home"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                HomeTabToolbar(
                    onProfile: { showProfile = true },
                    onNotifications: { showNotifications = true },
                    onDone: endReorder
                )
            }
            .navigationDestination(isPresented: $showProfile) {
                SettingsView()
            }
            .navigationDestination(isPresented: $showNotifications) {
                NotificationFeedView()
            }
            // The bell's dot needs the history — read it with Home.
            .task { await NotificationFeedStore.shared.refresh() }
            .onChange(of: spotlight?.pendingLessons) { _, pending in
                if pending != nil { showProfile = false }
            }
            .sheet(isPresented: $showAddAccount) {
                AccountFormView {
                    await dataStore.loadAll()
                }
            }
            .sheet(item: $sharingAccount) { account in
                ShareAccountView(account: account)
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
            }
            .sheet(item: $editingAccount) { account in
                AccountFormView(editingAccount: account) {
                    await dataStore.loadAll()
                }
            }
            .sheet(item: $editingTransaction) { transaction in
                if transaction.isTransfer {
                    TransferFormView(
                        accounts: dataStore.accounts,
                        editingTransaction: transaction
                    ) {
                        await dataStore.loadAll()
                    }
                } else {
                    TransactionFormView(
                        categories: dataStore.displayCategories,
                        accounts: dataStore.accounts,
                        editingTransaction: transaction
                    ) {
                        await dataStore.loadAll()
                    }
                }
            }
            .sheet(isPresented: $showAddTransaction) {
                TransactionFormView(
                    categories: dataStore.displayCategories,
                    accounts: dataStore.accounts
                ) {
                    // loadAll (not just rebuildCaches) — matches every other
                    // form completion: picks up server-side effects like
                    // auto-transfer triplets and subscription auto-match.
                    await dataStore.loadAll()
                }
            }
            .sheet(isPresented: $showBankImport) {
                NavigationStack {
                    BankImportView()
                }
            }
            .sheet(isPresented: $showReceiptScanner) {
                ReceiptScannerView {
                    await dataStore.loadAll()
                }
            }
            .onDisappear { finishReorder() }
            .onChange(of: reorder.isEditing) { _, editing in
                currentAccountContext.isArrangingAccounts = editing
            }
            // Mirror the carousel's selected account into the shared
            // FAB context so the new-transaction sheet can pre-fill the
            // Account picker. Re-syncs when the carousel scrolls or when
            // the accounts list itself changes (e.g. after a fresh load).
            .onAppear {
                currentAccountContext.accountId = selectedAccount?.id
            }
            .onChange(of: viewModel.selectedAccountIndex) { _, _ in
                currentAccountContext.accountId = selectedAccount?.id
            }
            .onChange(of: dataStore.accounts.map(\.id)) { _, _ in
                currentAccountContext.accountId = selectedAccount?.id
            }
            // A widget opened this account (akifi://account?id=): select it
            // once the accounts are in — also on a cold start, when the
            // link came before the data.
            .onChange(of: pendingAccountTrigger, initial: true) { _, _ in
                applyPendingAccount()
            }
        }
    }

    // MARK: - Account from a widget

    private struct PendingAccountTrigger: Equatable {
        let id: String?
        let accountIds: [String]
        let isLoading: Bool
    }

    private var pendingAccountTrigger: PendingAccountTrigger {
        PendingAccountTrigger(
            id: appViewModel.pendingHomeAccountId,
            accountIds: dataStore.accounts.map(\.id),
            isLoading: dataStore.isLoading
        )
    }

    private func applyPendingAccount() {
        guard let id = appViewModel.pendingHomeAccountId else { return }
        if viewModel.applyPendingAccount(id, accounts: dataStore.accounts, isLoading: dataStore.isLoading) {
            appViewModel.pendingHomeAccountId = nil
        }
    }

    // MARK: - Account Section

    /// The account cards in the style chosen in Settings.
    @ViewBuilder
    private func accountCards(
        accounts: [Account],
        selectedIndex: Binding<Int>,
        balanceFor: @escaping (Account) -> Int64,
        onAddAccount: @escaping () -> Void,
        onEditAccount: @escaping (Account) -> Void,
        onShareAccount: @escaping (Account) -> Void,
        onSetPrimary: @escaping (Account) -> Void,
        onReorder: (() -> Void)? = nil
    ) -> some View {
        switch cardsStyle {
        case .carousel:
            AccountCarouselView(
                accounts: accounts, selectedIndex: selectedIndex, balanceFor: balanceFor,
                onAddAccount: onAddAccount, onEditAccount: onEditAccount,
                onShareAccount: onShareAccount, onSetPrimary: onSetPrimary, onReorder: onReorder
            )
        case .deck:
            AccountDeckView(
                accounts: accounts, selectedIndex: selectedIndex, balanceFor: balanceFor,
                onAddAccount: onAddAccount, onEditAccount: onEditAccount,
                onShareAccount: onShareAccount, onSetPrimary: onSetPrimary, onReorder: onReorder,
                hitMap: cardHitMap
            )
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        switch HomeFirstRun.accountSection(firstRun) {
        case .skeleton:
            HomeAccountSkeletonCard()
        case .demo:
            accountCards(
                accounts: DemoData.accounts,
                selectedIndex: .constant(0),
                balanceFor: { _ in DemoData.accounts.first?.initialBalance ?? 0 },
                onAddAccount: { showAddAccount = true },
                onEditAccount: { _ in },
                onShareAccount: { _ in },
                onSetPrimary: { _ in }
            )
            .demoBlur(
                hint: String(localized: "welcome.accountHint"),
                buttonTitle: String(localized: "home.addAccount")
            ) { showAddAccount = true }
        case .addFirstAccount:
            // Empty state: the glass «Новый счёт» card where the first
            // account will be (as at the end of the carousel and the deck).
            AddAccountCard { showAddAccount = true }
        case .accounts:
            AccountReorderContainer(
                model: reorder,
                accounts: dataStore.accounts,
                selectedId: selectedAccount?.id,
                hitMap: cardHitMap,
                balanceFor: dataStore.balance
            ) {
                accountCards(
                    accounts: dataStore.accounts,
                    selectedIndex: $viewModel.selectedAccountIndex,
                    balanceFor: dataStore.balance,
                    onAddAccount: { showAddAccount = true },
                    onEditAccount: { account in editingAccount = account },
                    onShareAccount: { account in sharingAccount = account },
                    onSetPrimary: { account in
                        guard !account.isPrimary else { return }
                        Task {
                            do {
                                try await Self.accountRepo.setPrimary(id: account.id)
                                await dataStore.loadAll()
                                // First in the list — unless the user has
                                // arranged it themselves.
                                viewModel.select(account.id, in: dataStore.accounts)
                            } catch {
                                print("⭐ setPrimary error: \(error)")
                            }
                        }
                    },
                    onReorder: startReorder
                )
            }
            .spotlight(.accountCard)
        }
    }

    // MARK: - Moving the accounts

    /// «Изменить порядок» in the card's menu; nil with one account.
    private var startReorder: (() -> Void)? {
        guard dataStore.accounts.count > 1 else { return nil }
        return { beginReorder() }
    }

    /// «Готово» in the top bar; nil outside the mode.
    private var endReorder: (() -> Void)? {
        guard reorder.isEditing else { return nil }
        return { doneReordering() }
    }

    /// From the card's «…» menu (nothing in hand yet).
    private func beginReorder() {
        withAkifiMotion(.reveal, reduceMotion: reduceMotion) {
            reorder.begin(ids: dataStore.accounts.map(\.id))
        }
    }

    /// «Готово» or a tap on the rest of Home: back to the cards, wherever
    /// the list had scrolled to.
    private func doneReordering() {
        finishReorder()
        HomeScrollToTop.run()
    }

    /// The mode is over: the cards come back in the new order, on the account that
    /// was selected.
    private func finishReorder() {
        guard reorder.isEditing else { return }
        currentAccountContext.isArrangingAccounts = false
        let selectedId = selectedAccount?.id
        withAkifiMotion(.reveal, reduceMotion: reduceMotion) {
            guard let order = reorder.finish() else { return }
            HapticManager.success()
            dataStore.setAccountOrder(order)
            if let selectedId { viewModel.select(selectedId, in: dataStore.accounts) }
        }
        Task { await dataStore.syncAccountOrder() }
    }

    // MARK: - Summary Section

    @ViewBuilder
    private var summarySection: some View {
        if isNewUser {
            SummaryCardsView(
                transactions: DemoData.transactions,
                selectedAccount: nil
            )
            .demoBlur(
                hint: String(localized: "welcome.summaryHint"),
                buttonTitle: String(localized: "welcome.addTransaction")
            ) { QuickEntryInbox.shared.submit(QuickEntryRequest(mode: .expense, source: .addButton)) }
        } else {
            SummaryCardsView(
                transactions: dataStore.transactions,
                selectedAccount: viewModel.selectedAccount(from: dataStore.accounts)
            )
            .spotlight(.summaryCards)
        }
    }

    // MARK: - Transactions Section

    @ViewBuilder
    private var transactionsSection: some View {
        if isNewUser {
            RecentTransactionsView(
                transactions: DemoData.transactions,
                categories: DemoData.categories
            )
            .demoBlur(
                hint: String(localized: "welcome.transactionsHint"),
                buttonTitle: String(localized: "welcome.addTransaction")
            ) { QuickEntryInbox.shared.submit(QuickEntryRequest(mode: .expense, source: .addButton)) }
        } else {
            // A swiped-away row is gone at once; the delete itself waits
            // for its «Удалено · Отменить» toast.
            let hidden = UndoToastCenter.shared.hiddenTransactionIds
            RecentTransactionsView(
                transactions: hidden.isEmpty ? recentTransactionsForAccount : recentTransactionsForAccount.filter { !hidden.contains($0.id) },
                categories: dataStore.categories,
                scopeAccountId: selectedAccount?.id,
                onEdit: { tx in editingTransaction = tx },
                onDelete: { tx in
                    UndoToastCenter.shared.deleteRow(tx, dataStore: dataStore, currencyManager: appViewModel.currencyManager)
                }
            )
        }
    }
}

// MARK: - Shared Account Shortcut Card

/// Row-like card under the carousel that opens the shared account's detail
/// (settlement). Content, not glass; the account colour tints the icon
/// tile only.
private struct SharedAccountShortcutCard: View {
    let account: Account

    @ScaledMetric(relativeTo: .body) private var iconTileSize: CGFloat = 36

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(hex: account.color))
                .frame(width: iconTileSize, height: iconTileSize)
                .background(Color(hex: account.color).opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "sharedAccount.openDetail"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(String(localized: "settlement.title"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .akifiCard()
        .contentShape(RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous))
    }
}
