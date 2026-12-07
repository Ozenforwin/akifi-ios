import Foundation

/// Client-side streak tracker: the one place every screen reads the
/// streak from (Home, the widgets' snapshot, celebrations, achievements,
/// the skill tree). The rules are `StreakRules` / `StreakHistory`.
///
/// Until 1.6.5 Home counted «days with an operation, ending today»: 0
/// every morning until the first entry, while the widgets kept the run
/// alive until midnight — two answers, and a day without spending ended
/// it (2026-12-07). Now a day counts with an OWN entry (a partner's on a
/// shared account is theirs) or a «без трат» mark; freezes cover missed
/// days; today never ends anything before midnight.
///
/// Milestones (in ascending order): 7, 14, 30, 60, 100, 180, 365.
/// The tracker persists the highest milestone previously celebrated in
/// `UserDefaults`, so users don't see the same popup twice. Celebrations are
/// consumed by `StreakMilestoneHost` via `.pendingMilestone`.
enum StreakTracker {

    /// Ordered milestone thresholds.
    static let milestones: [Int] = AkiStreak.milestones

    private static let lastCelebratedKey = "streak.lastCelebratedMilestone"
    private static let maxStreakKey = "streak.maxStreakReached"

    // MARK: - Public API

    /// The days that count: the user's own entries and «без трат» marks
    /// («yyyy-MM-dd»). Without a user id every entry counts.
    static func countedDays(
        transactions: [Transaction], userId: String?, noSpendDays: Set<String> = []
    ) -> Set<String> {
        let me = userId?.lowercased()
        var days = Set<String>()
        for tx in transactions where me == nil || tx.userId.lowercased() == me {
            days.insert(String(tx.date.prefix(10)))
        }
        return days.union(noSpendDays)
    }

    /// The run as it stood on its last counted day.
    static func history(
        transactions: [Transaction], userId: String?, noSpendDays: Set<String> = [], now: Date = Date()
    ) -> StreakHistory {
        StreakHistory.compute(
            days: countedDays(transactions: transactions, userId: userId, noSpendDays: noSpendDays),
            today: SharedSnapshot.dayKey(for: now)
        )
    }

    /// The streak as it reads now.
    static func state(
        transactions: [Transaction], userId: String?, noSpendDays: Set<String> = [], now: Date = Date()
    ) -> AkiStreak {
        AkiStreak.resolve(history(transactions: transactions, userId: userId, noSpendDays: noSpendDays, now: now), on: now)
    }

    /// Counted days in the run alive now — a run still waiting for today
    /// included (it used to read 0 until the day's first entry).
    static func currentStreak(
        from transactions: [Transaction], userId: String? = nil, noSpendDays: Set<String> = [], now: Date = Date()
    ) -> Int {
        state(transactions: transactions, userId: userId, noSpendDays: noSpendDays, now: now).days
    }

    /// The streak of the signed-in user, from the data store and the marks.
    @MainActor
    static func state(dataStore: DataStore, now: Date = Date()) -> AkiStreak {
        state(transactions: dataStore.transactions, userId: dataStore.profile?.id,
              noSpendDays: NoSpendDaysStore.shared.days, now: now)
    }

    @MainActor
    static func history(dataStore: DataStore, now: Date = Date()) -> StreakHistory {
        history(transactions: dataStore.transactions, userId: dataStore.profile?.id,
                noSpendDays: NoSpendDaysStore.shared.days, now: now)
    }

    /// The longest run: the history's or the highest ever seen here.
    static func best(_ history: StreakHistory) -> Int {
        max(history.best, maxStreakReached())
    }

    /// Persisted highest streak the user has ever hit.
    static func maxStreakReached() -> Int {
        UserDefaults.standard.integer(forKey: maxStreakKey)
    }

    private static func persistMaxStreak(_ streak: Int) {
        let current = maxStreakReached()
        if streak > current {
            UserDefaults.standard.set(streak, forKey: maxStreakKey)
        }
    }

    /// If `streak` crosses a milestone threshold that hasn't been celebrated
    /// yet, returns that milestone and records it. Otherwise returns nil.
    ///
    /// Multiple-crossing safety: if a user goes from 5 → 15 directly (e.g. after
    /// a long gap + backfill), we return the highest newly-crossed milestone.
    @discardableResult
    static func detectNewMilestone(currentStreak: Int) -> Int? {
        persistMaxStreak(currentStreak)

        let lastCelebrated = UserDefaults.standard.integer(forKey: lastCelebratedKey)

        // Highest milestone that is <= currentStreak and > lastCelebrated.
        let newly = milestones
            .filter { $0 <= currentStreak && $0 > lastCelebrated }
            .max()

        if let newly {
            UserDefaults.standard.set(newly, forKey: lastCelebratedKey)
            return newly
        }
        return nil
    }

    /// Reset celebration state (debug/testing).
    static func resetCelebrationState() {
        UserDefaults.standard.removeObject(forKey: lastCelebratedKey)
        UserDefaults.standard.removeObject(forKey: maxStreakKey)
    }

    /// Visual/text metadata for a given milestone. Used to build the
    /// celebration popup without hard-coding strings in the view.
    struct MilestoneInfo: Sendable {
        let days: Int
        let tier: Tier
        let titleKey: String
        let icon: String

        enum Tier: String, Sendable {
            case bronze, silver, gold, diamond
        }
    }

    static func info(for days: Int) -> MilestoneInfo {
        switch days {
        case 7:
            return MilestoneInfo(days: 7, tier: .bronze, titleKey: "streak.milestone.7", icon: "🔥")
        case 14:
            return MilestoneInfo(days: 14, tier: .bronze, titleKey: "streak.milestone.14", icon: "💪")
        case 30:
            return MilestoneInfo(days: 30, tier: .silver, titleKey: "streak.milestone.30", icon: "🏆")
        case 60:
            return MilestoneInfo(days: 60, tier: .silver, titleKey: "streak.milestone.60", icon: "⚡")
        case 100:
            return MilestoneInfo(days: 100, tier: .gold, titleKey: "streak.milestone.100", icon: "💯")
        case 180:
            return MilestoneInfo(days: 180, tier: .gold, titleKey: "streak.milestone.180", icon: "🌟")
        case 365:
            return MilestoneInfo(days: 365, tier: .diamond, titleKey: "streak.milestone.365", icon: "💎")
        default:
            return MilestoneInfo(days: days, tier: .bronze, titleKey: "streak.milestone.7", icon: "🔥")
        }
    }
}
