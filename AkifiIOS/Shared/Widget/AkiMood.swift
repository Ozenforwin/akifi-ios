import Foundation

// Аки — the app icon as a character on the widgets (1.6.1, design
// «Akifi — виджеты iOS»): three capsules are the body, the crossbar the
// arms, the coin the money. The mood comes from the widget snapshot alone —
// no network, and it keeps changing with the clock (evening nudge, night)
// while the app is closed. Pure, unit-tested; shared by the app (tests
// render the widgets) and the widget extension.

/// What Аки feels.
enum AkiMood: String, CaseIterable, Sendable {
    /// Under 70 % of the day's limit — the usual state.
    case calm
    /// Income today, or nothing spent yet.
    case happy
    /// 70–99 % of the limit: the crossbar slips, sweat.
    case worried
    /// Limit broken: the crossbar fell, the coin flies away.
    case broke
    /// The streak broke yesterday.
    case sad
    /// After 19:00 with nothing recorded: the streak burns at midnight.
    case nudge
    /// A streak of 3+ days with an entry today.
    case fire
    /// A streak milestone reached today.
    case party
    /// Night, no snapshot, signed out.
    case sleepy
    /// The balance is hidden with the eye on Home.
    case peek
}

/// The streak as it reads on a given day, derived from the last day with
/// an entry and the run that ended there — so it stays right after
/// midnight without the app (`SharedSnapshot.streakRun` / `streakLastDay`).
struct AkiStreak: Equatable, Sendable {
    /// Days in a row, counting a run that can still be continued today.
    let days: Int
    /// There is an entry today.
    let recordedToday: Bool
    /// No entry today yet, but yesterday had one: `days` burn at midnight.
    let atRisk: Bool
    /// The run that broke yesterday (the day before had an entry,
    /// yesterday did not) — «было 12 дней»; 0 otherwise.
    let brokenRun: Int
    let best: Int

    static let milestones = [7, 14, 30, 60, 100, 180, 365]

    /// A milestone reached today.
    var milestoneToday: Int? {
        recordedToday && Self.milestones.contains(days) ? days : nil
    }

    /// The next milestone above `days` (the last one once all are passed).
    var nextMilestone: Int {
        Self.milestones.first { $0 > days } ?? (Self.milestones.last ?? 365)
    }

    /// The milestone before `nextMilestone` (0 for the first).
    var previousMilestone: Int {
        Self.milestones.last { $0 <= days } ?? 0
    }

    /// 0…1 towards `nextMilestone`.
    var progress: Double {
        let next = nextMilestone
        guard next > 0 else { return 1 }
        return min(max(Double(days) / Double(next), 0), 1)
    }

    static func resolve(
        run: Int, lastDay: String?, best: Int, on date: Date,
        calendar: Calendar = SharedSnapshot.dayCalendar
    ) -> AkiStreak {
        guard run > 0, let lastDay else {
            return AkiStreak(days: 0, recordedToday: false, atRisk: false, brokenRun: 0, best: max(best, 0))
        }
        let today = calendar.startOfDay(for: date)
        func key(_ offset: Int) -> String {
            SharedSnapshot.dayKey(for: calendar.date(byAdding: .day, value: -offset, to: today) ?? today, calendar: calendar)
        }
        let best = max(best, run)
        if lastDay == key(0) {
            return AkiStreak(days: run, recordedToday: true, atRisk: false, brokenRun: 0, best: best)
        }
        if lastDay == key(1) {
            return AkiStreak(days: run, recordedToday: false, atRisk: true, brokenRun: 0, best: best)
        }
        if lastDay == key(2) {
            return AkiStreak(days: 0, recordedToday: false, atRisk: false, brokenRun: run, best: best)
        }
        return AkiStreak(days: 0, recordedToday: false, atRisk: false, brokenRun: 0, best: best)
    }
}

/// Everything the widgets read to pick a mood and their copy, as of a
/// moment. Built from a snapshot already rolled over to that moment.
struct AkiDay: Equatable, Sendable {
    let hour: Int
    /// Minutes until midnight.
    let minutesLeft: Int
    let streak: AkiStreak
    /// The day's allowance (minor units); nil when the norm isn't set or
    /// is exhausted (see `exhausted`).
    let limit: Int64?
    let spent: Int64
    let income: Int64
    let expense: Int64
    /// Any account's balance is hidden with the eye.
    let balanceHidden: Bool
    /// The norm's budget (or monthly amount) is spent past its end.
    let exhausted: Exhausted?
    /// Settings → «Виджеты»: Lock Screen amounts redacted while locked.
    let hidesAmountsWhenLocked: Bool

    struct Exhausted: Equatable, Sendable {
        /// The budget's name; nil for «Своя сумма».
        let name: String?
        /// How far past the limit, ≥ 0.
        let overspend: Int64
    }

    /// No norm to show: not set up, nothing to average.
    var normNotSet: Bool { limit == nil && exhausted == nil }

    /// Spent against the limit, percent (0 without a limit).
    var utilization: Int {
        guard let limit, limit > 0 else { return (limit == 0 && spent > 0) ? 100 : 0 }
        return Int((Double(spent) / Double(limit) * 100).rounded(.down))
    }

    /// What is left of the limit (negative once it is broken).
    var remaining: Int64? { limit.map { $0 - spent } }

    var isEvening: Bool { hour >= AkiMoodResolver.eveningHour }
    var isNight: Bool { hour < AkiMoodResolver.morningHour }

    init(snapshot: SharedSnapshot, now: Date, calendar: Calendar = SharedSnapshot.dayCalendar) {
        let c = calendar.dateComponents([.hour, .minute], from: now)
        hour = c.hour ?? 12
        minutesLeft = max(0, 24 * 60 - (hour * 60 + (c.minute ?? 0)))
        streak = AkiStreak.resolve(
            run: snapshot.streakRun ?? snapshot.currentStreak,
            lastDay: snapshot.streakLastDay ?? (snapshot.currentStreak > 0 ? snapshot.effectiveDayKey : nil),
            best: snapshot.bestStreak ?? 0,
            on: now, calendar: calendar
        )
        switch snapshot.normState {
        case .normal(let limit, let spent):
            self.limit = limit
            self.spent = spent
            exhausted = nil
        case .exhausted(let name, let overspend):
            limit = nil
            spent = 0
            exhausted = Exhausted(name: name, overspend: overspend)
        case .notSet:
            limit = nil
            spent = 0
            exhausted = nil
        }
        income = snapshot.todayIncome
        expense = snapshot.todayExpense
        balanceHidden = snapshot.accounts?.contains { $0.isBalanceHidden } ?? false
        hidesAmountsWhenLocked = snapshot.hidesLockScreenAmounts ?? true
    }

    init(
        hour: Int, minutesLeft: Int? = nil, streak: AkiStreak, limit: Int64?, spent: Int64, income: Int64, expense: Int64,
        balanceHidden: Bool, exhausted: Exhausted? = nil, hidesAmountsWhenLocked: Bool = true
    ) {
        self.hour = hour
        self.minutesLeft = minutesLeft ?? max(0, (24 - hour) * 60)
        self.streak = streak
        self.limit = limit
        self.spent = spent
        self.income = income
        self.expense = expense
        self.balanceHidden = balanceHidden
        self.exhausted = exhausted
        self.hidesAmountsWhenLocked = hidesAmountsWhenLocked
    }
}

/// «Какое настроение показать — первое совпадение сверху вниз» (the design's
/// rule list). Rule 1 — no snapshot → sleepy + «Открой Akifi» — is the
/// widgets' empty state, before a day exists.
enum AkiMoodResolver {
    static let eveningHour = 19
    static let morningHour = 6
    static let worriedFrom = 70
    static let fireFrom = 3

    /// Which widget asks: the balance widget hides, the streak widget burns.
    enum Surface: Sendable {
        case limit, streak, balance, day
    }

    static func mood(for day: AkiDay, on surface: Surface) -> AkiMood {
        // 2. A hidden balance (balance widgets only).
        if surface == .balance, day.balanceHidden { return .peek }
        // 3. A milestone reached today.
        if day.streak.milestoneToday != nil { return .party }
        // 4. Evening with nothing recorded — only when there is a streak to
        //    lose (the design's «стрик сгорит в полночь»).
        if day.isEvening, day.streak.atRisk { return .nudge }
        // The norm's budget is used up for the period: worried, not the
        // red «broke» of one day over — it stays so for days.
        if day.exhausted != nil { return .worried }
        // 5–6. The limit.
        if day.limit != nil {
            if day.utilization >= 100 { return .broke }
            if day.utilization >= worriedFrom { return .worried }
        }
        // 7. The streak broke yesterday.
        if day.streak.brokenRun > 0 { return .sad }
        // 8. Night.
        if day.isNight { return .sleepy }
        // 10 (streak widget). A streak that is alive burns.
        if surface == .streak, day.streak.days >= fireFrom, day.streak.recordedToday { return .fire }
        // 9. Income today, or a limit with nothing spent yet.
        if day.income > 0 || (day.limit != nil && day.spent == 0 && day.expense == 0) { return .happy }
        return .calm
    }

    /// When the mood can change without new data: 06:00, 19:00, every
    /// hour of the evening (the countdown) and midnight — the widget
    /// timeline carries an entry for each of these after `now`.
    static func refreshDates(after now: Date, calendar: Calendar = SharedSnapshot.dayCalendar) -> [Date] {
        let start = calendar.startOfDay(for: now)
        let hours = [morningHour] + Array(eveningHour...24)
        return hours.compactMap { calendar.date(byAdding: .hour, value: $0, to: start) }.filter { $0 > now }
    }
}

/// The colours of a widget in a mood (the design's values).
struct AkiPalette: Equatable, Sendable {
    let background: String
    let ink: String
    let sub: String
    let bar: String
    /// The bar's track: `ink` at this opacity (white on the dark cards).
    let trackOpacity: Double
    let isDark: Bool

    /// Each small widget's own colour on a calm day, from the design's set
    /// — so a Home Screen of them isn't all one blue (device, 2026-11-29:
    /// «ты сделал все виджеты синими»): the limit blue, the streak peach,
    /// the balance periwinkle, the day mint.
    static func home(_ surface: AkiMoodResolver.Surface) -> AkiPalette {
        switch surface {
        case .limit: palette(.calm)
        case .streak: palette(.fire)
        case .balance: .init(background: "#C9CCF5", ink: "#2A2650", sub: "#4A4573", bar: "#6B5FD3", trackOpacity: 0.14, isDark: false)
        case .day: palette(.happy)
        }
    }

    /// The «Новый год» widget: a winter night.
    static let newYear = AkiPalette(background: "#24307A", ink: "#FFFFFF", sub: "#D3D9FF", bar: "#FFC94D", trackOpacity: 0.22, isDark: true)

    static func palette(_ mood: AkiMood, night: Bool = false) -> AkiPalette {
        switch mood {
        case .calm: .init(background: "#BFE5FF", ink: "#0E3556", sub: "#2B5579", bar: "#2F7FD8", trackOpacity: 0.14, isDark: false)
        case .happy: .init(background: "#C8F2D9", ink: "#0D4A2E", sub: "#24603F", bar: "#16A36B", trackOpacity: 0.14, isDark: false)
        case .worried: .init(background: "#FFE9A8", ink: "#4D3200", sub: "#6B4A00", bar: "#E08A00", trackOpacity: 0.14, isDark: false)
        case .broke: .init(background: "#FFD0C8", ink: "#5E140D", sub: "#7D2A20", bar: "#D9372B", trackOpacity: 0.14, isDark: false)
        case .sad: .init(background: "#DCD8F0", ink: "#2A2650", sub: "#4A4573", bar: "#6B5FD3", trackOpacity: 0.14, isDark: false)
        case .nudge: .init(background: "#2E3A8C", ink: "#FFFFFF", sub: "#D3D9FF", bar: "#FFC94D", trackOpacity: 0.22, isDark: true)
        case .fire: .init(background: "#FFD3A6", ink: "#4F2100", sub: "#703A10", bar: "#F2711C", trackOpacity: 0.14, isDark: false)
        case .party: .init(background: "#8ACFFC", ink: "#0B2F52", sub: "#174A78", bar: "#0B2F52", trackOpacity: 0.15, isDark: false)
        case .sleepy: .init(background: "#16203F", ink: "#EEF2FF", sub: "#BAC5EA", bar: "#8FD3A8", trackOpacity: 0.18, isDark: true)
        case .peek: .init(background: "#E6EEF7", ink: "#1F2D3D", sub: "#475569", bar: "#475569", trackOpacity: 0.14, isDark: false)
        }
    }
}
