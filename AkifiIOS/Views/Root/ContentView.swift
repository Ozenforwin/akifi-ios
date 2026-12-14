import SwiftUI

enum SheetDestination: Identifiable {
    /// The full form, prefilled — quick entry's «Подробнее».
    case transactionForm(TransactionFormPrefill)
    /// The transfer form; quick entry's «Перевод» hands over what was typed.
    case transfer(TransferFormPrefill?)
    case receipt
    /// «Дал в долг» / «Взял в долг» from the «+» menu.
    case debt(DebtAction)

    var id: String {
        switch self {
        case .transactionForm: "transactionForm"
        case .transfer: "transfer"
        case .receipt: "receipt"
        case .debt(let action): "debt.\(action.rawValue)"
        }
    }
}

struct ContentView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var showSplash = true

    var body: some View {
        @Bindable var auth = appViewModel.authManager
        ZStack {
            Group {
                if !showSplash && !appViewModel.authManager.isLoading {
                    if appViewModel.authManager.isPasswordRecoveryPending {
                        // A password-reset link signed the user in (A1).
                        NewPasswordView()
                    } else if !appViewModel.authManager.isAuthenticated {
                        LoginView()
                    } else if !appViewModel.hasCompletedOnboarding {
                        OnboardingView()
                    } else {
                        MainTabView()
                    }
                }
            }

            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        // One handler for every URL, also on the login screen: email links
        // (A1) must work signed out, invites wait for the signed-in UI.
        .onOpenURL { url in
            appViewModel.open(url)
        }
        // An email link that failed with no auth sheet on screen (cold
        // start from the link, or already signed in).
        .errorToast($auth.authLinkError)
        .task {
            // `initialize()` returns as soon as the disk cache is on screen
            // (P3) — the network refresh continues behind the UI. Without a
            // cache (first launch) it waits for the network.
            // No fixed minimum: with the cache on disk the UI is ready in
            // milliseconds, and holding a 1.5 s splash on every cold start
            // only made the app feel slow. The splash's logo fades in from
            // nothing, so a fast start never flashes it.
            let initTask = Task { await appViewModel.initialize() }
            // The splash must never be held hostage by the network: if
            // init is still running after 12 s (offline cold start with an
            // expired token stacks SDK retries), show the UI — cached data
            // renders and init finishes in the background.
            _ = try? await withTimeout(seconds: 12) { await initTask.value }
            if appViewModel.authManager.isLoading {
                // Init blew the deadline before auth resolved — decide from
                // the keychain and load cached data so the screen behind
                // the splash is never empty (black screen).
                appViewModel.authManager.forceResolveFromLocalSession()
                if appViewModel.authManager.isAuthenticated {
                    await appViewModel.loadAfterAuth()
                }
            }
            withAnimation(.easeOut(duration: 0.3)) {
                showSplash = false
            }
            // Once the background refresh has fresh subscriptions, reconcile
            // pending notifications with them. Non-blocking for the UI.
            Task {
                await appViewModel.waitForInitialRefresh()
                guard appViewModel.authManager.isAuthenticated else { return }
                let subs = appViewModel.dataStore.subscriptions
                await NotificationManager.rescheduleAllReminders(subscriptions: subs)
                await scheduleWeeklyDigestIfNeeded()
            }
        }
        .onChange(of: appViewModel.authManager.isAuthenticated) { _, isAuth in
            if isAuth {
                Task {
                    await appViewModel.loadAfterAuth()
                    await appViewModel.waitForInitialRefresh()
                    guard appViewModel.authManager.isAuthenticated else { return }
                    let subs = appViewModel.dataStore.subscriptions
                    await NotificationManager.rescheduleAllReminders(subscriptions: subs)
                    await scheduleWeeklyDigestIfNeeded()
                }
            }
        }
    }

    @MainActor
    private func scheduleWeeklyDigestIfNeeded() async {
        let dataStore = appViewModel.dataStore
        let fmt = appViewModel.currencyManager
        // Snapshot on main actor before crossing concurrency boundary.
        let transactions = dataStore.transactions
        let categories = dataStore.categories
        let budgets = dataStore.budgets
        let subscriptions = dataStore.subscriptions
        let ctx = dataStore.currencyContext
        let body = InsightEngine.weeklyDigest(
            InsightEngine.Input(
                transactions: transactions,
                categories: categories,
                budgets: budgets,
                subscriptions: subscriptions,
                formatAmount: { amount in
                    MainActor.assumeIsolated { fmt.formatAmount(amount.displayAmount) }
                },
                formatAmountInCurrency: { amount, currency in
                    InsightCardsView.formatInCurrency(amount: amount, currency: currency)
                },
                accountsById: ctx.accountsById,
                fxRates: ctx.fxRates,
                baseCode: ctx.baseCode,
                externalSpendByBudget: dataStore.externalSpendByBudget
            )
        )
        // Not when notifications are off, not when the server sends it (N2).
        await NotificationManager.syncWeeklyDigest(
            body: body,
            userId: appViewModel.authManager.currentUser?.id.uuidString.lowercased()
        )
    }
}

// MARK: - MainTabView

/// The signed-in shell (1.6): system `TabView` (Liquid Glass on iOS 26) with
/// Главная · Операции · Аналитика · Бюджеты, the assistant as a sheet
/// (opened from Home's top bar), the floating «+», top banners and the
/// app-wide overlays (achievements, streaks, spotlight tour).
///
/// Tab lifetime: the system `TabView` builds a tab on its first selection
/// and keeps it — state, scroll position and navigation stack survive
/// switches (what the pre-1.6 opacity keep-alive stack did by hand).
struct MainTabView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @AppStorage("hapticEnabled") private var hapticEnabled = true
    @State private var selectedTab: AppTab = .home
    @State private var assistantVM = AssistantViewModel()
    @State private var activeSheet: SheetDestination?
    /// The quick-entry sheet, its undo toast and the «Подробнее» hand-over.
    @State private var quickEntry = QuickEntryCoordinator()
    /// Achievements, reached goals and streak milestones — queued, one
    /// overlay at a time.
    private var achievementCenter: AchievementCenter { .shared }
    @State private var spotlightManager = SpotlightManager()
    @State private var pendingInvite: PendingInvite?
    /// Where the tab bar is — its top, its minimised round button — for
    /// the «+» and the banners. Read only by their own layers: this body
    /// never reads it, so the bar minimising at the start of a scroll
    /// doesn't run it (and every tab's) again.
    @State private var tabBarPlacement = TabBarPlacement()
    @State private var isKeyboardVisible = false
    /// The assistant — a sheet over the current tab, opened from Home's
    /// top bar (it left the tab bar on 2026-12-01: rarely used).
    @State private var showAssistant = false
    /// The tour was due while the assistant was open — it starts when the
    /// user closes the chat instead of pulling them out of it.
    @State private var spotlightStartPending = false
    /// «Знакомство с Akifi» — the invitation in place of a tour that
    /// starts by itself.
    @State private var showTourIntro = false
    /// A Beta screen (Journal, Savings) opened by a push or the assistant.
    @State private var openScreen: AppScreen?
    /// «Пересчёт цен» from Control Center or a Home-screen quick action
    /// (`PriceScanInbox`).
    @State private var showPriceScan = false

    private struct PendingInvite: Identifiable {
        let code: String
        let kind: AcceptInviteView.InviteKind
        var id: String { "\(kind)-\(code)" }
    }
    /// Tracks the account the user is currently "looking at" (Home carousel
    /// selection or a pushed shared-account detail). Read by the FAB to
    /// preselect the Account picker on the new-transaction sheet. Only
    /// honored while `selectedTab == .home` — the other tabs don't have
    /// a contextual account.
    @State private var currentAccountContext = CurrentAccountContext()
    /// Debounced offline-queue sync fired when connectivity returns.
    @State private var reconnectSyncTask: Task<Void, Never>?

    /// The `TabView`'s selection. Its setter runs for taps on the tab bar
    /// only — programmatic switches (deep links, push taps, spotlight, the
    /// assistant) assign `selectedTab` directly — so the tap haptic doesn't
    /// fire for them. Screen logging lives in `onChange(of: selectedTab)`:
    /// one point covers taps AND programmatic switches, and re-tapping the
    /// active tab emits no duplicate screen event.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { newTab in
                if newTab != selectedTab, hapticEnabled {
                    HapticManager.light()
                }
                selectedTab = newTab
            }
        )
    }

    var body: some View {
        ZStack {
            tabView

            // «+» — above the tab bar, trailing; beside the round button of
            // a minimised bar (where the assistant's tab used to be).
            // Hidden while a keyboard is up.
            FloatingAddButtonLayer(
                placement: tabBarPlacement,
                selectedTab: selectedTab,
                isKeyboardVisible: isKeyboardVisible,
                accountContext: currentAccountContext
            ) { action in
                handleFABAction(action)
            }

            // Celebration overlay — achievements, a reached goal, a streak
            // milestone — one at a time, the next after this one closes.
            if let celebration = achievementCenter.current {
                CelebrationOverlay(celebration: celebration) {
                    achievementCenter.dismissCurrent()
                }
                .id(celebration.id)
                .transition(.opacity)
                .zIndex(4)
            }

            // Banners (non-modal, below overlays): offline state, data
            // problems (Y7), the subscription auto-match undo and the quick
            // entry toast. Small glass capsules, stacked, never overlapping —
            // just above the «+», so they never cover a title or a toolbar
            // (UX audit, 2026-11-29: «Не всё обновилось…» lay over «Главная»).
            // The keyboard's safe area stays: with it up they ride above it.
            FloatingBannerLayer(
                placement: tabBarPlacement,
                selectedTab: selectedTab,
                isKeyboardVisible: isKeyboardVisible
            ) {
                banners
            }
            .zIndex(2)

            if showTourIntro {
                tourIntro
                    .zIndex(4.5)
            }

            // Spotlight onboarding overlay (must be LAST — above everything)
            SpotlightOverlayView(manager: spotlightManager)
                .zIndex(5)
        }
        .environment(currentAccountContext)
        .environment(spotlightManager)
        // A lesson from Settings → «Обучение»: Home pops Settings, then it
        // runs.
        .onChange(of: spotlightManager.pendingLessons) { _, pending in
            guard pending != nil else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.6))
                spotlightManager.startPending()
            }
        }
        // Each step shows on its own tab (also the first one: the tour may
        // start while another tab is open).
        .onChange(of: spotlightStepKey) { _, _ in
            if let tab = spotlightManager.requiredTab, tab != selectedTab {
                withAnimation(.easeInOut(duration: 0.3)) { selectedTab = tab }
            }
        }
        // No step may point at nothing: once the step's tab had time to
        // appear, a step whose target isn't on screen is skipped.
        .task(id: spotlightStepKey) {
            guard spotlightManager.isActive else { return }
            try? await Task.sleep(for: SpotlightManager.anchorGracePeriod)
            guard !Task.isCancelled else { return }
            spotlightManager.skipStepIfUnanchored()
        }
        .onChange(of: selectedTab) { oldTab, newTab in
            let shown = newTab.resolvedForTabBar
            if shown != newTab {
                selectedTab = shown
                return
            }
            AnalyticsService.logScreen(newTab.screenName)
        }
        .onChange(of: showAssistant) { _, shown in
            if shown {
                assistantVM.dataStore = appViewModel.dataStore
                AnalyticsService.logScreen(AppTab.assistant.screenName)
            } else if spotlightStartPending {
                spotlightStartPending = false
                startSpotlight(after: .seconds(0.5))
            }
        }
        .sheet(isPresented: $showAssistant) {
            AssistantView(viewModel: assistantVM, showsCloseButton: true) { target in
                // The sheet closes itself first; a form or another tab
                // comes once it is gone.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    handleNavigationTarget(target)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onChange(of: NetworkMonitor.shared.isConnected) { wasConnected, isConnected in
            // Drain the offline queue as soon as connectivity returns.
            // Short debounce so a flapping path (elevator Wi-Fi) doesn't
            // fire overlapping sync rounds; the queue's isProcessing guard
            // is the second line of defense.
            reconnectSyncTask?.cancel()
            guard !wasConnected, isConnected else { return }
            reconnectSyncTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await appViewModel.dataStore.syncPendingOperations()
                // Rates may be stale (or fallback) after an offline start —
                // refresh them now that the network is back so FX-converted
                // balances snap to real values.
                await appViewModel.currencyManager.fetchRates()
                appViewModel.dataStore.currencyContextDidChange()
            }
        }
        .task {
            // The assistant's request carries the client context (balances
            // in account currency, FX rates, display currency, language)
            // built from the data store — attach it before the assistant
            // can be opened.
            assistantVM.dataStore = appViewModel.dataStore
            // Defer spotlight for new users — show it after first transaction
            if !appViewModel.dataStore.transactions.isEmpty {
                startSpotlight(after: .seconds(1.0))
            }
        }
        .background {
            // Observes `transactions` in its own tiny view: an `onChange` here
            // made every data change re-run this whole body and rebuild the
            // struct of every kept-alive tab (P2).
            TransactionCountObserver { newCount in
                if newCount > 0 {
                    startSpotlight(after: .seconds(1.0))
                    // Streak milestone check (piggy-backs on transaction change).
                    checkStreakMilestone()
                    // An operation can earn an achievement — check now, not
                    // at the next cold launch.
                    achievementCenter.requestCheck(dataStore: appViewModel.dataStore)
                }
            }
        }
        // A tapped notification: its tab, or a Beta screen over the current
        // one (the weekly digest → Journal, a goal milestone → Savings).
        // `initial: true` takes a tap that cold-started the app.
        .onChange(of: PushRouteInbox.shared.pending, initial: true) { _, _ in
            switch PushRouteInbox.shared.take() {
            case .tab(let tab):
                withAnimation { selectedTab = tab }
            case .screen(let screen):
                openScreen = screen
            case nil:
                break
            }
        }
        .sheet(item: $openScreen) { screen in
            AppScreenSheet(screen: screen)
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .transactionForm(let prefill):
                    TransactionFormView(
                        categories: appViewModel.dataStore.displayCategories,
                        accounts: appViewModel.dataStore.accounts,
                        prefill: prefill
                    ) {
                        await appViewModel.dataStore.loadAll()
                    }
                case .transfer(let prefill):
                    TransferFormView(accounts: appViewModel.dataStore.accounts, prefill: prefill) {
                        await appViewModel.dataStore.loadAll()
                    }
                case .receipt:
                    ReceiptScannerView {
                        await appViewModel.dataStore.loadAll()
                    }
                case .debt(let action):
                    DebtQuickActionSheet(action: action)
                }
            }
        }
        // Quick entry: «+», the inbox (links, quick actions, Control Center,
        // Siri), the assistant. «Подробнее» opens the form once the sheet
        // is gone (two sheets can't be up at once).
        .sheet(item: $quickEntry.presented, onDismiss: {
            if let prefill = quickEntry.takePendingDetails() {
                activeSheet = .transactionForm(prefill)
            } else if let transfer = quickEntry.takePendingTransfer() {
                activeSheet = .transfer(transfer)
            } else {
                presentInboxRequestIfAny()
            }
        }) { presentation in
            QuickEntrySheet(
                model: presentation.model,
                onClose: { quickEntry.presented = nil },
                onSaved: { quickEntry.didSave($0) },
                onDetails: { quickEntry.openDetails() },
                onTransfer: { quickEntry.openTransfer() }
            )
        }
        .onChange(of: QuickEntryInbox.shared.pending?.id, initial: true) { _, _ in
            presentInboxRequestIfAny()
        }
        // A request that waited for another sheet goes when it closes.
        .onChange(of: activeSheet == nil && pendingInvite == nil) { _, free in
            if free { presentInboxRequestIfAny() }
        }
        .task { achievementCenter.requestCheck(dataStore: appViewModel.dataStore) }
        // URLs arrive in ContentView (`AppViewModel.open`); widget taps and
        // invites wait in `pendingDeepLink` — also when they came in on the
        // login screen (`initial: true` consumes them on first appearance).
        .onChange(of: appViewModel.pendingDeepLink, initial: true) { _, link in
            guard let link else { return }
            appViewModel.pendingDeepLink = nil
            switch link {
            case .tab(let tab):
                withAnimation { selectedTab = tab }
                AnalyticsService.logEvent("widget_tap", params: ["target": tab.screenName.lowercased()])
            case .account(let id):
                // Home selects it in the carousel once its accounts are in.
                appViewModel.pendingHomeAccountId = id
                withAnimation { selectedTab = .home }
                AnalyticsService.logEvent("widget_tap", params: ["target": "account"])
            case .accountInvite(let code):
                pendingInvite = PendingInvite(code: code, kind: .account)
            case .budgetInvite(let code):
                pendingInvite = PendingInvite(code: code, kind: .budget)
            case .screen(let screen):
                openScreen = screen
                AnalyticsService.logEvent("widget_tap", params: ["target": screen.screenName.lowercased()])
            case .authCallback:
                break  // handled by AuthManager
            }
        }
        // S2: the link opens a confirmation screen — who invites, to what,
        // with which role and what they will see. Joining needs a tap.
        .sheet(item: $pendingInvite) { invite in
            AcceptInviteView(initialCode: invite.code, kind: invite.kind)
        }
        // «Пересчёт цен» (Control Center, a quick action): over the tabs
        // once nothing else is up — a form being filled is never closed.
        .onChange(of: PriceScanInbox.shared.pending, initial: true) { _, _ in
            presentPriceScanIfAny()
        }
        .onChange(of: isPriceScanBlocked) { _, blocked in
            if !blocked { presentPriceScanIfAny() }
        }
        .fullScreenCover(isPresented: $showPriceScan, onDismiss: {
            presentInboxRequestIfAny()
        }) {
            PriceScanView()
        }
    }

    /// Another sheet is up: the price camera waits for it to close.
    private var isPriceScanBlocked: Bool {
        activeSheet != nil || pendingInvite != nil || openScreen != nil || quickEntry.presented != nil
    }

    private func presentPriceScanIfAny() {
        guard !isPriceScanBlocked, !showPriceScan, PriceScanInbox.shared.consume() else { return }
        showPriceScan = true
        AnalyticsService.logEvent("price_scan_opened", params: ["source": "link"])
    }

    // MARK: - Tabs

    private var tabView: some View {
        TabView(selection: tabSelection) {
            Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: AppTab.home) {
                HomeTabView()
                    .background(TabBarTopReader { [tabBarPlacement] in tabBarPlacement.reportTop($0, from: .home) })
            }
            Tab(AppTab.transactions.title, systemImage: AppTab.transactions.systemImage, value: AppTab.transactions) {
                TransactionsTabView()
                    .background(TabBarTopReader { [tabBarPlacement] in tabBarPlacement.reportTop($0, from: .transactions) })
            }
            Tab(AppTab.analytics.title, systemImage: AppTab.analytics.systemImage, value: AppTab.analytics) {
                AnalyticsTabView()
                    .background(TabBarTopReader { [tabBarPlacement] in tabBarPlacement.reportTop($0, from: .analytics) })
            }
            Tab(AppTab.budgets.title, systemImage: AppTab.budgets.systemImage, value: AppTab.budgets) {
                BudgetsTabView()
                    .background(TabBarTopReader { [tabBarPlacement] in tabBarPlacement.reportTop($0, from: .budgets) })
            }
        }
        .environment(\.shell, shellActions)
        .akifiTabBarMinimizeOnScroll()
        .background {
            TabBarMinimizeObserver { [tabBarPlacement] state in tabBarPlacement.minimize = state }
                .frame(width: 0, height: 0)
        }
        .tint(Color.accent)
    }

    /// What the tabs' screens may ask of the shell (`ShellActions`).
    private var shellActions: ShellActions {
        ShellActions(
            selectTab: { tab in withAnimation { selectedTab = tab } },
            openScreen: { screen in openScreen = screen },
            openAssistant: {
                if hapticEnabled { HapticManager.medium() }
                showAssistant = true
            },
            quickEntry: {
                presentQuickEntry(QuickEntryRequest(mode: .expense, source: .addButton))
            }
        )
    }

    // MARK: - Banners

    @ViewBuilder
    private var banners: some View {
        let isOffline = !NetworkMonitor.shared.isConnected && !FinanceStorage.shared.isOnDevice
        let dataIssue = appViewModel.dataStore.issue
        let match = appViewModel.dataStore.pendingAutoMatch
        // «Записано / Удалено · Отменить» — every save and swipe-delete
        // (nil while a sheet that shows it itself is in front).
        let saved = UndoToastCenter.shared.toast(for: nil)
        // Always there (empty: no size), so the first banner's arrival
        // animates too — the animations sit on a view that stays.
        VStack(spacing: 8) {
            if isOffline {
                OfflineBanner(pendingCount: appViewModel.dataStore.offlineQueue.pendingCount)
                    .akifiTransition(from: .bottom)
            }
            if let dataIssue {
                DataIssueBanner(
                    issue: dataIssue,
                    onRetry: {
                        let dataStore = appViewModel.dataStore
                        switch dataIssue.kind {
                        case .load: return { Task { await dataStore.loadAll() } }
                        case .unsynced: return { Task { await dataStore.retryUnsyncedOperations() } }
                        case .mutation: return nil
                        }
                    }(),
                    onDismiss: { appViewModel.dataStore.dismissIssue() }
                )
                .id(dataIssue.id)
                .akifiTransition(from: .bottom)
            }
            if let match {
                SubscriptionMatchBanner(
                    match: match,
                    onUndo: {
                        Task { await appViewModel.dataStore.undoAutoMatch() }
                    },
                    onDismiss: {
                        appViewModel.dataStore.clearPendingAutoMatch(id: match.id)
                    }
                )
                .id(match.id)
                .akifiTransition(from: .bottom)
            }
            // The undo toast lowest, next to the «+» it came from.
            // Wrapped, so the slide is the stack's (from below), not the
            // toast's own.
            if let saved {
                VStack {
                    UndoToastView(toast: saved) { UndoToastCenter.shared.undo(saved.id) }
                }
                .id(saved.id)
                .akifiTransition(from: .bottom)
            }
        }
        .akifiAnimation(.reveal, value: match)
        .akifiAnimation(.reveal, value: saved)
        .akifiAnimation(.reveal, value: dataIssue)
        .akifiAnimation(.reveal, value: isOffline)
    }

    // MARK: - Actions

    private var spotlightStepKey: SpotlightStepKey {
        SpotlightStepKey(isActive: spotlightManager.isActive, index: spotlightManager.currentStepIndex)
    }

    /// Starts the onboarding tour after `delay` (no-op once completed). Not
    /// over the assistant: a first transaction added from the chat would
    /// otherwise yank the user to Home mid-conversation.
    private func startSpotlight(after delay: Duration) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            // The invitation dims the screen: it waits until the «Записано ·
            // Отменить» toast of the first entry (and any sheet) is gone —
            // it used to cover the undo a second after the save.
            while !TourIntroTiming.canPresent(
                toastVisible: UndoToastCenter.shared.current != nil,
                sheetPresented: quickEntry.presented != nil || activeSheet != nil
            ) {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
            }
            guard !showAssistant else {
                spotlightStartPending = true
                return
            }
            // A new user is asked first («Знакомство с Akifi»); the tour
            // never starts by itself any more.
            guard spotlightManager.shouldOfferIntro, !showTourIntro else { return }
            withAnimation(.spring(duration: 0.45, bounce: 0.15)) { showTourIntro = true }
        }
    }

    /// The invitation over a dimmed screen, at the bottom.
    private var tourIntro: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            TutorialIntroCard(
                onShow: { answerTourIntro(showTour: true) },
                onLater: { answerTourIntro(showTour: false) }
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        .transition(.opacity)
    }

    private func answerTourIntro(showTour: Bool) {
        HapticManager.light()
        withAnimation(.easeInOut(duration: 0.25)) { showTourIntro = false }
        Task { @MainActor in
            if showTour { try? await Task.sleep(for: .seconds(0.3)) }
            spotlightManager.answerIntro(showTour: showTour)
        }
    }

    private func handleFABAction(_ action: FABAction) {
        // The contextual account (Home carousel, pushed account screen)
        // only counts where it is a real choice — see
        // `QuickEntryCoordinator.pinnedAccountId`.
        let route = QuickEntryCoordinator.route(
            action,
            selectedTab: selectedTab,
            contextAccountId: currentAccountContext.accountId,
            accounts: appViewModel.dataStore.accounts
        )
        switch route {
        case .quickEntry(let mode, let categoryId, let accountId):
            presentQuickEntry(QuickEntryRequest(mode: mode, source: .addButton, categoryId: categoryId, accountId: accountId))
        case .transfer(let fromAccountId):
            activeSheet = .transfer(TransferFormPrefill(fromAccountId: fromAccountId))
        case .receipt:
            activeSheet = .receipt
        case .debt(let debtAction):
            activeSheet = .debt(debtAction)
        }
    }

    private func presentQuickEntry(_ request: QuickEntryRequest) {
        quickEntry.present(request, dataStore: appViewModel.dataStore, currencyManager: appViewModel.currencyManager)
    }

    /// Takes the waiting `QuickEntryInbox` request (Siri, a link, a Home
    /// screen quick action, Control Center) unless another sheet is up.
    private func presentInboxRequestIfAny() {
        let otherSheet = activeSheet != nil || pendingInvite != nil || showPriceScan
        guard let request = quickEntry.takeInboxRequest(from: QuickEntryInbox.shared, otherSheetPresented: otherSheet) else { return }
        presentQuickEntry(request)
    }

    private func handleNavigationTarget(_ target: NavigationTarget) {
        switch AssistantRoute(target) {
        case .selectTab(let tab):
            selectedTab = tab
        case .openScreen(let screen):
            openScreen = screen
        case .addExpense:
            presentQuickEntry(QuickEntryRequest(mode: .expense, source: .assistant))
        case .addIncome:
            presentQuickEntry(QuickEntryRequest(mode: .income, source: .assistant))
        }
    }

    private func checkStreakMilestone() {
        let streak = StreakTracker.state(dataStore: appViewModel.dataStore).days
        guard streak > 0 else { return }
        if let milestone = StreakTracker.detectNewMilestone(currentStreak: streak) {
            achievementCenter.enqueue(.streak(days: milestone))
            AnalyticsService.logEvent(
                "streak_milestone_reached",
                params: ["days": milestone]
            )
        }
    }

}

/// `task(id:)` key of the spotlight anchor check.
private struct SpotlightStepKey: Equatable {
    let isActive: Bool
    let index: Int
}

/// Reports where the tab bar begins, in global coordinates: a reader laid
/// out in a tab's safe area ends exactly at the top of the tab bar (bar and
/// home indicator are the bottom inset). Measured on iOS 26.5: frame
/// maxY 791 on an 874 pt screen with an 83 pt tab bar region.
///
/// Use `frame.maxY` alone — the proxy's `safeAreaInsets` still report the
/// bar although the frame already excludes it. The keyboard is ignored: the
/// «+» hides while it is up and must come back to the same place.
/// The «+» over the tabs. It follows the tab bar (`TabBarPlacement`) in a
/// view of its own: the bar minimises and comes back with nearly every
/// scroll, and only this layer runs again for it.
private struct FloatingAddButtonLayer: View {
    let placement: TabBarPlacement
    let selectedTab: AppTab
    let isKeyboardVisible: Bool
    /// The object, read here: only this layer runs when it changes.
    let accountContext: CurrentAccountContext
    let onAction: (FABAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { root in
            FABView(
                bottomInset: placement.addButtonBottomInset(selectedTab: selectedTab, screenMaxY: root.frame(in: .global).maxY),
                trailingInset: AkifiChrome.floatingButtonTrailingInset,
                isButtonVisible: AppTab.showsAddButton(on: selectedTab, keyboardVisible: isKeyboardVisible)
                    && !(selectedTab == .home && accountContext.isArrangingAccounts),
                onAction: onAction
            )
            .animation(reduceMotion ? nil : TabBarPlacement.followAnimation, value: placement.minimize)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

/// The banner stack, just above the «+» (or the keyboard) — moving with
/// it, in a view of its own like `FloatingAddButtonLayer`.
private struct FloatingBannerLayer<Content: View>: View {
    let placement: TabBarPlacement
    let selectedTab: AppTab
    let isKeyboardVisible: Bool
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { root in
            content
                .padding(.bottom, AkifiChrome.bannerBottomInset(
                    buttonBottomInset: isKeyboardVisible
                        ? nil
                        : placement.addButtonBottomInset(selectedTab: selectedTab, screenMaxY: root.frame(in: .global).maxY),
                    buttonSize: FABView.mainButtonSize
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .animation(reduceMotion ? nil : TabBarPlacement.followAnimation, value: placement.minimize)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

private struct TabBarTopReader: View {
    let onChange: (CGFloat) -> Void

    var body: some View {
        GeometryReader { geo in
            let top = geo.frame(in: .global).maxY
            Color.clear
                .onAppear { onChange(top) }
                .onChange(of: top) { _, newTop in onChange(newTop) }
        }
        .ignoresSafeArea(.keyboard)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Offline banner

/// Glass capsule shown while the device is offline, with the number of
/// writes waiting to sync.
struct OfflineBanner: View {
    let pendingCount: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            Text(
                pendingCount > 0
                    ? String(format: String(localized: "status.offline.pending"), pendingCount)
                    : String(localized: "status.offline")
            )
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
        }
        .akifiGlassBanner()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Data issue banner (Y7)

/// Small top banner for `DataStore.issue`: a refresh that only partly
/// succeeded (cached values are showing) or a user action that failed.
/// Auto-dismisses; a load problem offers "Повторить".
struct DataIssueBanner: View {
    let issue: DataStore.Issue
    let onRetry: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: issue.kind == .load ? "exclamationmark.arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.warning)
                .accessibilityHidden(true)
            Text(issue.message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onRetry {
                Button(String(localized: "sync.error.retry")) {
                    onRetry()
                    onDismiss()
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderless)
            }
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "common.close"))
        }
        // The 44 pt close button sets the height and the trailing spacing.
        .akifiGlassBanner(contentInsets: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 4))
        .accessibilityElement(children: .combine)
        .task(id: issue.id) {
            // Refused writes stay until the user acts on them (Y6).
            guard issue.kind != .unsynced else { return }
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}

/// Zero-size observer of the transaction count, so `MainTabView.body`
/// itself doesn't depend on `transactions`.
private struct TransactionCountObserver: View {
    @Environment(AppViewModel.self) private var appViewModel
    let onChange: (Int) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: appViewModel.dataStore.transactions.count) { _, newCount in
                onChange(newCount)
            }
            // A «день без трат» mark counts like an entry (1.6.5).
            .onChange(of: NoSpendDaysStore.shared.days) { _, _ in
                onChange(appViewModel.dataStore.transactions.count)
            }
    }
}
