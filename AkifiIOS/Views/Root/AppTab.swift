import Foundation
import Observation

// MARK: - App Tab

/// Top-level destinations of the signed-in UI — the `TabView` selection.
///
/// The bar: Главная · Операции · Аналитика · Бюджеты. The assistant left
/// it on 2026-12-01 (rarely used): it is a sheet opened from Home's top
/// bar; `assistant` stays for its screen name and folds back to Home as a
/// selection (`resolvedForTabBar`).
/// `journal` is not in the bar: the Journal is a row in «Бета-функции», and
/// a push or the assistant opens it as an `AppScreen` (UX audit 2026-11-29).
/// The case stays so the type keeps its meaning for callers and a stray
/// selection is folded back into the bar by `resolvedForTabBar`.
enum AppTab: Int, CaseIterable, Sendable {
    case home = 0
    case transactions = 1
    case analytics = 2
    case journal = 3
    case budgets = 4
    case assistant = 5

    /// Screen name sent with the screen-view analytics event.
    var screenName: String {
        switch self {
        case .home: "Home"
        case .transactions: "Transactions"
        case .analytics: "Analytics"
        case .journal: "Journal"
        case .budgets: "Budgets"
        case .assistant: "Assistant"
        }
    }

    /// Regular tabs, in bar order.
    static let barTabs: [AppTab] = [.home, .transactions, .analytics, .budgets]

    /// Every tab that has an item in the tab bar.
    static let tabBarTabs: [AppTab] = barTabs

    var isInTabBar: Bool { Self.tabBarTabs.contains(self) }

    /// The tab actually shown for a requested selection: tabs without a bar
    /// item (Journal) fall back to Home instead of leaving the `TabView` with
    /// nothing selected.
    var resolvedForTabBar: AppTab { isInTabBar ? self : .home }

    /// Localized tab title (also the VoiceOver label of the tab item).
    var title: String {
        switch self {
        case .home: String(localized: "tab.home")
        case .transactions: String(localized: "tab.transactions")
        case .analytics: String(localized: "tab.analytics")
        case .journal: String(localized: "tab.journal")
        case .budgets: String(localized: "tab.budgets")
        case .assistant: String(localized: "tab.assistant")
        }
    }

    /// SF Symbol of the tab item — outline; the system fills the selected one.
    var systemImage: String {
        switch self {
        case .home: "house"
        case .transactions: "arrow.left.arrow.right"
        case .analytics: "chart.bar"
        case .journal: "book"
        case .budgets: "wallet.bifold"
        case .assistant: "sparkles"
        }
    }

    /// Whether the floating «+» button is shown over this tab. Never while
    /// a keyboard is up (nor over the assistant, were it selected).
    static func showsAddButton(on tab: AppTab, keyboardVisible: Bool) -> Bool {
        tab != .assistant && !keyboardVisible
    }

    /// Tab named by a push notification's `tab` payload (AppDelegate).
    /// Screens without a tab («journal», «savings») are `AppScreen`s.
    init?(pushTarget: String) {
        switch pushTarget {
        case "home": self = .home
        case "transactions": self = .transactions
        case "budget", "budgets": self = .budgets
        case "analytics": self = .analytics
        default: return nil
        }
    }
}

// MARK: - Screens outside the tab bar

/// Screens a notification, a widget or the assistant opens directly. They
/// live in Settings (Journal and Savings in «Бета-функции»); opened from
/// outside they come up as a sheet over the current tab (`AppScreenSheet`),
/// so the user keeps their place.
enum AppScreen: String, Identifiable, CaseIterable, Sendable {
    /// The weekly digest (`NotificationManager.scheduleWeeklyDigest`).
    case journal
    /// The savings-milestone push (`smart-notifications`, `tab: "savings"`)
    /// and the assistant's «накопления».
    case savings
    /// Settings → «Виджеты»: a widget's «Настроить» (akifi://settings/widgets).
    case widgetSettings
    /// «Смотреть достижения» on the streak milestone widget
    /// (akifi://achievements).
    case achievements

    var id: String { rawValue }

    init?(pushTarget: String) {
        switch pushTarget {
        case "journal": self = .journal
        case "savings", "goals": self = .savings
        default: return nil
        }
    }

    /// Screen name sent with the screen-view analytics event.
    var screenName: String {
        switch self {
        case .journal: "Journal"
        case .savings: "Savings"
        case .widgetSettings: "WidgetSettings"
        case .achievements: "Achievements"
        }
    }
}

/// Where a tapped notification leads: a tab, or a screen over it.
enum PushRoute: Equatable, Sendable {
    case tab(AppTab)
    case screen(AppScreen)

    init?(pushTarget: String) {
        if let tab = AppTab(pushTarget: pushTarget) {
            self = .tab(tab)
        } else if let screen = AppScreen(pushTarget: pushTarget) {
            self = .screen(screen)
        } else {
            return nil
        }
    }
}

/// A tapped notification's route, kept until the signed-in UI takes it: a
/// tap that cold-starts the app arrives before `MainTabView` exists (a
/// `NotificationCenter` post was lost then).
@Observable @MainActor
final class PushRouteInbox {
    static let shared = PushRouteInbox()
    private(set) var pending: PushRoute?

    /// The tapped notification's `tab` payload; unknown values are ignored.
    func receive(_ target: String) {
        if let route = PushRoute(pushTarget: target) { pending = route }
    }

    /// The waiting route, once.
    func take() -> PushRoute? {
        defer { pending = nil }
        return pending
    }
}

// MARK: - Assistant navigation

/// What `MainTabView` does with a navigation request coming from the
/// assistant: switch tab, open a screen over it, or open an add form.
enum AssistantRoute: Equatable, Sendable {
    case selectTab(AppTab)
    case openScreen(AppScreen)
    case addExpense
    case addIncome

    init(_ target: NavigationTarget) {
        switch target {
        case .transactions: self = .selectTab(.transactions)
        case .budgets: self = .selectTab(.budgets)
        // The Budgets tab has no savings goals: the goals list itself.
        case .savings: self = .openScreen(.savings)
        case .journal: self = .openScreen(.journal)
        case .addExpense: self = .addExpense
        case .addIncome: self = .addIncome
        }
    }
}
