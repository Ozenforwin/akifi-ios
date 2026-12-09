import Foundation

/// The streak's rules (1.6.5). The old streak was «days in a row with an
/// operation, counted from today»: a day without spending — a good day for
/// money — ended it, and Home showed 0 every morning until the first entry
/// (2026-12-07: «у меня вчера не было трат и стрики сгорели»). Now:
/// - a day counts with an own entry, or with a «день без трат» mark;
/// - every `daysPerFreeze` counted days bank a freeze (`maxFreezes` at
///   most); a missed day spends one on its own;
/// - a run that ended at most `returnableDays` ago comes back when the
///   missed days get an entry or a mark;
/// - today without an entry yet never ends anything before midnight.
enum StreakRules {
    static let daysPerFreeze = 7
    static let maxFreezes = 2
    static let returnableDays = 2
}

/// The run as it stood on its newest counted day — what the widget snapshot
/// carries; `AkiStreak.resolve` reads it as of any later moment, so the
/// widgets stay right after midnight without the app. Pure, unit-tested;
/// shared by the app and the widgets.
struct StreakHistory: Equatable, Sendable {
    /// Counted days in the run ending on `lastDay` (frozen days hold the
    /// run without adding to it).
    let run: Int
    /// The newest counted day, today or earlier («yyyy-MM-dd»).
    let lastDay: String?
    /// Freezes banked on `lastDay`.
    let freezes: Int
    /// Counted days towards the next freeze (0..<`daysPerFreeze`).
    let towardsFreeze: Int
    /// The days of this run a freeze covered, oldest first.
    let frozenDays: [String]
    /// The longest run in the history.
    let best: Int

    static let empty = StreakHistory(run: 0, lastDay: nil, freezes: 0, towardsFreeze: 0, frozenDays: [], best: 0)

    /// - Parameters:
    ///   - days: the counted days («yyyy-MM-dd»): own entries and «без трат»
    ///     marks. Days after `today` (a planned entry) are ignored.
    static func compute(
        days: Set<String>, today: String,
        calendar: Calendar = SharedSnapshot.dayCalendar
    ) -> StreakHistory {
        let counted = days.filter { $0.count == 10 && $0 <= today }
        guard let first = counted.min(), let last = counted.max(),
              var cursor = SharedSnapshot.date(fromDayKey: first, calendar: calendar),
              let end = SharedSnapshot.date(fromDayKey: last, calendar: calendar) else {
            return .empty
        }
        var run = 0, best = 0, freezes = 0, towards = 0
        var frozen: [String] = []
        while cursor <= end {
            let key = SharedSnapshot.dayKey(for: cursor, calendar: calendar)
            if counted.contains(key) {
                run += 1
                best = max(best, run)
                towards += 1
                if towards == StreakRules.daysPerFreeze {
                    towards = 0
                    freezes = min(freezes + 1, StreakRules.maxFreezes)
                }
            } else if freezes > 0 {
                freezes -= 1
                frozen.append(key)
            } else {
                run = 0
                towards = 0
                frozen = []
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return StreakHistory(run: run, lastDay: last, freezes: freezes, towardsFreeze: towards, frozenDays: frozen, best: best)
    }
}

extension SharedSnapshot {
    /// The day key `offset` days after `key` (negative: before).
    static func dayKey(_ key: String, plus offset: Int, calendar: Calendar = SharedSnapshot.dayCalendar) -> String? {
        guard let date = date(fromDayKey: key, calendar: calendar),
              let moved = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
        return dayKey(for: moved, calendar: calendar)
    }
}
