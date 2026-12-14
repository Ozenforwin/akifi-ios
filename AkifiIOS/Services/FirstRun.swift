import Foundation

// First run (UX audit 2026-11-29, stream S1): who goes through onboarding,
// what Home shows before there is any data, and the onboarding's own small
// rules. Pure — the views and `AppViewModel` only apply what this decides.

// MARK: - Onboarding gate

/// Whether the signed-in user goes through onboarding.
///
/// The «onboarding done» flag lives in this device's UserDefaults, so a new
/// phone or a reinstall used to walk a returning user through «create your
/// first account» again — over the accounts they already have. The server's
/// data decides now; the flag is only a shortcut.
enum OnboardingGate {
    enum Decision: Equatable {
        /// Nothing to decide on yet — the first load is running. A neutral
        /// loading screen, never a flash of the onboarding.
        case waitForData
        /// A new user: the server answered with no accounts and no
        /// operations.
        case onboarding
        /// Straight into the app. `remember` = store the flag on this
        /// device (the data proved this user is not new).
        case main(remember: Bool)
    }

    struct Input: Equatable {
        /// `onboarding_completed` on this device.
        var completedOnDevice: Bool
        var hasAccounts: Bool
        var hasTransactions: Bool
        /// The first load of the session finished: the disk cache had data,
        /// or the server refresh returned (or failed).
        var initialLoadFinished: Bool
        /// A refresh delivered accounts AND operations from the server, so
        /// "empty" really means empty.
        var serverConfirmed: Bool
        /// The loading screen waited long enough (offline, slow network).
        var gaveUpWaiting = false
    }

    static func decide(_ input: Input) -> Decision {
        if input.completedOnDevice { return .main(remember: false) }
        // Cached or fresh — this user has data: a returning user.
        if input.hasAccounts || input.hasTransactions { return .main(remember: true) }
        if !input.initialLoadFinished && !input.gaveUpWaiting { return .waitForData }
        if input.serverConfirmed { return .onboarding }
        // The server couldn't be asked (offline, a failed or too slow load):
        // the app, not a form that could create a second account. Not
        // remembered — the question comes again on the next launch.
        return .main(remember: false)
    }
}

// MARK: - Home before data

/// What Home shows before the user has data. The demo used to be keyed on
/// «no operations», so the account created in onboarding hid behind blurred
/// demo cards with «Добавить счёт» — and people created a duplicate.
enum HomeFirstRun {
    enum AccountSection: Equatable {
        /// The first load after sign-in is running and nothing is in memory.
        case skeleton
        /// No accounts and no operations: the blurred demo cards.
        case demo
        /// Operations but no account (all of them deleted): the «Новый
        /// счёт» card.
        case addFirstAccount
        /// The user's own cards — also while there are no operations yet.
        case accounts
    }

    struct Input: Equatable {
        var hasAccounts: Bool
        var hasTransactions: Bool
        /// The first load of this session hasn't finished
        /// (`AppViewModel.isInitialLoadComplete == false`).
        var isFirstLoadRunning: Bool
    }

    static func accountSection(_ input: Input) -> AccountSection {
        if input.hasAccounts { return .accounts }
        if input.isFirstLoadRunning { return .skeleton }
        return input.hasTransactions ? .addFirstAccount : .demo
    }

    /// The demo blur over the month summary and the recent operations:
    /// only once the first load is done and there are still no operations.
    static func showsDemoBlocks(_ input: Input) -> Bool {
        !input.hasTransactions && !input.isFirstLoadRunning
    }

    /// Everything on Home is a redacted placeholder: the first load runs
    /// and nothing at all is in memory yet.
    static func showsSkeleton(_ input: Input) -> Bool {
        input.isFirstLoadRunning && !input.hasAccounts && !input.hasTransactions
    }
}

// MARK: - Default currency

/// The currency a new user starts with: the region's, when the app knows
/// it, else roubles (it used to be roubles for every locale).
enum DefaultCurrency {
    static func resolve(locale: Locale) -> Currency {
        guard let code = locale.currency?.identifier, let currency = Currency(code: code) else { return .rub }
        return currency
    }

    /// `CurrencyManager`'s currency when none was ever saved. An install
    /// that already went through onboarding keeps roubles — the old
    /// onboarding's «Далее» didn't save an untouched choice, so its users
    /// see roubles today and an update must not switch them to the
    /// region's currency.
    static func initial(completedOnboardingBefore: Bool, locale: Locale) -> Currency {
        completedOnboardingBefore ? .rub : resolve(locale: locale)
    }

    /// The big chips on the onboarding's currency step (a 3 × 3 grid): the
    /// chosen one first, the region's, then the popular ones, no
    /// duplicates. Anything else is behind «Другая валюта».
    static func onboardingChoices(
        selected: Currency,
        regional: Currency,
        popular: [Currency] = CurrencyCatalog.popular,
        limit: Int = 9
    ) -> [Currency] {
        var list: [Currency] = []
        for currency in [selected, regional, .rub, .usd, .eur] + popular where !list.contains(currency) {
            list.append(currency)
        }
        return Array(list.prefix(limit))
    }
}

// MARK: - Onboarding steps

/// The onboarding after sign-in: Аки says hello, then currency, where the
/// finances are kept, the first account (with its real balance) and the
/// first expense. No notification
/// step — the app asks in context (budgets, debts).
enum OnboardingStep: Int, CaseIterable, Comparable, Sendable {
    case greeting, currency, storage, account, firstExpense

    static func < (lhs: OnboardingStep, rhs: OnboardingStep) -> Bool { lhs.rawValue < rhs.rawValue }

    var next: OnboardingStep? { next(in: Self.allCases) }
    var previous: OnboardingStep? { previous(in: Self.allCases) }

    /// The steps one person goes through. «Где хранить финансы» only for
    /// `BetaAccess` until keeping finances on the iPhone leaves beta
    /// (2026-12-14): everyone else stays on the server, as before 1.6.6.
    static func steps(offersStorage: Bool) -> [OnboardingStep] {
        offersStorage ? allCases : allCases.filter { $0 != .storage }
    }

    func next(in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: self), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    func previous(in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: self), index > 0 else { return nil }
        return steps[index - 1]
    }

    /// The greeting is the first screen — nothing to go back to.
    var showsBack: Bool { self != .greeting }
}

/// The first account as the user types it — the card above the form shows
/// it live.
struct OnboardingAccountDraft: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case card, cash, savings

        var id: String { rawValue }

        /// «Накопления» is a plain savings account, not «Вклад»: a deposit
        /// needs its rate and term (the Deposits screen creates the row
        /// that holds them).
        var accountType: AccountType {
            switch self {
            case .card: .checking
            case .cash: .cash
            case .savings: .savings
            }
        }

        var icon: String {
            switch self {
            case .card: "💳"
            case .cash: "💵"
            case .savings: "💰"
            }
        }

        var titleKey: String { "onboarding.account.kind.\(rawValue)" }
    }

    /// The colours offered (a subset of the account form's palette).
    static let colors = ["#60A5FA", "#A78BFA", "#34D399", "#F472B6", "#FBBF24", "#FB923C"]
    /// The preview is a full-colour card; the account is created looking
    /// exactly like it.
    static let cardTint = 100

    var name = ""
    /// Whole units, digits only (`accounts.initial_balance` is a bigint of
    /// whole units).
    var balanceText = ""
    var kind: Kind = .card
    var colorHex = OnboardingAccountDraft.colors[0]

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// «Создать счёт» needs a name; the balance may stay empty (zero).
    var canCreate: Bool { !trimmedName.isEmpty }

    /// The typed balance in kopecks of the account currency (whole units ×
    /// 100); empty or no digits = 0.
    var balanceKopecks: Int64 {
        Self.wholeUnitsKopecks(balanceText)
    }

    /// Digits of `text` as whole units → kopecks. Spaces, separators and
    /// anything that isn't a digit are ignored; absurdly long input is
    /// capped instead of overflowing.
    static func wholeUnitsKopecks(_ text: String) -> Int64 {
        let digits = text.filter(\.isASCIIDigitCharacter).prefix(12)
        guard let units = Int64(digits) else { return 0 }
        return units * 100
    }

    /// What the field keeps: digits only, at most 12.
    static func sanitizedBalance(_ text: String) -> String {
        String(text.filter(\.isASCIIDigitCharacter).prefix(12))
    }

    var accountType: AccountType { kind.accountType }
    var icon: String { kind.icon }
}

private extension Character {
    var isASCIIDigitCharacter: Bool { isASCII && isNumber }
}

// MARK: - Tour invitation

/// When «Знакомство с Akifi» may open over the app.
enum TourIntroTiming {
    /// It dims the screen, so never over the «Записано · Отменить» toast
    /// (its undo would be out of reach) or an open sheet — it waits until
    /// they are gone.
    static func canPresent(toastVisible: Bool, sheetPresented: Bool) -> Bool {
        !toastVisible && !sheetPresented
    }
}
