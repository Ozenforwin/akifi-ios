import SwiftUI

/// Checks achievements after the saves that can earn one and shows every
/// celebration — achievements, a reached savings goal, a streak milestone —
/// one after another (UX audit 2026-11-29: unlocks were looked at only on a
/// cold launch, one per launch, and two overlays could stack).
///
/// The rules are `AchievementEvaluator` / `CelebrationQueue` (pure,
/// tested); this type does the network and the timing. `MainTabView`
/// renders `current`.
@MainActor @Observable
final class AchievementCenter {
    static let shared = AchievementCenter()

    /// On screen now; nil between celebrations.
    private(set) var current: Celebration?

    @ObservationIgnored private var queue = CelebrationQueue()
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var checkAgain = false
    @ObservationIgnored private var catalog: [Achievement] = []
    @ObservationIgnored private let repo = AchievementRepository()

    /// Before a celebration appears — a sheet that just saved gets out of
    /// the way first — and between two of them.
    static let presentDelay: Duration = .milliseconds(650)
    /// Saves in quick succession make one check.
    static let checkDelay: Duration = .seconds(1)

    // MARK: - Presentation

    func enqueue(_ celebration: Celebration) {
        guard queue.enqueue(celebration) else { return }
        if current == nil && advanceTask == nil { scheduleNext() }
    }

    /// The overlay finished (tap, button or its own timer).
    func dismissCurrent() {
        withAnimation(.easeOut(duration: 0.2)) { current = nil }
        scheduleNext()
    }

    private func scheduleNext() {
        advanceTask?.cancel()
        advanceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.presentDelay)
            guard let self, !Task.isCancelled else { return }
            self.advanceTask = nil
            guard self.current == nil, let next = self.queue.next() else { return }
            withAnimation(.easeInOut(duration: 0.25)) { self.current = next }
        }
    }

    // MARK: - Checking

    /// After a save that can earn an achievement (an operation, a budget, a
    /// goal, a contribution, a challenge) and at launch.
    func requestCheck(dataStore: DataStore) {
        #if DEBUG
        // Screenshot runs must not get overlays over every screen.
        if UIHarness.isEnabled { return }
        #endif
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.checkDelay)
            guard let self, !Task.isCancelled else { return }
            // A later request cancels the wait, never a check in flight
            // (its write could land without the overlay).
            Task { await self.runCheck(dataStore: dataStore) }
        }
    }

    private func runCheck(dataStore: DataStore) async {
        if isChecking {
            checkAgain = true
            return
        }
        isChecking = true
        defer { isChecking = false }
        repeat {
            checkAgain = false
            await checkOnce(dataStore: dataStore)
        } while checkAgain
    }

    private func checkOnce(dataStore: DataStore) async {
        // Achievements are a bonus: any failure just waits for the next check.
        guard let userId = try? await SupabaseManager.shared.currentUserId() else { return }
        if catalog.isEmpty {
            catalog = (try? await repo.fetchAll()) ?? []
        }
        guard !catalog.isEmpty,
              let existing = try? await repo.fetchUserAchievements() else { return }
        // Goals live outside DataStore; without them the goal achievements
        // simply aren't reached this time.
        let goals = (try? await SavingsGoalRepository().fetchAll()) ?? []

        let input = AchievementEvaluator.Input(
            userId: userId,
            transactions: dataStore.transactions,
            accounts: dataStore.accounts,
            budgets: dataStore.budgets,
            goals: goals,
            noSpendDays: NoSpendDaysStore.shared.days
        )
        var toShow: [Achievement] = []

        let newly = AchievementEvaluator.newlyUnlocked(achievements: catalog, existing: existing, input: input)
        if !newly.isEmpty {
            do {
                try await repo.unlock(userId: userId, achievementIds: newly.map(\.id))
                toShow += newly
                AnalyticsService.logEvent("achievements_unlocked", params: ["count": newly.count])
            } catch {
                AppLogger.data.warning("Achievement unlock write failed: \(error.localizedDescription)")
            }
        }

        // Unlocked somewhere else and not shown yet.
        let unseen = existing.filter { $0.unlockedAt != nil && !$0.notified }
        if !unseen.isEmpty, (try? await repo.markNotified(ids: unseen.map(\.id))) != nil {
            let ids = Set(unseen.map(\.achievementId))
            toShow += catalog.filter { ids.contains($0.id) && !newly.contains($0) }
        }

        for achievement in CelebrationQueue.burst(toShow) {
            enqueue(.achievement(achievement))
        }
    }
}
