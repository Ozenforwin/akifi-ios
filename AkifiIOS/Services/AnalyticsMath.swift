import Foundation
import os

/// The Analytics period picker's options.
enum WidgetPeriod: String, CaseIterable, Sendable {
    case day, week, month, threeMonths, year

    var label: String {
        switch self {
        case .day: String(localized: "period.today")
        case .week: String(localized: "period.week")
        case .month: String(localized: "period.month")
        case .threeMonths: String(localized: "period.threeMonths")
        case .year: String(localized: "period.year")
        }
    }

    /// The window holding `now` (see `AnalyticsPeriodMath`).
    func window(now: Date = Date(), calendar: Calendar = AnalyticsPeriodMath.calendar()) -> AnalyticsPeriodMath.Window {
        AnalyticsPeriodMath.window(for: self, now: now, calendar: calendar)
    }
}

/// Calendar periods of the Analytics picker («Сегодня · Неделя · Месяц ·
/// 3 мес · Год») — pure and unit-tested.
///
/// Every period is a run of whole local calendar days (UX audit
/// 2026-11-29: the tiles counted the calendar month while «Месяц» meant
/// "now minus one month" and «Сегодня» the last 24 hours, so one screen
/// showed two different «Расходы»):
///
/// | Period | Days |
/// |---|---|
/// | `.day` | today, since local midnight |
/// | `.week` | the current week, from the locale's first weekday |
/// | `.month` | the current calendar month |
/// | `.threeMonths` | the current month and the two before it |
/// | `.year` | the current calendar year |
///
/// A period always covers its whole calendar span — a row dated later this
/// month still belongs to «Месяц». Day boundaries come from the calendar
/// (DST days are 23 or 25 hours; a zone whose midnight is skipped starts
/// the day at 01:00), and ranges are compared as the stored
/// `transactions.date` keys ("yyyy-MM-dd", the local day).
enum AnalyticsPeriodMath {

    /// Whole local days, both ends inclusive, as "yyyy-MM-dd" keys.
    struct DayRange: Equatable, Hashable, Sendable {
        let first: String
        let last: String

        /// True for a well-formed day key inside the range. Day keys sort
        /// chronologically as strings, so no date is parsed per row.
        func admits(_ day: String) -> Bool {
            DayKey.isDay(day) && day >= first && day <= last
        }
    }

    /// Everything the Analytics panels need about the selected period.
    struct Window: Equatable, Sendable {
        let period: WidgetPeriod
        /// [first midnight, the midnight after the last day).
        let interval: DateInterval
        /// The whole current period.
        let days: DayRange
        /// The previous period's same elapsed span: today is the 29th →
        /// the 1st–29th of the previous month (the badge compared a part of
        /// this month with all of the last one, so every month started
        /// with a green «−60 %»).
        let comparison: DayRange
        /// First and last day of `comparison`, for its caption.
        let comparisonInterval: DateInterval
        /// Today's key — bucket filling stops at the bucket holding it.
        let today: String
    }

    // MARK: - Calendar

    /// Gregorian (stored day keys are gregorian digits even on a Buddhist
    /// phone), the device time zone, and the user's first weekday —
    /// Monday in Russia, Sunday in the US, whatever Settings overrides it
    /// to. Cached per (zone, first weekday): this runs from view bodies.
    static func calendar(
        timeZone: TimeZone = .autoupdatingCurrent,
        firstWeekday: Int = Calendar.autoupdatingCurrent.firstWeekday
    ) -> Calendar {
        let key = "\(timeZone.identifier)|\(firstWeekday)"
        return calendars.withLock { cache in
            if let cached = cache[key] { return cached }
            var cal = AppDateFormatters.gregorian(timeZone: timeZone)
            cal.firstWeekday = firstWeekday
            cal.minimumDaysInFirstWeek = 1
            cache[key] = cal
            return cal
        }
    }

    private static let calendars = OSAllocatedUnfairLock(initialState: [String: Calendar]())

    // MARK: - Periods

    /// The period holding `now`: from its first local midnight to the
    /// midnight after its last day.
    static func interval(of period: WidgetPeriod, containing now: Date, calendar: Calendar) -> DateInterval {
        func unit(_ component: Calendar.Component, _ date: Date) -> DateInterval {
            calendar.dateInterval(of: component, for: date)
                ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
        }
        switch period {
        case .day:
            return unit(.day, now)
        case .week:
            return unit(.weekOfYear, now)
        case .month:
            return unit(.month, now)
        case .threeMonths:
            let thisMonth = unit(.month, now)
            let start = calendar.date(byAdding: .month, value: -2, to: thisMonth.start)
                .map { unit(.month, $0).start } ?? thisMonth.start
            return DateInterval(start: start, end: thisMonth.end)
        case .year:
            return unit(.year, now)
        }
    }

    /// How far back the previous period starts.
    static func step(of period: WidgetPeriod) -> DateComponents {
        switch period {
        case .day: DateComponents(day: -1)
        case .week: DateComponents(day: -7)
        case .month: DateComponents(month: -1)
        case .threeMonths: DateComponents(month: -3)
        case .year: DateComponents(year: -1)
        }
    }

    /// The window of `period` at `now`.
    static func window(for period: WidgetPeriod, now: Date, calendar: Calendar) -> Window {
        let tz = calendar.timeZone
        let current = interval(of: period, containing: now, calendar: calendar)
        let days = dayRange(current, timeZone: tz)

        // Previous period: the one holding the instant before this one began
        // (for «3 мес» that is the window ending with last month).
        let step = step(of: period)
        let previous = interval(of: period, containing: current.start.addingTimeInterval(-1), calendar: calendar)
        // Same point in the previous period: today minus one step, clamped
        // into it (31 March → 28 February; 29 February → 28 February).
        let today = calendar.startOfDay(for: now)
        let shifted = calendar.date(byAdding: step, to: today).map { calendar.startOfDay(for: $0) } ?? previous.start
        let lastPreviousDay = calendar.startOfDay(for: previous.end.addingTimeInterval(-1))
        let comparisonLast = min(max(shifted, previous.start), lastPreviousDay)
        let comparisonEnd = calendar.date(byAdding: .day, value: 1, to: comparisonLast)
            .map { calendar.startOfDay(for: $0) } ?? previous.end
        let comparisonInterval = DateInterval(start: previous.start, end: max(previous.start, comparisonEnd))

        return Window(
            period: period,
            interval: current,
            days: days,
            comparison: dayRange(comparisonInterval, timeZone: tz),
            comparisonInterval: comparisonInterval,
            today: DayKey.day(now, timeZone: tz)
        )
    }

    /// Day keys of `interval` (its last instant falls on the last day).
    static func dayRange(_ interval: DateInterval, timeZone: TimeZone) -> DayRange {
        DayRange(
            first: DayKey.day(interval.start, timeZone: timeZone),
            last: DayKey.day(interval.end.addingTimeInterval(-1), timeZone: timeZone)
        )
    }

    // MARK: - Cashflow buckets

    /// Bar granularity of the cashflow chart: days for a day or week,
    /// weeks for a month, months beyond.
    static func bucketUnit(for period: WidgetPeriod) -> Calendar.Component {
        switch period {
        case .day, .week: .day
        case .month: .weekOfYear
        case .threeMonths, .year: .month
        }
    }

    /// Start of the bucket holding `date`, never before the period's start
    /// (the first week of November starts on the 1st, not on 27 October).
    static func bucketStart(of date: Date, unit: Calendar.Component, periodStart: Date, calendar: Calendar) -> Date {
        let start = calendar.dateInterval(of: unit, for: date)?.start ?? calendar.startOfDay(for: date)
        return max(start, periodStart)
    }

    /// Every bucket of `window` from its start through the one holding
    /// `through` (today, or a later-dated row), oldest first — empty
    /// buckets included, so a quiet week is a zero bar instead of a gap.
    static func bucketStarts(for window: Window, through: Date, calendar: Calendar) -> [Date] {
        let unit = bucketUnit(for: window.period)
        let lastInstant = window.interval.end.addingTimeInterval(-1)
        let stop = bucketStart(
            of: min(max(through, window.interval.start), lastInstant),
            unit: unit,
            periodStart: window.interval.start,
            calendar: calendar
        )
        var starts: [Date] = []
        var cursor = window.interval.start
        // Bounded: at most 12 months / 6 weeks / 7 days.
        while cursor <= stop, starts.count < 400 {
            starts.append(cursor)
            guard let next = calendar.dateInterval(of: unit, for: cursor)?.end, next > cursor else { break }
            cursor = next
        }
        return starts
    }

    // MARK: - Totals

    struct Totals: Equatable, Sendable {
        var income: Decimal = 0
        var expense: Decimal = 0
        /// «Разница»: income minus expenses.
        var difference: Decimal { income - expense }
    }

    struct Summary: Equatable, Sendable {
        let current: Totals
        /// The previous period's same elapsed span.
        let previous: Totals

        static let empty = Summary(current: Totals(), previous: Totals())
    }

    /// Income / expense of the rows in `range`. `amount` is the row's
    /// FX-normalized value (ADR-001: never the legacy `amount`); `role` says
    /// how a row counts (Settings → «Итоги», `DataStore.totalsRole`) — by
    /// default a plain income / expense counts and a transfer leg doesn't.
    static func totals(
        _ transactions: [Transaction],
        in range: DayRange,
        amount: (Transaction) -> Decimal,
        role: (Transaction) -> TotalsRole? = { $0.isTransfer ? nil : ($0.type == .income ? .income : .expense) }
    ) -> Totals {
        var totals = Totals()
        for tx in transactions where range.admits(tx.date) {
            guard let counted = role(tx) else { continue }
            // A legacy one-row transfer carries its direction in the sign.
            let value = abs(amount(tx))
            switch counted.direction {
            case .income: totals.income += value
            case .expense: totals.expense += value
            }
        }
        return totals
    }

    /// Whole-percent change against `previous`; nil when there is nothing
    /// to compare with (a percentage of zero is meaningless).
    static func changePercent(current: Decimal, previous: Decimal) -> Int? {
        guard previous > 0 else { return nil }
        let change = (current - previous) / previous * 100
        var value = change
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

/// What the Analytics account filter («Все счета» / one account) scopes —
/// pure, unit-tested. Every panel follows it (UX audit 2026-11-29: the
/// forecast and «Доступно на сегодня» stayed global).
enum AnalyticsScope {
    /// Subscriptions billed to `accountId`; all of them without a filter.
    /// One with no account is left out of a single account's forecast —
    /// nothing says it is paid from there.
    static func subscriptions(_ subscriptions: [SubscriptionTracker], accountId: String?) -> [SubscriptionTracker] {
        guard let accountId else { return subscriptions }
        return subscriptions.filter { $0.accountId == accountId }
    }

    /// Budgets that limit spending from `accountId`: the ones naming it,
    /// plus those with no account list (they count every account).
    static func budgets(_ budgets: [Budget], accountId: String?) -> [Budget] {
        guard let accountId else { return budgets }
        return budgets.filter { budget in
            guard let ids = budget.accountIds, !ids.isEmpty else { return true }
            return ids.contains(accountId)
        }
    }

    /// The forecast's "today": the selected account's balance, or the sum
    /// of every account (base-currency kopecks).
    static func startingBalance(accounts: [Account], accountId: String?, balance: (Account) -> Int64) -> Int64 {
        if let accountId {
            guard let account = accounts.first(where: { $0.id == accountId }) else { return 0 }
            return balance(account)
        }
        return accounts.reduce(Int64(0)) { $0 + balance($1) }
    }
}
