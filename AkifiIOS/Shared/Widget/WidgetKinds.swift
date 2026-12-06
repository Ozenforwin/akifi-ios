import Foundation

/// Widget kind identifiers — shared so the app reloads exactly the widgets
/// whose data changed (`SharedSnapshotWriter`). Never rename one: a kind is
/// how iOS finds the widgets a user already placed.
enum AkifiWidgetKind {
    static let balance = "ru.akifi.widget.balance"
    static let dailyLimit = "ru.akifi.widget.dailyLimit"
    static let streak = "ru.akifi.widget.streak"
    static let daySummary = "ru.akifi.widget.daySummary"
    /// «Счёт» — one account, configurable (1.6.0).
    static let account = "ru.akifi.widget.account"
    /// «Быстрая запись» — quick-entry buttons and «Повторить» (1.6.0).
    static let quickAdd = "ru.akifi.widget.quickAdd"
    /// «Все счета» — every account with its balance (1.6.0).
    static let accounts = "ru.akifi.widget.accounts"

    /// «Сегодня» — Аки, the day's limit and quick entry (1.6.1).
    static let today = "ru.akifi.widget.today"

    /// «Новый год» — the countdown with Аки in a Santa hat (2026-12).
    /// Reads only the date: no reload on data changes.
    static let newYear = "ru.akifi.widget.newYear"

    /// The widgets Аки lives on: his mood reads the limit, the streak, the
    /// day and the hidden balances together, so they reload together.
    static let aki: Set<String> = [balance, dailyLimit, streak, daySummary, today]

    static let all: Set<String> = [balance, dailyLimit, streak, daySummary, account, quickAdd, accounts, today]
}
