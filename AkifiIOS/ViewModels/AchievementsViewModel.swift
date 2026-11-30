import Foundation

// MARK: - Level System

struct LevelInfo {
    let level: Int
    let name: String
    let currentXP: Int
    let nextLevelXP: Int
    let progress: Double // 0.0–1.0

    static let thresholds = [0, 50, 150, 350, 600, 1000, 1500, 2500, 4000, 6000]

    static let names: [String] = [
        String(localized: "level.novice"),
        String(localized: "level.apprentice"),
        String(localized: "level.financier"),
        String(localized: "level.expert"),
        String(localized: "level.master"),
        String(localized: "level.guru"),
        String(localized: "level.legend"),
        String(localized: "level.titan"),
        String(localized: "level.champion"),
        String(localized: "level.tycoon"),
    ]

    static func from(totalPoints: Int) -> LevelInfo {
        var level = 1
        for (i, threshold) in thresholds.enumerated() {
            if totalPoints >= threshold { level = i + 1 }
        }
        level = min(level, thresholds.count)

        let currentThreshold = level <= thresholds.count ? thresholds[level - 1] : thresholds.last!
        let nextThreshold = level < thresholds.count ? thresholds[level] : thresholds.last! + 2000
        let xpInLevel = totalPoints - currentThreshold
        let xpNeeded = nextThreshold - currentThreshold
        let progress = xpNeeded > 0 ? min(Double(xpInLevel) / Double(xpNeeded), 1.0) : 1.0

        return LevelInfo(
            level: level,
            name: level <= names.count ? names[level - 1] : names.last!,
            currentXP: totalPoints,
            nextLevelXP: nextThreshold,
            progress: progress
        )
    }
}

// MARK: - ViewModel

@Observable @MainActor
final class AchievementsViewModel {
    var achievements: [Achievement] = []
    var userAchievements: [UserAchievement] = []
    var isLoading = false
    /// The first load came back (or failed): until then the screen is a
    /// skeleton, not «Уровень 1 · 0 очков» (device feedback 2026-11-29).
    private(set) var hasLoaded = false
    var error: String?
    var selectedCategory: AchievementCategory?

    private let repo = AchievementRepository()

    var totalPoints: Int {
        unlockedAchievements.reduce(0) { $0 + $1.achievement.points }
    }

    var levelInfo: LevelInfo {
        LevelInfo.from(totalPoints: totalPoints)
    }

    var unlockedCount: Int {
        unlockedAchievements.count
    }

    var unlockedAchievements: [(achievement: Achievement, userAchievement: UserAchievement)] {
        achievements.compactMap { achievement in
            guard let ua = userAchievements.first(where: { $0.achievementId == achievement.id }),
                  ua.unlockedAt != nil else { return nil }
            return (achievement, ua)
        }
    }

    var filteredAchievements: [Achievement] {
        guard let category = selectedCategory else { return achievements }
        return achievements.filter { $0.category == category }
    }

    func isUnlocked(_ achievement: Achievement) -> Bool {
        userAchievements.contains { $0.achievementId == achievement.id && $0.unlockedAt != nil }
    }

    func progress(for achievement: Achievement) -> Double {
        userAchievements.first { $0.achievementId == achievement.id }?.progress ?? 0
    }

    /// Server timestamp of the unlock, nil while locked.
    func unlockedAt(_ achievement: Achievement) -> String? {
        userAchievements.first { $0.achievementId == achievement.id }?.unlockedAt
    }

    func load() async {
        isLoading = true
        error = nil
        do {
            async let a = repo.fetchAll()
            async let ua = repo.fetchUserAchievements()
            achievements = try await a
            userAchievements = try await ua
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
        hasLoaded = true
    }

    /// Badges in the grid's shape while the first load runs.
    static let skeletonBadges: [Achievement] = (0..<9).map { index in
        Achievement(
            id: "skeleton-\(index)", key: "skeleton", category: AchievementCategory.allCases[0],
            nameRu: "Достижение", nameEn: "Achievement", descriptionRu: nil, descriptionEn: nil,
            icon: "⭐", tier: .bronze, points: 10, conditionType: "", conditionValue: nil,
            triggerType: nil, isSecret: false, sortOrder: index
        )
    }
}
