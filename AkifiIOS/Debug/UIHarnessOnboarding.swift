#if DEBUG
import SwiftUI

/// DEBUG-only first-run states for the screenshot harness (UX audit S1):
/// every onboarding step, and Home before there is data.
///
/// Onboarding: `-AkifiUIHarnessSweep <screen>` with one of
/// `onboarding` (Аки's greeting), `onboardingWaiting` (the gate waiting for
/// the first load), `onboardingCurrency`, `onboardingStorage`, `onboardingAccount` (the form,
/// typed), `onboardingAccountTyping` (keyboard up on the balance),
/// `onboardingAccountCreated`, `onboardingExpense` (empty line),
/// `onboardingExpenseTyping` (keyboard up), `onboardingExpenseTyped`
/// («кофе 300», «Кафе» picked), `onboardingCelebrate` (saved: the balance
/// ticked down, confetti). A new user's store: no operations,
/// the Russian quick-entry categories, offline writes replaced by a local
/// insert.
///
/// Home: `-AkifiUIHarnessHome <state>` over the normal fixture —
/// `noTransactions` (accounts, no operations: the real cards, the demo
/// below), `empty` (no accounts, no operations: the demo), `loading` (the
/// first load still running: placeholders).
enum UIHarnessFirstRun {
    enum HomeState: String {
        case noTransactions, empty, loading
    }

    static var homeState: HomeState? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-AkifiUIHarnessHome"), index + 1 < arguments.count else { return nil }
        return HomeState(rawValue: arguments[index + 1])
    }

    /// Called once on the fixture app: it counts as loaded (no session
    /// ever finishes a load here), then the Home state, if asked for.
    @MainActor
    static func prepare(_ app: AppViewModel) {
        app.markInitialLoadCompleteForHarness()
        let store = app.dataStore
        switch homeState {
        case .noTransactions:
            store.transactions = []
            store.rebuildCaches()
        case .empty:
            store.allAccounts = []
            store.transactions = []
            store.rebuildCaches()
        case .loading:
            store.allAccounts = []
            store.transactions = []
            store.rebuildCaches()
            app.markInitialLoadCompleteForHarness(false)
        case nil:
            break
        }
    }

    // MARK: - Onboarding

    static let account = Account(
        id: "harness-onb-acc", userId: "demo", name: "Тинькофф", icon: "💳", color: "#60A5FA",
        initialBalance: 25_000_00, isPrimary: true, currency: "rub", cardTint: OnboardingAccountDraft.cardTint
    )

    /// The step and fixture state for an onboarding sweep screen.
    @MainActor
    static func onboardingSetup(_ screen: UIHarnessSweepScreen, store: DataStore) -> OnboardingHarnessSetup? {
        var typed = OnboardingAccountDraft()
        typed.name = "Тинькофф"
        typed.balanceText = "25000"
        typed.kind = .card
        typed.colorHex = OnboardingAccountDraft.colors[0]

        switch screen {
        case .onboardingCurrency:
            return OnboardingHarnessSetup(step: .currency)
        case .onboardingStorage:
            return OnboardingHarnessSetup(step: .storage)
        case .onboardingAccount:
            return OnboardingHarnessSetup(step: .account, draft: typed)
        case .onboardingAccountTyping:
            return OnboardingHarnessSetup(step: .account, draft: typed, focusesField: true)
        case .onboardingAccountCreated:
            return OnboardingHarnessSetup(step: .account, draft: typed, createdAccount: account)
        case .onboardingExpense:
            return OnboardingHarnessSetup(step: .firstExpense, createdAccount: account, submit: submit(store))
        case .onboardingExpenseTyping:
            return OnboardingHarnessSetup(step: .firstExpense, createdAccount: account, phrase: "кофе 300", focusesField: true, submit: submit(store))
        case .onboardingExpenseTyped:
            return OnboardingHarnessSetup(step: .firstExpense, createdAccount: account, phrase: "кофе 300", categoryId: "qe-cat-cafe", submit: submit(store))
        case .onboardingCelebrate:
            return OnboardingHarnessSetup(step: .firstExpense, createdAccount: account, phrase: "кофе 300", saves: true, categoryId: "qe-cat-cafe", submit: submit(store))
        default:
            return nil
        }
    }

    /// A new user's store: the created account (from the account step on),
    /// categories, no operations.
    @MainActor
    static func prepareNewUser(_ store: DataStore, withAccount: Bool) {
        store.allAccounts = withAccount ? [account] : []
        store.categories = UIHarnessQuickEntry.categories
        store.transactions = []
        store.rebuildCaches()
    }

    /// The write replaced by a local insert (the harness has no session).
    @MainActor
    private static func submit(_ store: DataStore) -> @MainActor (QuickEntryDraft) async throws -> Transaction {
        { draft in
            let kopecks = Int64(truncating: ((draft.amount ?? 0) * 100) as NSDecimalNumber)
            let raw = AppDateFormatters.localDateTime.string(from: Date())
            let tx = Transaction(
                id: "harness-onb-tx", userId: "demo", accountId: draft.accountId,
                amount: kopecks, amountNative: kopecks, currency: "RUB",
                description: draft.description, categoryId: draft.categoryId, type: .expense,
                date: String(raw.prefix(10)), rawDateTime: raw,
                merchantName: nil, merchantFuzzy: nil, transferGroupId: nil,
                status: nil, createdAt: raw, updatedAt: nil
            )
            store.transactions.insert(tx, at: 0)
            store.rebuildCaches()
            return tx
        }
    }
}

/// An onboarding sweep screen: the new-user store first, then the real
/// `OnboardingView` opened on the step.
struct UIHarnessOnboardingScreen: View {
    let screen: UIHarnessSweepScreen
    @Environment(AppViewModel.self) private var app
    @State private var setup: OnboardingHarnessSetup?
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                OnboardingView(harness: setup)
            } else {
                Color.clear
            }
        }
        .onAppear {
            guard !ready else { return }
            let withAccount = [.onboardingAccountCreated, .onboardingExpense, .onboardingExpenseTyping, .onboardingExpenseTyped, .onboardingCelebrate].contains(screen)
            UIHarnessFirstRun.prepareNewUser(app.dataStore, withAccount: withAccount)
            app.markInitialLoadCompleteForHarness(screen != .onboardingWaiting)
            setup = UIHarnessFirstRun.onboardingSetup(screen, store: app.dataStore)
            ready = true
        }
    }
}
#endif
