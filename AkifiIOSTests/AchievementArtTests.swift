import XCTest
import UIKit
@testable import AkifiIOS

/// Crafted achievement badges (2026-12-07): the art is decided from the
/// catalogue row alone — tier → silhouette and metal, category → colour,
/// key → glyph (with a per-category fallback, the catalogue is
/// server-driven), series → numeral — and the caption under a locked badge.
final class AchievementArtTests: XCTestCase {

    /// The prod catalogue on 2026-12-07: key, category, tier, condition.
    private static let catalogue: [(key: String, category: AchievementCategory, tier: AchievementTier, type: String, value: Int)] = [
        ("receipt_first", .advanced, .bronze, "count", 1),
        ("receipt_10", .advanced, .silver, "count", 10),
        ("import_first", .advanced, .silver, "count", 1),
        ("shared_account", .advanced, .silver, "count", 1),
        ("invite_friend", .advanced, .bronze, "count", 1),
        ("export_first", .advanced, .bronze, "count", 1),
        ("ai_first_query", .ai, .bronze, "count", 1),
        ("ai_10_queries", .ai, .silver, "count", 10),
        ("ai_voice", .ai, .silver, "boolean", 1),
        ("ai_action", .ai, .silver, "boolean", 1),
        ("budget_under_week", .budgets, .silver, "boolean", 1),
        ("budget_under_month", .budgets, .gold, "boolean", 1),
        ("budget_streak_3", .budgets, .gold, "streak", 3),
        ("budget_all_green", .budgets, .silver, "boolean", 1),
        ("first_transaction", .gettingStarted, .bronze, "count", 1),
        ("first_account", .gettingStarted, .bronze, "count", 1),
        ("first_budget", .gettingStarted, .bronze, "count", 1),
        ("first_savings_goal", .gettingStarted, .bronze, "count", 1),
        ("first_category", .gettingStarted, .bronze, "count", 1),
        ("onboarding_complete", .gettingStarted, .bronze, "boolean", 1),
        ("savings_first_contrib", .savings, .bronze, "boolean", 1),
        ("savings_25", .savings, .silver, "threshold", 25),
        ("savings_50", .savings, .silver, "threshold", 50),
        ("savings_75", .savings, .gold, "threshold", 75),
        ("savings_complete", .savings, .gold, "threshold", 100),
        ("savings_3_goals", .savings, .silver, "count", 3),
        ("night_owl", .secret, .bronze, "boolean", 1),
        ("early_bird", .secret, .bronze, "boolean", 1),
        ("round_number", .secret, .bronze, "boolean", 1),
        ("palindrome_amount", .secret, .bronze, "boolean", 1),
        ("premium_supporter", .secret, .gold, "boolean", 1),
        ("streak_3", .streaks, .bronze, "streak", 3),
        ("streak_7", .streaks, .silver, "streak", 7),
        ("streak_14", .streaks, .silver, "streak", 14),
        ("streak_30", .streaks, .gold, "streak", 30),
        ("streak_60", .streaks, .gold, "streak", 60),
        ("streak_90", .streaks, .diamond, "streak", 90),
        ("streak_365", .streaks, .diamond, "streak", 365),
        ("tx_10", .transactions, .bronze, "count", 10),
        ("tx_50", .transactions, .silver, "count", 50),
        ("tx_100", .transactions, .silver, "count", 100),
        ("tx_500", .transactions, .gold, "count", 500),
        ("tx_1000", .transactions, .diamond, "count", 1000),
        ("spending_down", .wisdom, .gold, "percentage", 10),
        ("savings_rate_20", .wisdom, .gold, "percentage", 20),
        ("no_impulse_week", .wisdom, .silver, "boolean", 1),
        ("all_categorized", .wisdom, .silver, "boolean", 1),
    ]

    private func achievement(_ key: String, category: AchievementCategory = .transactions,
                             tier: AchievementTier = .bronze, type: String = "count", value: Int? = 1) -> Achievement {
        Achievement(
            id: "id-\(key)", key: key, category: category,
            nameRu: key, nameEn: key, descriptionRu: nil, descriptionEn: nil,
            icon: "⭐", tier: tier, points: 10, conditionType: type,
            conditionValue: value, triggerType: nil, isSecret: category == .secret, sortOrder: 0
        )
    }

    // MARK: - Glyphs

    func testEveryCatalogueKeyHasItsOwnSymbolThatExists() {
        XCTAssertEqual(Self.catalogue.count, 47)
        for row in Self.catalogue {
            let mapped = AchievementArt.symbolsByKey[row.key]
            XCTAssertNotNil(mapped, "\(row.key) has no symbol of its own")
            let symbol = AchievementArt.symbol(forKey: row.key, category: row.category)
            XCTAssertNotNil(UIImage(systemName: symbol), "\(row.key) → \(symbol) is not an SF Symbol on this iOS")
        }
    }

    func testEveryMappedSymbolExists() {
        for (key, symbol) in AchievementArt.symbolsByKey {
            XCTAssertNotNil(UIImage(systemName: symbol), "\(key) → \(symbol)")
        }
        XCTAssertNotNil(UIImage(systemName: AchievementArt.secretSymbol))
        XCTAssertNotNil(UIImage(systemName: "sparkle"), "the gold / diamond sparkle")
    }

    func testUnknownKeyFallsBackToItsCategorySymbol() {
        for category in AchievementCategory.allCases {
            let fallback = AchievementArt.fallbackSymbol(for: category)
            XCTAssertNotNil(UIImage(systemName: fallback), "\(category) → \(fallback)")
            XCTAssertEqual(AchievementArt.symbol(forKey: "added_on_the_server_later", category: category), fallback)
        }
        XCTAssertEqual(AchievementArt(achievement("brand_new_streak", category: .streaks)).symbol, "flame.fill")
        XCTAssertEqual(AchievementArt(achievement("brand_new_ai", category: .ai)).symbol, "sparkles")
    }

    func testCategoryFallbacksAreDistinct() {
        let symbols = AchievementCategory.allCases.map(AchievementArt.fallbackSymbol(for:))
        XCTAssertEqual(Set(symbols).count, symbols.count)
    }

    func testSeriesShareOneSymbol() {
        let streaks = ["streak_3", "streak_7", "streak_14", "streak_30", "streak_60", "streak_90", "streak_365"]
        XCTAssertEqual(Set(streaks.compactMap { AchievementArt.symbolsByKey[$0] }), ["flame.fill"])
        let operations = ["tx_10", "tx_50", "tx_100", "tx_500", "tx_1000"]
        XCTAssertEqual(Set(operations.compactMap { AchievementArt.symbolsByKey[$0] }).count, 1)
        let savings = ["savings_25", "savings_50", "savings_75"]
        XCTAssertEqual(Set(savings.compactMap { AchievementArt.symbolsByKey[$0] }).count, 1)
    }

    // MARK: - Tier

    func testShapeAndMetalFollowTheTier() {
        XCTAssertEqual(AchievementArt.silhouette(for: .bronze), .medal)
        XCTAssertEqual(AchievementArt.silhouette(for: .silver), .hexagon)
        XCTAssertEqual(AchievementArt.silhouette(for: .gold), .rosette)
        XCTAssertEqual(AchievementArt.silhouette(for: .diamond), .gem)

        let tiers: [AchievementTier] = [.bronze, .silver, .gold, .diamond]
        XCTAssertEqual(Set(tiers.map { AchievementArt.silhouette(for: $0) }).count, 4)
        XCTAssertEqual(Set(tiers.map { AchievementArt.metal(for: $0).mid.r }).count, 4, "four different metals")

        // Same tier, different category: same shape and rim, other face.
        let gold1 = AchievementArt(achievement("streak_30", category: .streaks, tier: .gold, type: "streak", value: 30))
        let gold2 = AchievementArt(achievement("savings_75", category: .savings, tier: .gold, type: "threshold", value: 75))
        XCTAssertEqual(gold1.silhouette, gold2.silhouette)
        XCTAssertEqual(gold1.metal, gold2.metal)
        XCTAssertNotEqual(gold1.body, gold2.body)
    }

    func testSparkleOnGoldAndDiamondOnly() {
        XCTAssertFalse(AchievementArt(achievement("a", tier: .bronze)).hasSparkle)
        XCTAssertFalse(AchievementArt(achievement("a", tier: .silver)).hasSparkle)
        XCTAssertTrue(AchievementArt(achievement("a", tier: .gold)).hasSparkle)
        XCTAssertTrue(AchievementArt(achievement("a", tier: .diamond)).hasSparkle)
    }

    // MARK: - Category colour

    func testEveryCategoryHasItsOwnColour() {
        let mids = AchievementCategory.allCases.map { AchievementArt.palette(for: $0).mid }
        for (index, mid) in mids.enumerated() {
            for other in mids[(index + 1)...] {
                let distance = abs(mid.r - other.r) + abs(mid.g - other.g) + abs(mid.b - other.b)
                XCTAssertGreaterThan(distance, 0.15, "two categories look alike: \(mid) / \(other)")
            }
        }
    }

    func testWhiteGlyphReadsOnEveryFace() {
        // WCAG 1.4.11: graphics at 3 : 1 against what's around them.
        for category in AchievementCategory.allCases {
            let palette = AchievementArt.palette(for: category)
            let contrast = 1.05 / (palette.mid.luminance + 0.05)
            XCTAssertGreaterThanOrEqual(contrast, 3, "\(category): white on the face is \(contrast) : 1")
            XCTAssertGreaterThan(palette.light.luminance, palette.mid.luminance, "\(category): light at the top-leading corner")
            XCTAssertGreaterThan(palette.mid.luminance, palette.deep.luminance, "\(category): deep at the bottom-trailing corner")
        }
    }

    // MARK: - Numerals

    func testCompactNumbers() {
        XCTAssertEqual(AchievementArt.compact(1).text, "1")
        XCTAssertEqual(AchievementArt.compact(10).text, "10")
        XCTAssertEqual(AchievementArt.compact(100).text, "100")
        XCTAssertEqual(AchievementArt.compact(365).text, "365")
        XCTAssertEqual(AchievementArt.compact(999).text, "999")
        XCTAssertEqual(AchievementArt.compact(1000).text, "1K")
        XCTAssertEqual(AchievementArt.compact(1000), AchievementArt.Numeral(digits: "1", suffix: "K"))
        XCTAssertEqual(AchievementArt.compact(1500).text, "1.5K")
        XCTAssertEqual(AchievementArt.compact(1999).text, "1.9K", "never rounds up")
        XCTAssertEqual(AchievementArt.compact(10_000).text, "10K")
        XCTAssertEqual(AchievementArt.compact(2_000_000).text, "2M")
    }

    func testSeriesShowTheirNumber() {
        XCTAssertEqual(AchievementArt.numeral(conditionType: "count", conditionValue: 10)?.text, "10")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "count", conditionValue: 100)?.text, "100")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "count", conditionValue: 1000)?.text, "1K")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "streak", conditionValue: 7)?.text, "7")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "threshold", conditionValue: 25)?.text, "25%")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "threshold", conditionValue: 25),
                       AchievementArt.Numeral(digits: "25", suffix: "%"))
        XCTAssertEqual(AchievementArt.numeral(conditionType: "percentage", conditionValue: 20)?.text, "20%")
        XCTAssertEqual(AchievementArt.numeral(conditionType: "Count", conditionValue: 50)?.text, "50", "case-insensitive")
    }

    func testOneOffsShowTheGlyphOnly() {
        XCTAssertNil(AchievementArt.numeral(conditionType: "count", conditionValue: 1), "a first time")
        XCTAssertNil(AchievementArt.numeral(conditionType: "boolean", conditionValue: 1))
        XCTAssertNil(AchievementArt.numeral(conditionType: "count", conditionValue: nil))
        XCTAssertNil(AchievementArt.numeral(conditionType: "count", conditionValue: 0))
        XCTAssertNil(AchievementArt.numeral(conditionType: "something_new", conditionValue: 5), "unknown type: glyph only")
    }

    func testCatalogueNumerals() {
        let numerals = Dictionary(uniqueKeysWithValues: Self.catalogue.map {
            ($0.key, AchievementArt.numeral(conditionType: $0.type, conditionValue: $0.value)?.text)
        })
        XCTAssertEqual(numerals["streak_365"], "365")
        XCTAssertEqual(numerals["tx_1000"], "1K")
        XCTAssertEqual(numerals["savings_complete"], "100%")
        XCTAssertEqual(numerals["spending_down"], "10%")
        XCTAssertEqual(numerals["budget_streak_3"], "3")
        XCTAssertEqual(numerals["receipt_10"], "10")
        XCTAssertEqual(numerals["first_transaction"], .some(nil))
        XCTAssertEqual(numerals["ai_voice"], .some(nil))
        XCTAssertEqual(numerals.values.compactMap { $0 }.count, 22, "every series in the catalogue has a number")
    }

    // MARK: - Progress caption

    func testProgressLabelForCounts() {
        XCTAssertEqual(AchievementArt.progressLabel(progress: 3.0 / 7, conditionType: "streak", conditionValue: 7), "3/7")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.3, conditionType: "count", conditionValue: 10), "3/10",
                       "0.3 × 10 is 2.999… in binary")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.42, conditionType: "count", conditionValue: 1000), "420/1000")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.999, conditionType: "count", conditionValue: 7), "6/7",
                       "never rounds up")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0, conditionType: "count", conditionValue: 7), "0/7")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 1.4, conditionType: "count", conditionValue: 7), "7/7")
    }

    func testProgressLabelForPercentages() {
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.4, conditionType: "threshold", conditionValue: 25), "10/25%")
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.5, conditionType: "percentage", conditionValue: 20), "10/20%")
    }

    func testProgressLabelForOneOffs() {
        XCTAssertNil(AchievementArt.progressLabel(progress: 0, conditionType: "boolean", conditionValue: 1))
        XCTAssertNil(AchievementArt.progressLabel(progress: 0, conditionType: "count", conditionValue: 1))
        XCTAssertNil(AchievementArt.progressLabel(progress: 1, conditionType: "boolean", conditionValue: 1))
        XCTAssertEqual(AchievementArt.progressLabel(progress: 0.5, conditionType: "boolean", conditionValue: 1), "50%")
        XCTAssertNil(AchievementArt.progressLabel(progress: .nan, conditionType: "boolean", conditionValue: 1))
    }

    func testPercentRoundsDown() {
        XCTAssertEqual(AchievementArt.percent(0.996), 99)
        XCTAssertEqual(AchievementArt.percent(0.29), 29)
        XCTAssertEqual(AchievementArt.percent(-1), 0)
        XCTAssertEqual(AchievementArt.percent(.infinity), 0)
    }

    // MARK: - Whole art

    func testArtFromAnAchievement() {
        let art = AchievementArt(achievement("tx_1000", category: .transactions, tier: .diamond, type: "count", value: 1000))
        XCTAssertEqual(art.silhouette, .gem)
        XCTAssertEqual(art.metal, AchievementArt.metal(for: .diamond))
        XCTAssertEqual(art.body, AchievementArt.palette(for: .transactions))
        XCTAssertEqual(art.symbol, "list.bullet.rectangle.fill")
        XCTAssertEqual(art.numeral?.text, "1K")
        XCTAssertTrue(art.hasSparkle)

        let welcome = AchievementArt(achievement("onboarding_complete", category: .gettingStarted, type: "boolean"))
        XCTAssertEqual(welcome.silhouette, .medal)
        XCTAssertNil(welcome.numeral)
        XCTAssertEqual(welcome.symbol, "hand.wave.fill")
    }

    @MainActor
    func testEveryTierIsNamedUnderTheShapes() {
        let names = [AchievementTier.bronze, .silver, .gold, .diamond].map(AchievementTierLadder.name(of:))
        XCTAssertEqual(Set(names).count, 4, "four different words")
        XCTAssertFalse(names.contains { $0.isEmpty || $0.hasPrefix("achievements.tier") }, "no raw keys")
    }

    /// iOS 27 drew the bronze and gold faces — circles smaller than the
    /// badge — as frame-sized rounded squares spilling out of the rim. The
    /// circles are arcs now; they stay centred and inside the rim.
    func testRoundFacesSitInsideTheRim() throws {
        let rect = CGRect(x: 0, y: 0, width: 80, height: 80)
        for silhouette in [AchievementArt.Silhouette.medal, .rosette] {
            let face = BadgeGeometry.path(silhouette, part: .face, inset: 0, in: rect).boundingRect
            let radius = 80 * BadgeGeometry.faceRadius(silhouette)
            XCTAssertEqual(face.midX, 40, accuracy: 0.01)
            XCTAssertEqual(face.midY, 40, accuracy: 0.01)
            XCTAssertEqual(face.width, radius * 2, accuracy: 0.01)
            XCTAssertEqual(face.height, radius * 2, accuracy: 0.01)
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("AkifiIOS/Views/Achievements/AchievementBadgeArt.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("Path(ellipseIn:"), "an ellipse Shape renders wrong on iOS 27 — build circles from arcs")
    }
}
