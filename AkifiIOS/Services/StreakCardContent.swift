import Foundation

/// What Home's streak card says and offers (1.6.5). Pure, unit-tested; the
/// words are in `StreakBadgeView`.
///
/// A missed day is a pause, not a loss: the card says how to keep or return
/// the run instead of hiding at 0 (it vanished every morning before the
/// day's first entry), and offers «день без трат» in the evening — a day
/// without spending is a good day for money, not a gap.
struct StreakCardContent: Equatable, Sendable {
    enum Title: Equatable, Sendable {
        /// «11 дней подряд».
        case days(Int)
        /// «Серия на паузе».
        case paused
        /// «Новая серия».
        case fresh
    }

    enum Line: Equatable, Sendable {
        /// Today is marked «без трат».
        case noSpendToday
        /// Today has an entry.
        case recordedToday
        /// Freezes held the run over the missed days since the last one.
        case frozen(days: Int)
        /// Nothing today yet; a freeze would cover it.
        case waitingCovered
        /// Nothing today yet, no freeze left.
        case waiting
        /// «Было 11 дней» — return the missed days.
        case paused(run: Int)
        /// No run; the record.
        case fresh(best: Int)
    }

    enum Action: Equatable, Sendable {
        /// «Сегодня без трат».
        case markToday
        /// Mark the missed days «без трат» — the run comes back.
        case returnDays([String])
    }

    let title: Title
    let line: Line
    /// Freezes banked now.
    let freezes: Int
    let action: Action?
    /// The run the flame's colour follows.
    let flameDays: Int

    /// From the evening on, a day still open can be marked «без трат».
    static let markFromHour = 18

    /// nil: nothing to show (never had a run).
    static func make(streak: AkiStreak, hour: Int, today: String, noSpendDays: Set<String>) -> StreakCardContent? {
        let evening = hour >= markFromHour
        if streak.brokenRun > 0 {
            return StreakCardContent(
                title: .paused, line: .paused(run: streak.brokenRun), freezes: 0,
                action: streak.returnable.isEmpty ? nil : .returnDays(streak.returnable),
                flameDays: 0
            )
        }
        if streak.days == 0 {
            guard streak.best > 0 else { return nil }
            return StreakCardContent(
                title: .fresh, line: .fresh(best: streak.best), freezes: streak.freezes,
                action: evening ? .markToday : nil, flameDays: 0
            )
        }
        let line: Line
        if streak.recordedToday {
            line = noSpendDays.contains(today) ? .noSpendToday : .recordedToday
        } else if !streak.frozenSinceLast.isEmpty {
            line = .frozen(days: streak.frozenSinceLast.count)
        } else {
            line = streak.freezes > 0 ? .waitingCovered : .waiting
        }
        return StreakCardContent(
            title: .days(streak.days), line: line, freezes: streak.freezes,
            action: streak.waitingForToday && evening ? .markToday : nil,
            flameDays: streak.days
        )
    }
}
