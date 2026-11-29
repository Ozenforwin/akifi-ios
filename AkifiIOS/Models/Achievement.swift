import Foundation

struct Achievement: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let key: String
    var category: AchievementCategory
    var nameRu: String
    var nameEn: String
    var descriptionRu: String?
    var descriptionEn: String?
    var icon: String
    var tier: AchievementTier
    var points: Int
    var conditionType: String
    var conditionValue: Int?
    var triggerType: String?
    var isSecret: Bool
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id, key, category
        case nameRu = "name_ru"
        case nameEn = "name_en"
        case descriptionRu = "description_ru"
        case descriptionEn = "description_en"
        case icon, tier, points
        case conditionType = "condition_type"
        case conditionValue = "condition_value"
        case triggerType = "trigger_type"
        case isSecret = "is_secret"
        case sortOrder = "sort_order"
    }

    /// In the language the user chose in the app (`AppLanguage`), not the
    /// system's — the catalogue has Russian and English only, so Spanish
    /// reads English.
    var localizedName: String {
        Self.pick(ru: nameRu, en: nameEn, language: AppLanguage.code)
    }

    var localizedDescription: String? {
        let ru = descriptionRu.flatMap { $0.isEmpty ? nil : $0 }
        let en = descriptionEn.flatMap { $0.isEmpty ? nil : $0 }
        if AppLanguage.code == "ru" { return ru ?? en }
        return en ?? ru
    }

    nonisolated static func pick(ru: String, en: String, language: String) -> String {
        language == "ru" ? ru : en
    }
}

enum AchievementCategoryLabel {
    /// Filter chip titles in «Достижения» — words, not emoji only.
    static func title(_ category: AchievementCategory) -> String {
        switch category {
        case .gettingStarted: String(localized: "achievements.category.gettingStarted")
        case .streaks: String(localized: "achievements.category.streaks")
        case .transactions: String(localized: "achievements.category.transactions")
        case .budgets: String(localized: "achievements.category.budgets")
        case .savings: String(localized: "achievements.category.savings")
        case .ai: String(localized: "achievements.category.ai")
        case .advanced: String(localized: "achievements.category.advanced")
        case .wisdom: String(localized: "achievements.category.wisdom")
        case .secret: String(localized: "achievements.category.secret")
        }
    }
}

enum AchievementCategory: String, Codable, Sendable, CaseIterable {
    case gettingStarted = "getting_started"
    case streaks, transactions, budgets, savings, ai, advanced, wisdom, secret
}

enum AchievementTier: String, Codable, Sendable {
    case bronze, silver, gold, diamond
}

struct UserAchievement: Codable, Identifiable, Sendable {
    let id: String
    let userId: String
    let achievementId: String
    let unlockedAt: String?
    var progress: Double
    var notified: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case achievementId = "achievement_id"
        case unlockedAt = "unlocked_at"
        case progress, notified
    }
}
