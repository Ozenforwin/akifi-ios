import Foundation

// The screens that draw straight from `DataStore` — Операции, Аналитика,
// Отчёты, Бюджеты, Подписки — before the session's first load has anything
// to show (device feedback 2026-11-29: «пока идёт прогрузка, человек видит
// старые данные»). They showed «Нет операций», zero totals and the
// new-user demo to a returning user whose data was still on its way. Pure —
// the views only apply what this decides.

enum DataStoreFirstLoad {
    /// The whole screen is a skeleton: Home's rule
    /// (`HomeFirstRun.showsSkeleton`) — the first load of the session runs
    /// and nothing at all is in memory yet. Cached accounts or operations
    /// are real data and win.
    static func showsSkeleton(isInitialLoadComplete: Bool, hasAccounts: Bool, hasTransactions: Bool) -> Bool {
        HomeFirstRun.showsSkeleton(HomeFirstRun.Input(
            hasAccounts: hasAccounts,
            hasTransactions: hasTransactions,
            isFirstLoadRunning: !isInitialLoadComplete
        ))
    }

    /// A section with items of its own (budgets, subscriptions) can't call
    /// itself empty yet: the first load runs, or the refresh behind the disk
    /// cache hasn't come back once this session. A later refresh (a pull,
    /// the reload after a save) keeps the empty state on screen —
    /// `DataStore.isLoading` alone is true then too. An offline refresh
    /// ends without the server and lets the empty state show.
    ///
    /// - Parameters:
    ///   - isInitialLoadComplete: `AppViewModel.isInitialLoadComplete`.
    ///   - isRefreshing: `DataStore.isLoading`.
    ///   - serverConfirmed: `DataStore.lastCompleteLoadAt != nil` — a
    ///     refresh of this session delivered accounts and operations.
    static func isWaitingForFirstAnswer(isInitialLoadComplete: Bool, isRefreshing: Bool, serverConfirmed: Bool) -> Bool {
        !isInitialLoadComplete || (isRefreshing && !serverConfirmed)
    }
}

extension AppViewModel {
    /// `DataStoreFirstLoad.showsSkeleton` for this session's store.
    var showsFirstLoadSkeleton: Bool {
        DataStoreFirstLoad.showsSkeleton(
            isInitialLoadComplete: isInitialLoadComplete,
            hasAccounts: !dataStore.accounts.isEmpty,
            hasTransactions: !dataStore.transactions.isEmpty
        )
    }

    /// `DataStoreFirstLoad.isWaitingForFirstAnswer` for this session's store.
    var isWaitingForFirstAnswer: Bool {
        DataStoreFirstLoad.isWaitingForFirstAnswer(
            isInitialLoadComplete: isInitialLoadComplete,
            isRefreshing: dataStore.isLoading,
            serverConfirmed: dataStore.lastCompleteLoadAt != nil
        )
    }
}
