import Foundation

// Achievements, decided on the phone (UX audit 2026-11-29, stream S2b).
//
// Nothing on the server writes `user_achievements` any more — the last
// unlock on prod is from 2026-03-30 (the retired web / Telegram client did
// it). The app only read the table at cold launch, so nothing new was ever
// unlocked and at most one old unlock showed per launch. Now the app judges
// what it can from its own data after each relevant save, writes the
// unlocks (RLS: insert / update own rows) and shows them one after another.
// Pure here; `AchievementCenter` does the I/O and the presentation.

// MARK: - Celebrations

/// A full-screen celebration waiting for its turn. One is on screen at a
/// time — the «Уровень» and «Серия» overlays used to stack.
enum Celebration: Identifiable, Equatable, Sendable {
    case achievement(Achievement)
    /// A savings goal reached 100 %.
    case goalReached(goalId: String, name: String, icon: String)
    /// A streak milestone (`StreakTracker.milestones`).
    case streak(days: Int)

    var id: String {
        switch self {
        case .achievement(let a): "achievement-\(a.id)"
        case .goalReached(let goalId, _, _): "goal-\(goalId)"
        case .streak(let days): "streak-\(days)"
        }
    }
}

/// First in, first out; each celebration at most once per session (a
/// re-check must not show the same unlock again).
struct CelebrationQueue: Equatable, Sendable {
    private(set) var pending: [Celebration] = []
    private(set) var seen: Set<String> = []

    var isEmpty: Bool { pending.isEmpty }

    /// `false` when it was already queued or shown.
    @discardableResult
    mutating func enqueue(_ celebration: Celebration) -> Bool {
        guard seen.insert(celebration.id).inserted else { return false }
        pending.append(celebration)
        return true
    }

    mutating func next() -> Celebration? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    /// How many unlocks found at once get an overlay. The first check after
    /// this update can unlock a dozen old achievements; the rest are in
    /// «Достижения». The most valuable ones are shown.
    static let burstLimit = 3

    nonisolated static func burst(_ unlocked: [Achievement], limit: Int = burstLimit) -> [Achievement] {
        Array(
            unlocked
                .sorted { ($0.points, -$0.sortOrder) > ($1.points, -$1.sortOrder) }
                .prefix(max(0, limit))
        )
    }
}

// MARK: - Evaluator

enum AchievementEvaluator {

    /// The user's data as the phone has it. Only the user's OWN rows count
    /// (a shared account also holds a partner's operations).
    struct Input: Sendable {
        var userId: String
        var transactions: [Transaction]
        var accounts: [Account]
        var budgets: [Budget]
        var goals: [SavingsGoal]
        var now: Date = Date()
        /// «День без трат» marks — they count in the streak (1.6.5).
        var noSpendDays: Set<String> = []
    }

    /// What an achievement measures. Achievements outside this list (AI,
    /// receipts, import / export, invites, monthly «wisdom», secrets,
    /// budget streaks) need events or history the phone doesn't keep — they
    /// stay as they are.
    enum Metric: Equatable, Sendable {
        /// Operations recorded (a transfer counts once).
        case operations
        /// Consecutive days with an operation, up to today.
        case streakDays
        case ownAccounts
        case activeBudgets
        case goals
        /// The best goal's progress, percent.
        case bestGoalPercent
        /// 1 once any goal has money on it.
        case anyGoalFunded
        /// Share of the user's income / expense operations with a category (0…1).
        case categorizedShare
    }

    nonisolated static func metric(forKey key: String) -> Metric? {
        switch key {
        case "first_transaction", "tx_10", "tx_50", "tx_100", "tx_500", "tx_1000": .operations
        case "streak_3", "streak_7", "streak_14", "streak_30", "streak_60", "streak_90", "streak_365": .streakDays
        case "first_account": .ownAccounts
        case "first_budget": .activeBudgets
        case "first_savings_goal", "savings_3_goals": .goals
        case "savings_25", "savings_50", "savings_75", "savings_complete": .bestGoalPercent
        case "savings_first_contrib": .anyGoalFunded
        case "all_categorized": .categorizedShare
        default: nil
        }
    }

    /// The value of every metric for `input`.
    nonisolated static func measure(_ input: Input) -> [Metric: Double] {
        let me = input.userId.lowercased()
        let own = input.transactions.filter { $0.userId.lowercased() == me }

        // A transfer is two rows: count it once. An auto-transfer's legs
        // belong to its expense, which already counts.
        let plain = own.filter { !$0.isTransfer }
        let transferGroups = Set(
            own.filter { $0.isTransfer && !$0.isAutoTransferLeg }.map { $0.transferGroupId ?? $0.id }
        )
        let operations = plain.count + transferGroups.count

        let goals = input.goals.filter {
            $0.userId.lowercased() == me && ($0.status == .active || $0.status == .completed)
        }
        let bestPercent = goals
            .map { $0.targetAmount > 0 ? Double($0.currentAmount) / Double($0.targetAmount) * 100 : 0 }
            .max() ?? 0

        let categorizable = plain
        let categorizedShare = categorizable.isEmpty
            ? 0
            : Double(categorizable.filter { $0.categoryId != nil }.count) / Double(categorizable.count)

        return [
            .operations: Double(operations),
            // The longest run reached, not the one alive now: a streak
            // achievement is earned once and a later pause doesn't undo
            // the days it took (1.6.5).
            .streakDays: Double(StreakHistory.compute(
                days: StreakTracker.countedDays(transactions: own, userId: nil, noSpendDays: input.noSpendDays),
                today: SharedSnapshot.dayKey(for: input.now)
            ).best),
            .ownAccounts: Double(input.accounts.filter { $0.userId.lowercased() == me && $0.isMoneyAccount }.count),
            .activeBudgets: Double(input.budgets.filter { $0.userId.lowercased() == me && $0.isActive }.count),
            .goals: Double(goals.count),
            .bestGoalPercent: bestPercent,
            .anyGoalFunded: goals.contains { $0.currentAmount > 0 } ? 1 : 0,
            .categorizedShare: categorizedShare
        ]
    }

    /// Progress 0…1 of `achievement`, nil when the phone can't judge it.
    nonisolated static func progress(of achievement: Achievement, values: [Metric: Double]) -> Double? {
        guard let metric = metric(forKey: achievement.key), let value = values[metric] else { return nil }
        let threshold: Double
        switch metric {
        case .anyGoalFunded, .categorizedShare:
            threshold = 1
        default:
            threshold = Double(max(achievement.conditionValue ?? 1, 1))
        }
        return min(max(value / threshold, 0), 1)
    }

    /// Achievements reached now that aren't unlocked yet.
    nonisolated static func newlyUnlocked(
        achievements: [Achievement],
        existing: [UserAchievement],
        input: Input
    ) -> [Achievement] {
        let unlocked = Set(existing.filter { $0.unlockedAt != nil }.map(\.achievementId))
        let values = measure(input)
        return achievements.filter { achievement in
            !unlocked.contains(achievement.id)
                && (progress(of: achievement, values: values) ?? 0) >= 1
        }
    }

    /// The ring under a locked badge: what the phone sees now, never less
    /// than what was stored.
    nonisolated static func displayProgress(stored: Double, local: Double?) -> Double {
        min(max(max(stored, local ?? 0), 0), 1)
    }
}
