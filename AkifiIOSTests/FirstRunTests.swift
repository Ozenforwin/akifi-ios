import XCTest
import Supabase
@testable import AkifiIOS

/// First run (UX audit S1): the onboarding gate, Home before data, the
/// default currency, the onboarding's account draft, the tour invitation's
/// timing and the auth error details.
@MainActor
final class FirstRunTests: XCTestCase {

    // MARK: - Onboarding gate

    private func gate(
        completed: Bool = false, accounts: Bool = false, transactions: Bool = false,
        finished: Bool = true, confirmed: Bool = true, gaveUp: Bool = false
    ) -> OnboardingGate.Decision {
        OnboardingGate.decide(OnboardingGate.Input(
            completedOnDevice: completed, hasAccounts: accounts, hasTransactions: transactions,
            initialLoadFinished: finished, serverConfirmed: confirmed, gaveUpWaiting: gaveUp
        ))
    }

    func test_gate_returningUserWithServerAccounts_skipsOnboardingAndRemembers() {
        // New phone / reinstall: no flag on the device, accounts on the server.
        XCTAssertEqual(gate(accounts: true), .main(remember: true))
        XCTAssertEqual(gate(transactions: true), .main(remember: true))
    }

    func test_gate_cachedAccounts_decideBeforeTheServerAnswers() {
        XCTAssertEqual(gate(accounts: true, finished: false, confirmed: false), .main(remember: true))
    }

    func test_gate_waitsForTheFirstLoad_insteadOfFlashingOnboarding() {
        XCTAssertEqual(gate(finished: false, confirmed: false), .waitForData)
    }

    func test_gate_newUser_confirmedEmpty_getsOnboarding() {
        XCTAssertEqual(gate(), .onboarding)
    }

    func test_gate_unknown_offlineOrTimedOut_goesToTheAppWithoutRemembering() {
        XCTAssertEqual(gate(finished: true, confirmed: false), .main(remember: false))
        XCTAssertEqual(gate(finished: false, confirmed: false, gaveUp: true), .main(remember: false))
    }

    func test_gate_flagOnDevice_isAShortcut() {
        XCTAssertEqual(gate(completed: true, finished: false, confirmed: false), .main(remember: false))
    }

    func test_appViewModel_returningUser_skipsOnboardingAfterTheLoad() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "onboarding_completed")
        defer { defaults.set(saved, forKey: "onboarding_completed") }
        defaults.set(false, forKey: "onboarding_completed")

        let app = AppViewModel(dataStore: DataStore(cache: PersistenceManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("FirstRunTests-\(UUID().uuidString)"))))
        app.hasCompletedOnboarding = false
        XCTAssertEqual(app.onboardingDecision, .waitForData, "nothing loaded yet: wait, don't greet as new")

        app.dataStore.allAccounts = [Account(id: "acc", userId: "u", name: "Тинькофф", icon: "💳", color: "#60A5FA", initialBalance: 0)]
        XCTAssertEqual(app.onboardingDecision, .main(remember: true))

        app.stopWaitingForInitialLoad()
        XCTAssertTrue(app.hasCompletedOnboarding, "the gate let the returning user in")
        XCTAssertTrue(defaults.bool(forKey: "onboarding_completed"), "and remembered it on this device")
    }

    // MARK: - Home before data

    private func home(accounts: Bool, transactions: Bool, loading: Bool) -> HomeFirstRun.Input {
        HomeFirstRun.Input(hasAccounts: accounts, hasTransactions: transactions, isFirstLoadRunning: loading)
    }

    func test_home_accountFromOnboarding_showsTheRealCard_notTheDemo() {
        let input = home(accounts: true, transactions: false, loading: false)
        XCTAssertEqual(HomeFirstRun.accountSection(input), .accounts)
        XCTAssertTrue(HomeFirstRun.showsDemoBlocks(input), "the blocks below may stay demo until the first operation")
    }

    func test_home_noAccountsNoOperations_afterLoad_isTheDemo() {
        let input = home(accounts: false, transactions: false, loading: false)
        XCTAssertEqual(HomeFirstRun.accountSection(input), .demo)
        XCTAssertFalse(HomeFirstRun.showsSkeleton(input))
    }

    func test_home_firstLoadRunning_isASkeleton_neverTheDemo() {
        let input = home(accounts: false, transactions: false, loading: true)
        XCTAssertEqual(HomeFirstRun.accountSection(input), .skeleton)
        XCTAssertFalse(HomeFirstRun.showsDemoBlocks(input))
        XCTAssertTrue(HomeFirstRun.showsSkeleton(input))
    }

    func test_home_cachedAccounts_whileLoading_showTheCards() {
        let input = home(accounts: true, transactions: true, loading: true)
        XCTAssertEqual(HomeFirstRun.accountSection(input), .accounts)
        XCTAssertFalse(HomeFirstRun.showsSkeleton(input))
    }

    func test_home_operationsButNoAccounts_offersTheFirstAccount() {
        XCTAssertEqual(HomeFirstRun.accountSection(home(accounts: false, transactions: true, loading: false)), .addFirstAccount)
    }

    // MARK: - Default currency

    func test_defaultCurrency_followsTheRegion_whenTheAppKnowsIt() {
        XCTAssertEqual(DefaultCurrency.resolve(locale: Locale(identifier: "en_US")), .usd)
        XCTAssertEqual(DefaultCurrency.resolve(locale: Locale(identifier: "de_DE")), .eur)
        XCTAssertEqual(DefaultCurrency.resolve(locale: Locale(identifier: "kk_KZ")).code, "KZT")
        XCTAssertEqual(DefaultCurrency.resolve(locale: Locale(identifier: "ru_RU")), .rub)
    }

    func test_defaultCurrency_noRegion_isRoubles() {
        XCTAssertEqual(DefaultCurrency.resolve(locale: Locale(identifier: "en")), .rub)
    }

    func test_defaultCurrency_anUsedInstall_keepsRoubles() {
        // The old onboarding didn't save an untouched choice: those users see
        // roubles, an update must not switch them.
        XCTAssertEqual(DefaultCurrency.initial(completedOnboardingBefore: true, locale: Locale(identifier: "en_US")), .rub)
        XCTAssertEqual(DefaultCurrency.initial(completedOnboardingBefore: false, locale: Locale(identifier: "en_US")), .usd)
    }

    func test_onboardingCurrencyChoices_selectedFirst_noDuplicates() {
        let kzt = Currency(code: "KZT")!
        let gbp = Currency(code: "GBP")!
        XCTAssertEqual(DefaultCurrency.onboardingChoices(selected: kzt, regional: kzt, popular: [.usd, gbp, kzt]).map(\.code),
                       ["KZT", "RUB", "USD", "EUR", "GBP"])
        XCTAssertEqual(DefaultCurrency.onboardingChoices(selected: .usd, regional: .rub, popular: []).map(\.code), ["USD", "RUB", "EUR"])
        XCTAssertEqual(DefaultCurrency.onboardingChoices(selected: .rub, regional: .rub).count, 9, "a 3 × 3 grid")
    }

    // MARK: - Onboarding

    func test_onboardingSteps_threeStepsAfterTheGreeting_noNotifications() {
        XCTAssertEqual(OnboardingStep.allCases, [.greeting, .currency, .storage, .account, .firstExpense])
        XCTAssertNil(OnboardingStep.greeting.previous)
        XCTAssertFalse(OnboardingStep.greeting.showsBack)
        XCTAssertEqual(OnboardingStep.account.previous, .storage)
        XCTAssertNil(OnboardingStep.firstExpense.next)
    }

    /// «Где хранить финансы» is Beta (2026-12-14): without it the currency
    /// step leads straight to the account and back.
    func test_onboardingSteps_withoutStorage_skipItBothWays() {
        let steps = OnboardingStep.steps(offersStorage: false)
        XCTAssertEqual(steps, [.greeting, .currency, .account, .firstExpense])
        XCTAssertEqual(OnboardingStep.currency.next(in: steps), .account)
        XCTAssertEqual(OnboardingStep.account.previous(in: steps), .currency)
        XCTAssertEqual(OnboardingStep.steps(offersStorage: true), OnboardingStep.allCases)
    }

    func test_accountDraft_needsAName_balanceMayBeEmpty() {
        var draft = OnboardingAccountDraft()
        XCTAssertFalse(draft.canCreate)
        draft.name = "   "
        XCTAssertFalse(draft.canCreate, "whitespace is not a name")
        draft.name = " Тинькофф "
        XCTAssertTrue(draft.canCreate)
        XCTAssertEqual(draft.trimmedName, "Тинькофф")
        XCTAssertEqual(draft.balanceKopecks, 0)
    }

    func test_accountDraft_balance_isWholeUnitsInKopecks() {
        XCTAssertEqual(OnboardingAccountDraft.wholeUnitsKopecks("25 000"), 25_000_00)
        XCTAssertEqual(OnboardingAccountDraft.wholeUnitsKopecks("1\u{00A0}234"), 1_234_00)
        XCTAssertEqual(OnboardingAccountDraft.wholeUnitsKopecks("abc"), 0)
        XCTAssertEqual(OnboardingAccountDraft.sanitizedBalance("12a 3,4"), "1234")
        XCTAssertEqual(OnboardingAccountDraft.sanitizedBalance(String(repeating: "9", count: 20)).count, 12, "capped, never overflows")
        // What the account is created with (`initial_balance` is whole units).
        let draft = OnboardingAccountDraft(name: "Карта", balanceText: "25000")
        XCTAssertEqual(NativeBalance.initialBalance(forDesiredBalance: draft.balanceKopecks, net: 0), 25_000_00)
    }

    func test_accountDraft_kinds_areMoneyAccounts_withoutADepositRow() {
        XCTAssertEqual(OnboardingAccountDraft.Kind.card.accountType, .checking)
        XCTAssertEqual(OnboardingAccountDraft.Kind.cash.accountType, .cash)
        XCTAssertEqual(OnboardingAccountDraft.Kind.savings.accountType, .savings)
        XCTAssertTrue(OnboardingAccountDraft.Kind.allCases.allSatisfy { $0.accountType.isMoney })
        XCTAssertFalse(OnboardingAccountDraft.Kind.allCases.contains { $0.accountType == .deposit },
                       "a deposit needs its rate and term — the Deposits screen makes it")
    }

    // MARK: - Tour invitation

    func test_tourIntro_waitsForTheUndoToastAndSheets() {
        XCTAssertFalse(TourIntroTiming.canPresent(toastVisible: true, sheetPresented: false))
        XCTAssertFalse(TourIntroTiming.canPresent(toastVisible: false, sheetPresented: true))
        XCTAssertTrue(TourIntroTiming.canPresent(toastVisible: false, sheetPresented: false))
    }

    // MARK: - Auth details

    private func apiError(_ code: ErrorCode, status: Int, message: String = "x") -> AuthError {
        AuthError.api(
            message: message,
            errorCode: code,
            underlyingData: Data(),
            underlyingResponse: HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: status,
                                                httpVersion: nil, headerFields: nil)!
        )
    }

    func test_rateLimit_matchesTheStatusOrTheCode_notTheWordRate() {
        XCTAssertTrue(AuthErrorMapper.isRateLimited(apiError(ErrorCode("unknown"), status: 429)))
        XCTAssertTrue(AuthErrorMapper.isRateLimited(apiError(.overRequestRateLimit, status: 400)))
        XCTAssertTrue(AuthErrorMapper.isRateLimited(apiError(.overEmailSendRateLimit, status: 400)))
        XCTAssertFalse(AuthErrorMapper.isRateLimited(apiError(ErrorCode("unexpected_failure"), status: 500,
                                                              message: "Database error: failed to generate a separate id")))
        let unrelated = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not migrate or integrate"])
        XCTAssertFalse(AuthErrorMapper.isRateLimited(unrelated))
        XCTAssertNotEqual(AuthErrorMapper.message(for: unrelated), String(localized: "auth.error.rateLimited"))
    }

    func test_errorToast_staysLongerWithVoiceOver() {
        XCTAssertGreaterThan(ErrorToastModifier.duration(voiceOverRunning: true), ErrorToastModifier.duration(voiceOverRunning: false))
        XCTAssertGreaterThanOrEqual(ErrorToastModifier.duration(voiceOverRunning: false), .seconds(5))
    }

    func test_termsSentence_linksBothDocuments() {
        let text = AuthLinks.agreeToTerms()
        let links = text.runs.compactMap(\.link)
        XCTAssertTrue(links.contains(AuthLinks.terms))
        XCTAssertTrue(links.contains(AuthLinks.privacy))
    }

    func test_firstAccountCurrency_isTheChosenOne() {
        XCTAssertEqual(AccountStepView.firstAccountCurrency(Currency(code: "KZT")!), "kzt")
    }
}
