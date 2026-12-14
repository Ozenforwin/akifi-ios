#if DEBUG
import SwiftUI
import UIKit

/// DEBUG-only single screens for the screenshot harness (1.6 sweep:
/// Transactions, Subscriptions, Assistant, Auth, Onboarding). Compiled out
/// of Release. Fixture data only — no screen here triggers a network call.
///
/// `xcrun simctl launch <device> ru.akifi.app -AkifiUIHarness -AkifiUIHarnessSweep <name>`
/// (+ `-AkifiUIHarnessTab <tab>` for the tab under a sheet). With
/// `-AkifiUIHarnessCapture <dir> -AkifiUIHarnessPlan name@look,…` the app
/// steps through the plan itself and writes a window snapshot per step
/// (`UIHarnessCaptureRoot`) — no `simctl` round trip per screenshot.
enum UIHarnessSweepScreen: String, CaseIterable {
    // Auth / onboarding (signed-out roots and their sheets)
    case login, emailAuth, emailPending, forgotPassword, migration, newPassword
    case errorToast, onboarding, splash
    // The onboarding's steps (UIHarnessOnboarding.swift)
    case onboardingWaiting, onboardingCurrency, onboardingStorage, onboardingAccount, onboardingAccountTyping, onboardingAccountCreated
    case onboardingExpense, onboardingExpenseTyping, onboardingExpenseTyped, onboardingCelebrate
    // Tab roots
    case tabTransactions, tabAssistant
    // Sheets over the signed-in tabs
    case invite, inviteCode, filters, subscriptionForm, subscriptionEdit, subscriptionDetail, budgetForm, budgetEdit, budgetDetail, categoryPicker
    case transactionDetail, homeSearch, feedback
    // Assistant with a fixture conversation (and its sheets)
    case assistantChat, chatEnd, actionPreview, aiConsent
    // Operations and forms (UX audit S2a): the active-filter chips, filters
    // that match nothing, the «Удалено · Отменить» toast, the new-entry
    // forms (`transferForm`: quick entry's hand-over, 5 000 typed).
    case filterChips, filterEmpty, deleteToast, transactionForm, transferForm
    // The one-screen operation form (2026-11-30): typed in another
    // currency, and an existing row opened for editing (keypad folded).
    case transactionFormFilled, transactionFormEdit, transactionFormIncome
    // An account is required (2026-12-09): a user without accounts gets
    // «Создать счёт»; a legacy row saved «без счёта» waits for a pick.
    case transactionFormNoAccounts, transactionFormLegacyNoAccount
    // The amount typing itself, one key at a time (video checks of the
    // rolling digits).
    case amountTyping
    // «Другая дата и время…» sized to its calendar.
    case formDatePicker
    // Assistant states and AI settings (UIHarnessAssistant.swift)
    case assistantStates, assistantBudgets, assistantPending, assistantHistory, aiSettings
    // Receipt scanner (UIHarnessReceipt.swift, stream S8)
    case receiptStage2, receiptStage5, receiptResult, receiptMismatch, receiptSplit, receiptFallback
    case receiptDetails, receiptLive, receiptLiveOffline
    // «Пересчёт цен» over a drawn shelf (UIHarnessPriceScan.swift)
    case priceScan, priceScanSelected, priceScanDenied
    // «Уведомления» from the bell on Home (UIHarnessNotifications.swift)
    case notificationFeed, notificationFeedEmpty
    // Finances only on this iPhone (ADR-004)
    case financeStorage, financeConsent

    static var requested: UIHarnessSweepScreen? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-AkifiUIHarnessSweep"),
              index + 1 < arguments.count else { return nil }
        return UIHarnessSweepScreen(rawValue: arguments[index + 1])
    }

    /// The filters the Transactions tab opens with on `filterChips` /
    /// `filterEmpty`.
    static var seededTransactionFilters: TransactionFilterState? {
        guard UIHarness.isEnabled else { return nil }
        var filters = TransactionFilterState()
        switch requested {
        case .filterChips:
            filters.type = .expense
            filters.period = .month
            filters.categoryIds = ["demo-cat-3", "demo-cat-1"]
            filters.accountIds = ["demo-acc-1"]
        case .filterEmpty:
            filters.type = .income
            filters.categoryIds = ["demo-cat-3"]
        default:
            return nil
        }
        return filters
    }
}

/// Root of a harness screen.
struct UIHarnessSweepScreenView: View {
    let screen: UIHarnessSweepScreen
    @Environment(AppViewModel.self) private var app
    /// Raised a moment after the screen appears: a sheet presented while a
    /// previous one is still dismissing would be dropped.
    @State private var sheetShown = false
    @State private var toast: String? = String(localized: "auth.error.network")

    // Filter sheet bindings
    @State private var filters: TransactionFilterState = {
        var filters = TransactionFilterState()
        filters.categoryIds = ["demo-cat-3"]
        filters.type = .expense
        filters.period = .week
        return filters
    }()
    @State private var categoryId: String? = "demo-cat-1"
    @State private var feedbackReason: FeedbackReason = .wrongData
    @State private var feedbackText = ""

    /// The tab under the screen (sheets over the signed-in UI).
    private var baseTab: AppTab {
        switch screen {
        // The assistant is a sheet from Home's top bar now: Home with it.
        case .tabAssistant: .home
        default: .transactions
        }
    }

    /// `MainTabView` opened on `baseTab`.
    private var tabs: some View {
        MainTabView()
            .onAppear { app.pendingDeepLink = .tab(baseTab) }
    }

    var body: some View {
        content.task {
            try? await Task.sleep(for: .seconds(0.8))
            sheetShown = true
        }
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .tabTransactions, .tabAssistant, .filterChips, .filterEmpty:
            tabs
        case .deleteToast:
            tabs.task {
                // The toast stays up and nothing is sent: no timer.
                UndoToastCenter.shared.runsTimer = false
                try? await Task.sleep(for: .seconds(1.2))
                if let tx = app.dataStore.transactions.first(where: { $0.type == .expense && !$0.isTransfer }) {
                    UndoToastCenter.shared.deleteRow(tx, dataStore: app.dataStore, currencyManager: app.currencyManager)
                }
            }
        case .transactionForm:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(categories: app.dataStore.displayCategories, accounts: app.dataStore.accounts) {}
            }
        case .transactionFormFilled:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(
                    categories: app.dataStore.displayCategories,
                    accounts: app.dataStore.accounts,
                    prefill: TransactionFormPrefill(
                        type: .expense, amount: 500, currencyCode: "USD",
                        accountId: app.dataStore.accounts.first?.id,
                        categoryId: app.dataStore.displayCategories.first(where: { $0.type == .expense })?.id,
                        date: Date(), description: ""
                    )
                ) {}
            }
        case .amountTyping:
            UIHarnessAmountTyping()
        case .formDatePicker:
            tabs.sheet(isPresented: $sheetShown) {
                FormDatePickerSheet(date: .constant(Date()))
            }
        case .transactionFormIncome:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(
                    categories: app.dataStore.displayCategories,
                    accounts: app.dataStore.accounts,
                    prefill: TransactionFormPrefill(
                        type: .income, amount: 85_000, currencyCode: nil,
                        accountId: app.dataStore.accounts.last?.id,
                        categoryId: nil, date: Date(), description: ""
                    )
                ) {}
            }
        case .transactionFormEdit:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(
                    categories: app.dataStore.displayCategories,
                    accounts: app.dataStore.accounts,
                    editingTransaction: app.dataStore.transactions.first(where: { $0.type == .expense && !$0.isTransfer })
                ) {}
            }
        case .transactionFormNoAccounts:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(categories: app.dataStore.displayCategories, accounts: []) {}
            }
        case .transactionFormLegacyNoAccount:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFormView(
                    categories: app.dataStore.displayCategories,
                    accounts: app.dataStore.accounts,
                    editingTransaction: app.dataStore.transactions
                        .first(where: { $0.type == .expense && !$0.isTransfer })
                        .map { var tx = $0; tx.accountId = nil; return tx }
                ) {}
            }
        case .transferForm:
            tabs.sheet(isPresented: $sheetShown) {
                TransferFormView(
                    accounts: app.dataStore.accounts,
                    prefill: TransferFormPrefill(amount: 5000, fromAccountId: app.dataStore.accounts.last?.id)
                ) {}
            }
        case .onboarding, .onboardingWaiting, .onboardingCurrency, .onboardingStorage, .onboardingAccount, .onboardingAccountTyping, .onboardingAccountCreated,
             .onboardingExpense, .onboardingExpenseTyping, .onboardingExpenseTyped, .onboardingCelebrate:
            UIHarnessOnboardingScreen(screen: screen)
        case .financeStorage:
            NavigationStack { FinanceStorageView() }
        case .financeConsent:
            tabs.sheet(isPresented: $sheetShown) { FinanceConsentView(feature: .sharedAccount) {} }
        case .chatEnd:
            UIHarnessAssistantHost(prepare: { _ in })
                .task {
                    try? await Task.sleep(for: .seconds(1))
                    UIHarness.scrollVisibleList(by: 10_000)
                }
        case .login:
            LoginView()
        case .emailAuth:
            LoginView().sheet(isPresented: $sheetShown) { EmailAuthView() }
        case .emailPending:
            LoginView().sheet(isPresented: $sheetShown) { EmailPendingReplica() }
        case .forgotPassword:
            LoginView().sheet(isPresented: $sheetShown) { ForgotPasswordView() }
        case .migration:
            LoginView().sheet(isPresented: $sheetShown) { MigrationCodeView() }
        case .newPassword:
            NewPasswordView()
        case .errorToast:
            LoginView().errorToast($toast)
        case .splash:
            SplashView()
        case .invite:
            tabs.sheet(isPresented: $sheetShown) {
                AcceptInviteView(initialCode: "0123456789abcdef", kind: .budget) { _ in
                    InvitePreview(status: .pending, kind: .budget, role: "editor",
                                  inviterName: "Михаил", targetName: "Семейный бюджет",
                                  budgetHasCategoryFilter: false)
                }
            }
        case .inviteCode:
            tabs.sheet(isPresented: $sheetShown) {
                AcceptInviteView(previewLoader: { _ in nil })
            }
        case .filters:
            tabs.sheet(isPresented: $sheetShown) {
                TransactionFilterSheet(
                    accounts: app.dataStore.accounts,
                    categories: app.dataStore.displayCategories,
                    filters: $filters
                )
                .presentationDetents([.fraction(0.75), .large])
            }
        case .subscriptionForm:
            tabs.sheet(isPresented: $sheetShown) {
                SubscriptionFormView {}
            }
        case .subscriptionEdit:
            tabs.sheet(isPresented: $sheetShown) {
                if let sub = app.dataStore.subscriptions.first {
                    SubscriptionFormView(subscription: sub) {}
                }
            }
        case .budgetForm:
            tabs.task { await UIHarnessBudgetForm.stage(app.dataStore) }.sheet(isPresented: $sheetShown) {
                BudgetFormView(categories: app.dataStore.displayCategories, accounts: app.dataStore.accounts) {}
            }
        case .budgetEdit:
            tabs.task { await UIHarnessBudgetForm.stage(app.dataStore) }.sheet(isPresented: $sheetShown) {
                if let budget = app.dataStore.budgets.first {
                    BudgetFormView(categories: app.dataStore.displayCategories, accounts: app.dataStore.accounts, editingBudget: budget) {}
                }
            }
        case .budgetDetail:
            tabs.sheet(isPresented: $sheetShown) {
                // The list's first budget, or `-AkifiUIHarnessBudgetDetail
                // all|over|shared` (UIHarnessBudgetDetail.swift).
                if let item = UIHarnessBudgetDetail.item(in: app.dataStore) {
                    BudgetDetailView(budget: item.budget, resolved: item.resolved)
                        .task { await UIHarnessBudgetDetail.scrollIfRequested() }
                }
            }
        case .subscriptionDetail:
            tabs.sheet(isPresented: $sheetShown) {
                if let sub = app.dataStore.subscriptions.first {
                    SubscriptionDetailView(subscriptionId: sub.id, initial: sub)
                }
            }
        case .categoryPicker:
            tabs.sheet(isPresented: $sheetShown) {
                CategoryPickerView(
                    categories: app.dataStore.categories,
                    transactionType: .expense,
                    selectedCategoryId: $categoryId
                )
                .presentationDetents([.medium, .large])
            }
        case .transactionDetail:
            tabs.sheet(isPresented: $sheetShown) {
                if let tx = app.dataStore.transactions.first(where: { $0.type == .expense }) {
                    TransactionDetailView(transaction: tx)
                }
            }
        case .homeSearch:
            tabs.sheet(isPresented: $sheetShown) { SearchView() }
        case .feedback:
            UIHarnessAssistantHost(prepare: { _ in }).sheet(isPresented: $sheetShown) {
                FeedbackSheet(reason: $feedbackReason, customText: $feedbackText, onSubmit: {}, onCancel: {})
            }
        case .assistantChat:
            UIHarnessAssistantHost(prepare: { _ in })
        case .actionPreview:
            UIHarnessAssistantHost(prepare: { vm in
                vm.pendingAction = UIHarnessAssistantFixture.budgetAction
                vm.pendingActionPreview = ActionPreview(
                    plan: "Будет создан месячный бюджет «Кафе и рестораны» на 15 000 ₽ с уведомлением при 80 %.",
                    risk: .medium,
                    changes: ["Новый бюджет: Кафе и рестораны — 15 000 ₽ в месяц", "Уведомление при 12 000 ₽"],
                    reversible: true
                )
                vm.showActionPreview = true
            })
        case .aiConsent:
            UIHarnessAssistantHost(prepare: { vm in vm.showAIConsent = true })
        case .assistantStates:
            UIHarnessAssistantHost(prepare: { vm in UIHarnessAssistantStates.prepareStates(vm) })
        case .assistantBudgets:
            UIHarnessAssistantHost(prepare: { vm in UIHarnessAssistantStates.prepareBudgets(vm) })
        case .assistantPending:
            UIHarnessAssistantHost(prepare: { vm in UIHarnessAssistantStates.preparePending(vm) })
        case .assistantHistory:
            UIHarnessAssistantHost(prepare: { vm in vm.showConversations = true })
        case .aiSettings:
            UIHarnessAISettings()
        case .receiptStage2, .receiptStage5, .receiptResult, .receiptMismatch, .receiptSplit,
             .receiptFallback, .receiptDetails, .receiptLive, .receiptLiveOffline:
            UIHarnessReceiptScreen(screen: screen)
        case .priceScan, .priceScanSelected, .priceScanDenied:
            UIHarnessPriceScanScreen(screen: screen)
        case .notificationFeed, .notificationFeedEmpty:
            UIHarnessNotificationsScreen(empty: screen == .notificationFeedEmpty)
        }
    }
}

/// `FormAmountDisplay` typing «1», «2», «5», «0», «0», «0», then «+», «5»,
/// «0», «0» and ⌫ — one key every 0.7 s — for a video of the rolling digits.
struct UIHarnessAmountTyping: View {
    @State private var state = CalculatorState()

    var body: some View {
        VStack {
            Spacer()
            FormAmountDisplay(state: state, currency: .rub) {}
            Spacer()
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            for key in ["1", "2", "5", "0", "0", "0", "+", "5", "0", "0", "⌫", "⌫"] {
                switch key {
                case "+": state.handleOperator(.add)
                case "⌫": state.handleBackspace()
                default: state.handleDigit(key)
                }
                try? await Task.sleep(for: .seconds(0.7))
            }
        }
    }
}

// MARK: - In-app capture

/// Window snapshots taken by the app itself, step by step through a plan —
/// for when the simulator service is too busy for `simctl io screenshot`.
/// No status bar in these images (it isn't part of the app's window).
enum UIHarnessCapture {
    enum Look: String {
        case light, dark, xxxl

        var colorScheme: ColorScheme { self == .dark ? .dark : .light }
        var dynamicTypeSize: DynamicTypeSize { self == .xxxl ? .accessibility3 : .large }
    }

    struct Step {
        let screen: UIHarnessSweepScreen
        let look: Look
        var fileName: String { "\(screen.rawValue)-\(look.rawValue).png" }
    }

    private static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static var directory: URL? {
        value(after: "-AkifiUIHarnessCapture").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// `name@look,name@look,…` (look defaults to light).
    static var plan: [Step] {
        (value(after: "-AkifiUIHarnessPlan") ?? "")
            .split(separator: ",")
            .compactMap { item in
                let parts = item.split(separator: "@").map(String.init)
                guard let screen = parts.first.flatMap(UIHarnessSweepScreen.init(rawValue:)) else { return nil }
                let look = parts.count > 1 ? (Look(rawValue: parts[1]) ?? .light) : .light
                return Step(screen: screen, look: look)
            }
    }

    @MainActor
    static func captureKeyWindow(to url: URL) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: url)
    }
}

/// Steps through `UIHarnessCapture.plan`: shows a screen, waits for it to
/// settle (sheets, data), snapshots the window, clears the stage, next.
struct UIHarnessCaptureRoot: View {
    let steps: [UIHarnessCapture.Step]
    let directory: URL
    @State private var index = 0
    @State private var staging = false

    var body: some View {
        Group {
            if index >= steps.count {
                Color(.systemBackground)
                    .task {
                        try? Data("done \(steps.count)\n".utf8).write(to: directory.appendingPathComponent("capture-done.txt"))
                    }
            } else if staging {
                Color(.systemBackground)
            } else {
                let step = steps[index]
                UIHarnessSweepScreenView(screen: step.screen)
                    .id(index)
                    .preferredColorScheme(step.look.colorScheme)
                    .dynamicTypeSize(step.look.dynamicTypeSize)
                    .task(id: index) {
                        try? await Task.sleep(for: .seconds(4.5))
                        UIHarnessCapture.captureKeyWindow(to: directory.appendingPathComponent(step.fileName))
                        // An empty stage between steps lets sheets dismiss
                        // before the next screen presents its own.
                        staging = true
                        try? await Task.sleep(for: .seconds(2))
                        index += 1
                        staging = false
                    }
            }
        }
    }
}

/// `EmailAuthView` after a sign-up that waits for the emailed link (its
/// state is private, so the same chrome is rebuilt around the component).
private struct EmailPendingReplica: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                EmailConfirmationPendingView(
                    email: "anna@example.com",
                    onResend: {},
                    onChangeEmail: {},
                    onSignIn: {}
                )
                .padding(24)
            }
            .authSheetBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) {}
                }
            }
        }
    }
}

// MARK: - Assistant with a fixture conversation

/// An `AssistantView` as the sheet shows it (since 2026-12-01 it is not a
/// tab), its view model holding a fixture conversation.
private struct UIHarnessAssistantHost: View {
    @Environment(AppViewModel.self) private var app
    @State private var viewModel = AssistantViewModel()
    let prepare: @MainActor (AssistantViewModel) -> Void

    var body: some View {
        AssistantView(viewModel: viewModel, showsCloseButton: true)
        .tint(Color.accent)
        .onAppear {
            viewModel.dataStore = app.dataStore
            // Fixtures instead of the server (history, a pending answer).
            viewModel.repo = UIHarnessAssistantBackend()
            // A current conversation keeps the welcome screen from asking
            // the server for the last chat.
            viewModel.currentConversation = AiConversation(
                id: "harness-conv", userId: "demo", title: "Траты за месяц",
                source: nil, isArchived: false, createdAt: nil, updatedAt: nil
            )
            viewModel.chatMessages = UIHarnessAssistantFixture.messages
            viewModel.followUps = ["А что с транспортом?", "Сравни с прошлым годом", "Где сэкономить?"]
        }
        .task {
            // Sheets the preparation raises come after the screen settles.
            try? await Task.sleep(for: .seconds(0.8))
            prepare(viewModel)
        }
    }
}

private enum UIHarnessAssistantFixture {
    static let budgetAction = AssistantAction(
        type: .createBudgetSuggestion,
        label: "Создать бюджет «Кафе» — 15 000 ₽",
        payload: nil
    )

    static var messages: [ChatMessage] {
        var answer = ChatMessage(
            id: "m2", role: .assistant,
            content: """
            ## Траты выросли на 18 %
            Основной рост — **кафе и рестораны**: в ноябре 14 200 ₽ против обычных 10 000 ₽.

            - Чаще всего — по пятницам и субботам
            - Средний чек вырос с 820 до 1 050 ₽
            """
        )
        answer.facts = ["Кафе и рестораны: +42%", "Транспорт: без изменений"]
        answer.evidence = [
            AnomalyEvidence(type: .categorySpike, label: "Кафе и рестораны", currentValue: 14_200,
                            baselineValue: 10_000, deltaPercent: 42, txRefs: nil, heatmap: nil),
            AnomalyEvidence(type: .frequencySpike, label: "Покупки в кафе", currentValue: 13,
                            baselineValue: 8, deltaPercent: 62, txRefs: nil,
                            heatmap: (0..<7).map { HeatmapEntry(day: $0, count: [1, 1, 2, 1, 4, 3, 1][$0]) })
        ]
        answer.confidence = 0.86
        answer.recommendedActions = [
            RecommendedAction(id: "r1", label: "Показать операции", actionType: .openTransactions, payload: nil),
            RecommendedAction(id: "r2", label: "Открыть бюджеты", actionType: .openBudgetTab, payload: nil)
        ]
        answer.requestId = "req-1"
        answer.messageId = "m2"

        var proposal = ChatMessage(
            id: "m4", role: .assistant,
            content: "Могу создать бюджет на кафе, чтобы держать траты в рамках."
        )
        proposal.actions = [budgetAction]
        proposal.requestId = "req-2"
        proposal.messageId = "m4"
        proposal.feedback = 1

        return [
            ChatMessage(id: "m1", role: .user, content: "Почему в этом месяце я потратил больше?"),
            answer,
            ChatMessage(id: "m3", role: .user, content: "Что можно сделать?"),
            proposal
        ]
    }
}
#endif
