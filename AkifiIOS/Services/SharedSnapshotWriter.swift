import Foundation
import WidgetKit

/// Bridge between the main app's `DataStore` and the widget extension's
/// App Group snapshot.
///
/// Computes a lightweight summary (balance / daily limit / streak / today
/// income+expense+net / per-account balances / «Повторить» items) on the
/// main actor, serializes it into the shared container, and asks WidgetKit
/// to reload the widgets whose data changed.
///
/// Called from the data store's debounced `writeWidgetSnapshot()` (every
/// load and mutation, the Home eye toggle), its background flush, and
/// `BudgetMetricsStore` when server budget numbers arrive.
///
/// Widgets NEVER hit the network directly — this writer is the only path
/// from server state into the widget UI.
@MainActor
enum SharedSnapshotWriter {

    /// Build a snapshot from the current `DataStore` + `CurrencyManager`
    /// state and persist it. Silently logs on failure — a widget can always
    /// fall back to its stale value or placeholder.
    static func write(
        dataStore: DataStore,
        currencyManager: CurrencyManager
    ) {
        let snapshot = buildSnapshot(dataStore: dataStore, currencyManager: currencyManager)
        let previous = SharedSnapshotStore.load()
        do {
            try SharedSnapshotStore.save(snapshot)
            // Only the kinds whose slice moved: a budget refresh must not
            // spend the account widgets' reload budget, and an unchanged
            // write (a refresh that brought nothing new) reloads nothing.
            for kind in kindsToReload(from: previous, to: snapshot).sorted() {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        } catch {
            AppLogger.data.warning("SharedSnapshot save failed: \(error.localizedDescription)")
        }
        // Every DataStore load / mutation ends here, so this is where budget
        // metrics learn that the data moved. No-op when nothing changed;
        // when the server answers, the store writes the snapshot again.
        BudgetMetricsStore.shared.refreshIfNeeded(dataStore: dataStore)
    }

    // MARK: - Build

    /// Internal (not private) so tests can check what the widget gets.
    /// `now` and `hiddenBalanceIds` are seams for tests; production reads
    /// the clock and the Home card's eye toggles.
    /// The newest day with an entry (never after `today`), the run of
    /// consecutive days ending there, and the entry days among the last 14.
    nonisolated static func streakDays(
        _ transactions: [Transaction], today: String,
        calendar: Calendar = SharedSnapshot.dayCalendar
    ) -> (run: Int, lastDay: String?, recent: [String]) {
        let days = Set(transactions.map { String($0.date.prefix(10)) }.filter { $0 <= today })
        guard let last = days.max() else { return (0, nil, []) }
        func date(_ key: String) -> Date? {
            let p = key.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
        }
        var run = 0
        if var cursor = date(last) {
            while days.contains(SharedSnapshot.dayKey(for: cursor, calendar: calendar)) {
                run += 1
                guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = previous
            }
        }
        var recent: [String] = []
        if let end = date(today) {
            for offset in 0..<14 {
                guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { continue }
                let key = SharedSnapshot.dayKey(for: day, calendar: calendar)
                if days.contains(key) { recent.append(key) }
            }
        }
        return (max(run, 1), last, recent.sorted())
    }

    static func buildSnapshot(
        dataStore: DataStore,
        currencyManager: CurrencyManager,
        now: Date = Date(),
        hiddenBalanceIds: Set<String>? = nil,
        settings: WidgetSettings? = nil
    ) -> SharedSnapshot {
        let settings = settings ?? WidgetSettings.load()
        let dataCurrency = currencyManager.dataCurrency
        // Settings → «Виджеты» → «Валюта виджетов»: every widget amount is
        // in it (the base currency by default); «Повторить» chips and the
        // per-account widgets keep their own currencies.
        let widgetCurrency = settings.currency.flatMap { Currency(code: $0) } ?? dataCurrency
        let baseCode = widgetCurrency.code
        let symbol = widgetCurrency.symbol
        let decimals = widgetCurrency.decimals

        // Normalise FX rates to Decimal (same convention as NetWorthCalculator).
        let fxRates: [String: Decimal] = currencyManager.rates
            .mapValues { Decimal($0) }

        // ── Balance ──
        // `dataStore.balance(for:)` is already in the data (base) currency
        // (see DataStore.rebuildCaches): sum, then into the widget currency.
        var baseTotal: Int64 = 0
        for account in dataStore.accounts {
            baseTotal += dataStore.balance(for: account)
        }
        let totalBalance = NetWorthCalculator.convert(
            amount: baseTotal, from: dataCurrency.code, to: baseCode, rates: fxRates
        )

        // ── Today income / expense / net ──
        // ADR-001: amount is canonical in the account's currency (amountNative).
        // The legacy `tx.currency` label was inconsistent (TMA stored USD
        // labels on RUB values etc.) — using it for FX inflated totals by ~76×
        // on USD-accounts. Source-of-truth is the account.currency now.
        // `uniquingKeysWith`: a shared account can arrive twice (own +
        // member join); `uniqueKeysWithValues` crashed the app on that.
        // Currency lookup over every account (a write-off on a debt account is
        // real spending); the balance total above reads money accounts only.
        let accountCurrencyById: [String: String] = Dictionary(
            dataStore.allAccounts.map { ($0.id, $0.currency) },
            uniquingKeysWith: { first, _ in first }
        )
        // `now` is the parameter (tests pin the day and the month).
        let todayStr = SharedSnapshot.dayKey(for: now)
        var todayIncome: Int64 = 0
        var todayExpense: Int64 = 0
        // Settings → «Итоги»: all accounts together — a counted loan is in,
        // a transfer between them never.
        for tx in dataStore.transactions where tx.date == todayStr {
            guard let counted = dataStore.totalsRole(of: tx, scopeAccountId: nil) else { continue }
            let accountCcy = tx.accountId.flatMap { accountCurrencyById[$0] }?.uppercased() ?? dataCurrency.code
            let converted = NetWorthCalculator.convert(
                amount: tx.amountNative,
                from: accountCcy,
                to: baseCode,
                rates: fxRates
            )
            // A legacy one-row transfer carries its direction in the sign.
            let normalized = tx.isTransfer ? abs(converted) : converted
            switch counted.direction {
            case .income: todayIncome += normalized
            case .expense: todayExpense += normalized
            }
        }
        let todayNet = todayIncome - todayExpense

        // ── Daily norm (Settings → «Виджеты») ──
        // `DailyNorm`: an overall monthly budget, a picked budget, the usual
        // daily spend or a monthly amount — budgets with the same metrics
        // the Budgets tab shows (server numbers when available), compared
        // and converted in one currency (M6); «spent today» with the card's
        // own matching rules (B8).
        let norm = DailyNorm.resolve(normInput(
            dataStore: dataStore, settings: settings, currency: baseCode,
            fallbackCurrency: dataCurrency.code, now: now
        ))
        var dailyLimit: Int64? = nil
        var dailySpentToday: Int64 = 0
        switch norm.state {
        case .normal(let limit, let spent):
            dailyLimit = limit
            dailySpentToday = spent
        case .exhausted:
            dailyLimit = 0
        case .notSet:
            break
        }
        let dailyLimitName = norm.info.budgetName
        let dailyLimitUtilization = norm.utilization
        let dailyLimitLeftover = norm.leftover
        let dailyLimitPeriodEnd = norm.info.periodEnd

        // ── Streak ──
        let streak = StreakTracker.currentStreak(from: dataStore.transactions)
        let nextMilestone = StreakTracker.milestones.first(where: { $0 > streak })
            ?? (StreakTracker.milestones.last ?? 365)

        var snapshot = SharedSnapshot(
            schemaVersion: SharedSnapshot.currentSchemaVersion,
            lastUpdated: now,
            baseCurrency: baseCode,
            baseCurrencySymbol: symbol,
            baseCurrencyDecimals: decimals,
            totalBalance: totalBalance,
            accountCount: dataStore.accounts.count,
            dailyLimit: dailyLimit,
            dailyLimitBudgetName: dailyLimitName,
            dailySpentToday: dailySpentToday,
            dailyLimitUtilization: dailyLimitUtilization,
            currentStreak: streak,
            nextMilestone: nextMilestone,
            todayIncome: todayIncome,
            todayExpense: todayExpense,
            todayNet: todayNet,
            netWorth: nil  // reserved for future widget
        )
        // The streak by day (1.6.1): the newest day with an entry and the
        // run ending there — the widgets derive «alive / burns tonight /
        // broke yesterday» from them on any later date.
        let streakDays = Self.streakDays(dataStore.transactions, today: todayStr)
        snapshot.streakRun = streakDays.run
        snapshot.streakLastDay = streakDays.lastDay
        snapshot.bestStreak = max(StreakTracker.maxStreakReached(), streakDays.run)
        snapshot.recentEntryDays = streakDays.recent

        // Y11: the widget zeroes "today" and re-spreads the allowance when
        // it renders on a later day than this one.
        snapshot.dayKey = todayStr
        snapshot.dailyLimitLeftover = dailyLimitLeftover
        snapshot.dailyLimitPeriodEnd = dailyLimitPeriodEnd
        // How the norm was made: a later day (a new month too) recomputes
        // it in the widget instead of keeping a stale 0.
        snapshot.dailyNorm = norm.info
        snapshot.hidesLockScreenAmounts = settings.hideAmountsOnLockScreen

        // ── «Счёт» widget (v2) ──
        let monthKey = DataStore.monthKey(for: now, calendar: SharedSnapshot.dayCalendar)
        snapshot.monthKey = monthKey
        snapshot.accounts = accountItems(
            dataStore: dataStore,
            monthKey: monthKey,
            hiddenIds: hiddenBalanceIds ?? HiddenBalances.ids()
        )
        // ── «Быстрая запись» widget (v2) ──
        snapshot.repeatItems = repeatItems(dataStore: dataStore, currencyManager: currencyManager, now: now)
        return snapshot
    }

    // MARK: - Accounts

    /// One item per MONEY account (`dataStore.accounts`: a «Долги» account
    /// is a person, not money — contract §A7), in the carousel's order, a
    /// duplicate id (a shared account delivered twice) once. Amounts stay in
    /// the account's own currency (ADR-001): the balance is the app's
    /// `nativeBalance(for:)`, the month flow the native twin of the
    /// carousel's month chips.
    static func accountItems(
        dataStore: DataStore,
        monthKey: String,
        hiddenIds: Set<String>
    ) -> [SharedSnapshot.AccountItem] {
        let flows = NativeBalance.monthFlows(monthKey: monthKey, transactions: dataStore.transactions) {
            dataStore.totalsRole(of: $0, scopeAccountId: $0.accountId)
        }
        let userId = dataStore.profile?.id
        var seen: Set<String> = []
        var items: [SharedSnapshot.AccountItem] = []
        for account in dataStore.accounts where seen.insert(account.id).inserted {
            let code = account.currency.uppercased()
            let currency = Currency(code: code) ?? Currency(unchecked: code)
            let flow = flows[account.id]
            items.append(SharedSnapshot.AccountItem(
                id: account.id,
                name: account.name,
                icon: account.icon,
                colorHex: account.color,
                currencyCode: currency.code,
                currencySymbol: currency.symbol,
                currencyDecimals: currency.decimals,
                balance: dataStore.nativeBalance(for: account),
                monthIncome: flow?.income ?? 0,
                monthExpense: flow?.expense ?? 0,
                isPrimary: account.isPrimary,
                isShared: AccountSharingIndex.isShared(account, dataStore: dataStore, currentUserId: userId),
                isBalanceHidden: hiddenIds.contains(account.id)
            ))
        }
        return items
    }

    // MARK: - «Повторить»

    /// How many «Повторить» items the medium widget shows.
    static let repeatItemLimit = 3
    /// Newest income / expense rows the ranking looks at (the user's and,
    /// on shared accounts, the partners' — like the sheet). The ranking
    /// weighs rows by recency and only offers habits from the last
    /// `QuickEntryPredictor.repeatRecentDays`, so a window gives the same
    /// answer as the whole history while keeping a snapshot write cheap
    /// with years of rows (the text keys are built per row).
    static let repeatHistoryWindow = 600

    /// The top `repeatItemLimit` candidates of the quick-entry sheet's
    /// «Повторить» strip, as display data + the link that opens the sheet
    /// prefilled with each (the sheet saves, the widget never does).
    static func repeatItems(dataStore: DataStore, currencyManager: CurrencyManager, now: Date = Date()) -> [SharedSnapshot.RepeatItem] {
        let userId = dataStore.profile?.id
        let rows = dataStore.transactions
            .filter { !$0.isTransfer && ($0.type == .expense || $0.type == .income) }
            .sorted { a, b in
                let da = String(a.rawDateTime.prefix(19)), db = String(b.rawDateTime.prefix(19))
                if da != db { return da > db }
                return (a.createdAt ?? "") > (b.createdAt ?? "")
            }
            .prefix(repeatHistoryWindow)
        let context = QuickEntryContext(
            accounts: dataStore.accounts,
            categories: dataStore.categories,
            displayCategories: dataStore.displayCategories,
            transactions: Array(rows),
            currentUserId: userId,
            fallbackCurrency: currencyManager.dataCurrency.code
        )
        return QuickEntryPredictor.repeatCandidates(context: context, type: nil, limit: repeatItemLimit, now: now)
            .map { repeatItem($0, context: context) }
    }

    static func repeatItem(_ item: QuickEntryRepeatItem, context: QuickEntryContext) -> SharedSnapshot.RepeatItem {
        let category = context.displayCategory(item.categoryId)
        let description = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String = {
            if !description.isEmpty { return description }
            if let category { return category.name }
            return item.type == .income ? String(localized: "common.income") : String(localized: "common.expense")
        }()
        let isForeign = item.isForeign
        let link = QuickEntryLaunchLink(
            mode: item.type == .income ? .income : .expense,
            source: .widget,
            amount: item.amount,
            currency: isForeign ? item.currencyCode : nil,
            categoryId: item.categoryId,
            accountId: item.accountId,
            note: description.isEmpty ? nil : description
        )
        let currency = Currency(code: item.currencyCode) ?? Currency(unchecked: item.currencyCode)
        return SharedSnapshot.RepeatItem(
            id: item.id,
            isIncome: item.type == .income,
            title: title,
            icon: category?.icon,
            amountText: TransactionFormView.formatRawAmount(item.amount, currency: currency),
            accountName: context.account(item.accountId)?.name,
            url: link.url.absoluteString
        )
    }

    // MARK: - Reloads

    /// The widget kinds whose slice of the snapshot differs between `old`
    /// (what the widgets last read) and `new`. No previous snapshot or a
    /// layout change → every kind. `lastUpdated` alone never reloads.
    nonisolated static func kindsToReload(from old: SharedSnapshot?, to new: SharedSnapshot) -> Set<String> {
        guard let old, old.schemaVersion == new.schemaVersion else { return AkifiWidgetKind.all }
        var kinds: Set<String> = []
        let currencyChanged = old.baseCurrency != new.baseCurrency
            || old.baseCurrencySymbol != new.baseCurrencySymbol
            || old.baseCurrencyDecimals != new.baseCurrencyDecimals
        if currencyChanged || old.totalBalance != new.totalBalance || old.accountCount != new.accountCount {
            kinds.insert(AkifiWidgetKind.balance)
        }
        if currencyChanged || old.dailyLimit != new.dailyLimit || old.dailyLimitBudgetName != new.dailyLimitBudgetName
            || old.dailySpentToday != new.dailySpentToday || old.dailyLimitUtilization != new.dailyLimitUtilization
            || old.dailyLimitLeftover != new.dailyLimitLeftover || old.dailyLimitPeriodEnd != new.dailyLimitPeriodEnd
            || old.dayKey != new.dayKey || old.dailyNorm != new.dailyNorm
            || old.hidesLockScreenAmounts != new.hidesLockScreenAmounts {
            kinds.insert(AkifiWidgetKind.dailyLimit)
        }
        if old.currentStreak != new.currentStreak || old.nextMilestone != new.nextMilestone {
            kinds.insert(AkifiWidgetKind.streak)
        }
        if currencyChanged || old.todayIncome != new.todayIncome || old.todayExpense != new.todayExpense
            || old.todayNet != new.todayNet || old.dayKey != new.dayKey {
            kinds.insert(AkifiWidgetKind.daySummary)
        }
        if old.accounts != new.accounts || old.monthKey != new.monthKey {
            kinds.insert(AkifiWidgetKind.account)
        }
        if old.repeatItems != new.repeatItems {
            kinds.insert(AkifiWidgetKind.quickAdd)
        }
        // «Все счета» lists balances and the base-currency total; the month
        // in / out it doesn't show never reloads it.
        if currencyChanged || old.totalBalance != new.totalBalance
            || listedAccounts(old.accounts) != listedAccounts(new.accounts) {
            kinds.insert(AkifiWidgetKind.accounts)
        }
        // Аки (1.6.1): his mood on every one of his widgets reads the limit,
        // the streak, the day and the hidden balances together — a change
        // in any of them reloads them all («Сегодня» also shows «Повторить»).
        let hidden: ([SharedSnapshot.AccountItem]?) -> [Bool]? = { $0?.map(\.isBalanceHidden) }
        if !kinds.isDisjoint(with: AkifiWidgetKind.aki)
            || old.streakRun != new.streakRun || old.streakLastDay != new.streakLastDay
            || old.bestStreak != new.bestStreak || old.recentEntryDays != new.recentEntryDays
            || hidden(old.accounts) != hidden(new.accounts) || old.repeatItems != new.repeatItems {
            kinds.formUnion(AkifiWidgetKind.aki)
        }
        return kinds
    }

    /// The accounts as «Все счета» shows them: everything but the month
    /// flow (a field added to `AccountItem` later counts by default).
    nonisolated private static func listedAccounts(_ accounts: [SharedSnapshot.AccountItem]?) -> [SharedSnapshot.AccountItem]? {
        accounts?.map { item in
            var item = item
            item.monthIncome = 0
            item.monthExpense = 0
            return item
        }
    }

    // MARK: - Daily norm input

    /// What `DailyNorm` needs from the store: the active budgets with their
    /// resolved metrics, and the counted expenses of the last
    /// `DailyNorm.averageWindowDays` (+ a margin) — transfers never,
    /// loans / repayments as Settings → «Итоги» says.
    static func normInput(
        dataStore: DataStore,
        settings: WidgetSettings,
        currency: String,
        fallbackCurrency: String,
        now: Date
    ) -> DailyNorm.Input {
        // Every account's currency: a write-off on a debt account is real
        // spending (the same lookup as today's totals above).
        let accountCurrencyById: [String: String] = Dictionary(
            dataStore.allAccounts.map { ($0.id, $0.currency) },
            uniquingKeysWith: { first, _ in first }
        )
        let resolved = BudgetMetricsStore.shared.resolved(for: dataStore, now: now)
        let budgets = dataStore.budgets.filter(\.isActive).compactMap { budget in
            resolved[budget.id].map { DailyNorm.BudgetInput(budget: budget, metrics: $0.metrics, spentToday: $0.spentToday) }
        }
        let calendar = SharedSnapshot.dayCalendar
        let earliest = calendar.date(byAdding: .day, value: -(DailyNorm.averageWindowDays + 2), to: now) ?? now
        let fromKey = SharedSnapshot.dayKey(for: earliest, calendar: calendar)
        var expenses: [DailyNorm.Expense] = []
        for tx in dataStore.transactions where !tx.isTransfer && tx.date >= fromKey {
            guard let role = dataStore.totalsRole(of: tx, scopeAccountId: nil),
                  role.direction == .expense, role.source != .transfer else { continue }
            expenses.append(DailyNorm.Expense(
                day: String(tx.date.prefix(10)),
                accountId: tx.accountId,
                amount: abs(tx.amountNative),
                currency: tx.accountId.flatMap { accountCurrencyById[$0] }?.uppercased() ?? fallbackCurrency
            ))
        }
        return DailyNorm.Input(
            source: settings.norm,
            currency: currency,
            accountIds: settings.accountFilter,
            budgets: budgets,
            expenses: expenses,
            currencyContext: dataStore.currencyContext,
            now: now,
            calendar: calendar
        )
    }
}
