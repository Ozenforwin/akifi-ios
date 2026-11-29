import Foundation

/// Period presets of the Transactions filter; `custom` is the from–to
/// calendar range.
enum TransactionFilterPeriod: CaseIterable, Hashable, Sendable {
    case all, today, week, month, custom

    var label: String {
        switch self {
        case .all: String(localized: "common.all")
        case .today: String(localized: "filter.today")
        case .week: String(localized: "filter.week")
        case .month: String(localized: "filter.month")
        case .custom: String(localized: "period.customRange")
        }
    }

    /// The `dateFrom` / `dateTo` the period applies (`nil` = open end).
    /// Presets end now; `custom` takes the calendar pickers' values.
    func dateRange(
        now: Date = Date(),
        calendar: Calendar = .current,
        customFrom: Date,
        customTo: Date
    ) -> (from: Date?, to: Date?) {
        switch self {
        case .all: (nil, nil)
        case .today: (calendar.startOfDay(for: now), now)
        case .week: (calendar.date(byAdding: .day, value: -7, to: now), now)
        case .month: (calendar.date(byAdding: .month, value: -1, to: now), now)
        case .custom: (customFrom, customTo)
        }
    }
}

/// Everything the Transactions filter sets — applied live: the list reads
/// it on every change, the sheet has one «Готово». The period is kept as
/// the preset itself, not as dates: «Неделя» reopens as «Неделя» (it used to
/// come back as «custom») and always means the last seven days.
struct TransactionFilterState: Equatable {
    var type: TransactionTypeFilter = .all
    var period: TransactionFilterPeriod = .all
    /// The calendar range of `.custom` (kept while another preset is on).
    var customFrom: Date
    var customTo: Date
    var accountIds: Set<String> = []
    var categoryIds: Set<String> = []

    init(now: Date = Date(), calendar: Calendar = .current) {
        customTo = now
        customFrom = calendar.date(byAdding: .month, value: -1, to: now) ?? now
    }

    var isActive: Bool {
        type != .all || period != .all || !accountIds.isEmpty || !categoryIds.isEmpty
    }

    /// The dates the list keeps (`nil` = open end).
    func dateRange(now: Date = Date(), calendar: Calendar = .current) -> (from: Date?, to: Date?) {
        period.dateRange(now: now, calendar: calendar, customFrom: customFrom, customTo: customTo)
    }

    /// One active filter, as a removable chip above the list.
    enum Chip: Hashable, Identifiable {
        case type(TransactionTypeFilter)
        case period(TransactionFilterPeriod)
        case account(String)
        case category(String)

        var id: Self { self }
    }

    /// The active filters in the sheet's order — type, period, categories,
    /// accounts — categories and accounts in the order of their lists
    /// (`categoryOrder` / `accountOrder`); a selected id missing from its
    /// list (deleted meanwhile) still gets a chip at the end, so it can be
    /// removed.
    func chips(categoryOrder: [String], accountOrder: [String]) -> [Chip] {
        var chips: [Chip] = []
        if type != .all { chips.append(.type(type)) }
        if period != .all { chips.append(.period(period)) }
        chips += Self.ordered(categoryIds, by: categoryOrder).map(Chip.category)
        chips += Self.ordered(accountIds, by: accountOrder).map(Chip.account)
        return chips
    }

    mutating func remove(_ chip: Chip) {
        switch chip {
        case .type: type = .all
        case .period: period = .all
        case .account(let id): accountIds.remove(id)
        case .category(let id): categoryIds.remove(id)
        }
    }

    /// Every filter off; the custom range is kept for the next time.
    mutating func reset() {
        type = .all
        period = .all
        accountIds = []
        categoryIds = []
    }

    private static func ordered(_ ids: Set<String>, by order: [String]) -> [String] {
        let known = order.filter(ids.contains)
        let unknown = ids.subtracting(known).sorted()
        return known + unknown
    }
}
