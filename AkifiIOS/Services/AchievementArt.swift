import Foundation

// Achievement badges, crafted (2026-12-07, Vladimir: «значки достижений
// сейчас выглядят супер просто»). Every badge is drawn from its catalogue
// row alone — the catalogue is server-driven, so nothing here may depend on
// a fixed list:
//
// | Part | Carries | Rule |
// |---|---|---|
// | Silhouette | tier | bronze = round medal, silver = rounded hexagon, gold = scalloped rosette, diamond = faceted gem |
// | Rim | tier | a bevelled ring in the tier's metal (copper, steel, warm gold, ice) |
// | Body | category | a three-stop gradient, light at the top-leading corner |
// | Glyph | key | a white SF Symbol per key; unknown keys get their category's symbol |
// | Numeral | series | a series (7-day streak, 100 operations, 25 % of a goal) shows its number large, the glyph small above it |
//
// Pure and `Sendable`; `AchievementBadgeArt` draws it,
// `AchievementArtTests` pins it.

struct AchievementArt: Equatable, Sendable {

    enum Silhouette: String, CaseIterable, Equatable, Sendable {
        /// Bronze: a round medal.
        case medal
        /// Silver: a pointy-top hexagon with rounded corners.
        case hexagon
        /// Gold: a scalloped seal around a round face.
        case rosette
        /// Diamond: an octagon cut into facets around a flat table.
        case gem
    }

    /// A diagonal gradient: `light` at the top-leading corner, `mid` in the
    /// centre (where the glyph sits — dark enough for white on it),
    /// `deep` at the bottom-trailing corner.
    struct Gradient: Equatable, Sendable {
        var light: SRGBColor
        var mid: SRGBColor
        var deep: SRGBColor

        init(_ light: String, _ mid: String, _ deep: String) {
            self.light = SRGBColor(hex: light) ?? SRGBColor(r: 0.5, g: 0.5, b: 0.5)
            self.mid = SRGBColor(hex: mid) ?? SRGBColor(r: 0.5, g: 0.5, b: 0.5)
            self.deep = SRGBColor(hex: deep) ?? SRGBColor(r: 0.5, g: 0.5, b: 0.5)
        }
    }

    /// The big number of a series: «7», «1K», «25%». The suffix is drawn
    /// smaller than the digits.
    struct Numeral: Equatable, Sendable {
        var digits: String
        var suffix: String = ""

        var text: String { digits + suffix }
    }

    let silhouette: Silhouette
    /// Rim: the tier's metal.
    let metal: Gradient
    /// Face: the category's colour.
    let body: Gradient
    /// SF Symbol name.
    let symbol: String
    let numeral: Numeral?
    /// A small ✦ on gold and diamond.
    let hasSparkle: Bool

    init(_ achievement: Achievement) {
        self.init(
            key: achievement.key,
            category: achievement.category,
            tier: achievement.tier,
            conditionType: achievement.conditionType,
            conditionValue: achievement.conditionValue
        )
    }

    init(key: String, category: AchievementCategory, tier: AchievementTier,
         conditionType: String, conditionValue: Int?) {
        silhouette = Self.silhouette(for: tier)
        metal = Self.metal(for: tier)
        body = Self.palette(for: category)
        symbol = Self.symbol(forKey: key, category: category)
        numeral = Self.numeral(conditionType: conditionType, conditionValue: conditionValue)
        hasSparkle = tier == .gold || tier == .diamond
    }

    // MARK: - Tier

    nonisolated static func silhouette(for tier: AchievementTier) -> Silhouette {
        switch tier {
        case .bronze: .medal
        case .silver: .hexagon
        case .gold: .rosette
        case .diamond: .gem
        }
    }

    nonisolated static func metal(for tier: AchievementTier) -> Gradient {
        switch tier {
        case .bronze: Gradient("#F7C9A1", "#C27A45", "#7A3F1C")   // copper
        case .silver: Gradient("#FBFCFE", "#B9C3CF", "#687586")   // steel
        case .gold: Gradient("#FFF2B3", "#F0B429", "#A3640C")     // warm gold
        case .diamond: Gradient("#FFFFFF", "#B8ECFF", "#6C9FE6")  // ice, a blue-violet foot
        }
    }

    // MARK: - Category

    /// Every `mid` holds white at 3 : 1 or better (WCAG 1.4.11, graphics),
    /// in light and dark mode alike — the badge is its own background.
    nonisolated static func palette(for category: AchievementCategory) -> Gradient {
        switch category {
        case .streaks: Gradient("#FDA74A", "#EA580C", "#B4231C")        // orange → red
        case .transactions: Gradient("#5CC8FA", "#2F7CF0", "#1E3FA8")   // sky → blue
        case .budgets: Gradient("#5EE3A1", "#16A34A", "#14532D")        // mint → green
        case .savings: Gradient("#4FE0CC", "#0D9488", "#155E75")        // teal → deep cyan
        case .ai: Gradient("#B79CFF", "#7C3AED", "#3B2BB8")             // violet → indigo
        case .advanced: Gradient("#9AA3FA", "#5B64B0", "#2C3550")       // indigo → slate
        // Amber → olive, green enough not to melt into the gold rim most
        // wisdom badges wear.
        case .wisdom: Gradient("#D8C64C", "#6B8E23", "#2F4214")
        case .gettingStarted: Gradient("#7EEBFB", "#0A94C8", "#1D5FB8") // cyan → azure
        case .secret: Gradient("#8C6CF0", "#3E2A8F", "#120F33")         // purple → midnight
        }
    }

    // MARK: - Glyph

    /// One symbol per catalogue key (prod, 47 rows on 2026-12-07). A series
    /// shares its symbol, so its badges read as a family. Symbols exist on
    /// iOS 18, the deployment target (`AchievementArtTests`).
    nonisolated static let symbolsByKey: [String: String] = [
        // Getting started
        "first_transaction": "square.and.pencil",
        "first_account": "creditcard.fill",
        "first_budget": "calendar",
        "first_savings_goal": "star.fill",
        "first_category": "folder.fill",
        "onboarding_complete": "hand.wave.fill",
        // Streaks
        "streak_3": "flame.fill",
        "streak_7": "flame.fill",
        "streak_14": "flame.fill",
        "streak_30": "flame.fill",
        "streak_60": "flame.fill",
        "streak_90": "flame.fill",
        "streak_365": "flame.fill",
        // Transactions
        "tx_10": "list.bullet.rectangle.fill",
        "tx_50": "list.bullet.rectangle.fill",
        "tx_100": "list.bullet.rectangle.fill",
        "tx_500": "list.bullet.rectangle.fill",
        "tx_1000": "list.bullet.rectangle.fill",
        // Budgets
        "budget_under_week": "calendar.badge.checkmark",
        "budget_under_month": "chart.pie.fill",
        "budget_streak_3": "target",
        "budget_all_green": "checkmark.shield.fill",
        // Savings
        "savings_first_contrib": "banknote.fill",
        "savings_25": "chart.line.uptrend.xyaxis",
        "savings_50": "chart.line.uptrend.xyaxis",
        "savings_75": "chart.line.uptrend.xyaxis",
        "savings_complete": "flag.checkered",
        "savings_3_goals": "star.fill",
        // AI
        "ai_first_query": "sparkles",
        "ai_10_queries": "text.bubble.fill",
        "ai_voice": "waveform",
        "ai_action": "wand.and.stars",
        // Advanced
        "receipt_first": "doc.text.viewfinder",
        "receipt_10": "doc.text.viewfinder",
        "import_first": "square.and.arrow.down.fill",
        "export_first": "square.and.arrow.up.fill",
        "shared_account": "person.2.fill",
        "invite_friend": "person.badge.plus",
        // Wisdom
        "spending_down": "chart.line.downtrend.xyaxis",
        "savings_rate_20": "tray.and.arrow.down.fill",
        "no_impulse_week": "figure.mind.and.body",
        "all_categorized": "square.grid.2x2.fill",
        // Secret
        "night_owl": "moon.stars.fill",
        "early_bird": "sunrise.fill",
        "round_number": "number",
        "palindrome_amount": "arrow.left.arrow.right",
        "premium_supporter": "crown.fill",
    ]

    /// For a key the app doesn't know yet (the catalogue is server-driven).
    nonisolated static func fallbackSymbol(for category: AchievementCategory) -> String {
        switch category {
        case .gettingStarted: "flag.fill"
        case .streaks: "flame.fill"
        case .transactions: "list.bullet.rectangle.fill"
        case .budgets: "chart.pie.fill"
        case .savings: "target"
        case .ai: "sparkles"
        case .advanced: "gearshape.2.fill"
        case .wisdom: "lightbulb.fill"
        case .secret: "sparkle"
        }
    }

    nonisolated static func symbol(forKey key: String, category: AchievementCategory) -> String {
        symbolsByKey[key] ?? fallbackSymbol(for: category)
    }

    /// Shown instead of the glyph on a secret badge not earned yet.
    nonisolated static let secretSymbol = "questionmark"

    // MARK: - Numeral

    /// Condition types whose value is a count of something.
    nonisolated static let countTypes: Set<String> = ["count", "streak"]
    /// Condition types whose value is a percentage.
    nonisolated static let percentTypes: Set<String> = ["threshold", "percentage"]

    /// The number a series badge shows; nil for a one-off (a first time,
    /// a yes / no condition, a value of 1).
    nonisolated static func numeral(conditionType: String, conditionValue: Int?) -> Numeral? {
        guard let value = conditionValue, value > 1 else { return nil }
        let type = conditionType.lowercased()
        if percentTypes.contains(type) { return Numeral(digits: String(value), suffix: "%") }
        if countTypes.contains(type) { return compact(value) }
        return nil
    }

    /// 7 → «7», 1000 → «1K», 1500 → «1.5K», 2 000 000 → «2M». Never rounds
    /// up: a badge must not promise more than its condition.
    nonisolated static func compact(_ value: Int) -> Numeral {
        let magnitude = abs(value)
        let sign = value < 0 ? "-" : ""
        for (unit, suffix) in [(1_000_000, "M"), (1_000, "K")] where magnitude >= unit {
            let tenths = magnitude * 10 / unit
            let digits = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
            return Numeral(digits: sign + digits, suffix: suffix)
        }
        return Numeral(digits: String(value))
    }

    // MARK: - Progress

    /// The caption beside the progress bar of a locked badge: «3/7» for a
    /// count, «10/25%» for a percentage, «40%» for a one-off that reports
    /// partial progress; nil when there is nothing to say (a yes / no
    /// condition not met yet).
    nonisolated static func progressLabel(progress: Double, conditionType: String, conditionValue: Int?) -> String? {
        let fraction = min(max(progress.isFinite ? progress : 0, 0), 1)
        let type = conditionType.lowercased()
        if let target = conditionValue, target > 1 {
            let current = reached(fraction, of: target)
            if percentTypes.contains(type) { return "\(current)/\(target)%" }
            if countTypes.contains(type) { return "\(current)/\(target)" }
        }
        guard fraction > 0, fraction < 1 else { return nil }
        return "\(percent(fraction))%"
    }

    /// Whole units reached of `target` — never rounded up (6.99 of 7 is 6).
    nonisolated static func reached(_ fraction: Double, of target: Int) -> Int {
        let value = min(max(fraction, 0), 1) * Double(target)
        // A hair of slack: 0.3 × 10 is 2.9999999999999996 in binary.
        return min(Int((value + 1e-9).rounded(.down)), target)
    }

    /// 0…1 → whole percent, rounded down (99.6 % is not done).
    nonisolated static func percent(_ fraction: Double) -> Int {
        let value = min(max(fraction.isFinite ? fraction : 0, 0), 1) * 100
        return Int((value + 1e-9).rounded(.down))
    }
}
