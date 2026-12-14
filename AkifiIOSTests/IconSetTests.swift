import SwiftUI
import XCTest
@testable import AkifiIOS

/// Settings → «Иконки»: the drawn icon sets (`IconSet`).
final class IconSetTests: XCTestCase {

    private static let drawn: [IconSet] = [.line, .solid, .volume]
    /// What the app itself offers or draws, besides what people typed.
    private static var offered: [String] {
        CategoryPalette.icons + AccountFormView.icons + SavingsGoalFormView.icons
            + [ChallengeType.noCafe, .roundUp, .weeklyAmount, .categoryLimit].map(\.icon)
            + ["📦", "📊", "💸", "🧾", "💳"]
    }

    // MARK: - Pictures

    /// A missing picture is an empty square, not an error.
    func test_everyCatalogueIcon_hasAPictureInEverySet() {
        for emoji in IconCatalog.glyphs.keys {
            for set in Self.drawn {
                guard let asset = set.asset(for: emoji) else { XCTFail("\(emoji) \(set)"); continue }
                XCTAssertNotNil(UIImage(named: asset), "\(emoji) → \(asset)")
            }
        }
    }

    func test_everyOfferedIcon_isDrawn() {
        for emoji in Self.offered {
            XCTAssertNotNil(IconSet.line.asset(for: emoji), emoji)
        }
    }

    /// Two choices of one picker must not look the same in a drawn set.
    func test_pickers_haveNoLookalikes() {
        for icons in [CategoryPalette.icons, AccountFormView.icons, SavingsGoalFormView.icons] {
            for set in Self.drawn {
                let assets = icons.compactMap { set.asset(for: $0) }
                XCTAssertEqual(Set(assets).count, icons.count, "\(set)")
            }
        }
    }

    func test_emojiSet_andUnknownIcons_stayEmoji() {
        XCTAssertNil(IconSet.emoji.asset(for: "🛒"))
        for set in Self.drawn {
            for icon in ["🧿", "", " ", "A", "₿"] { XCTAssertNil(set.asset(for: icon), icon) }
        }
    }

    // MARK: - Spelling of an emoji

    func test_key_ignoresVariationMark_skinTone_andSpaces() {
        XCTAssertEqual(IconSet.key(for: "✈️"), IconSet.key(for: "✈"))
        XCTAssertNotNil(IconSet.key(for: "✈"))
        XCTAssertEqual(IconSet.key(for: " 🛒 "), "🛒")
        let plain = IconCatalog.glyphs.keys.contains("💇")
        XCTAssertTrue(plain)
        XCTAssertEqual(IconSet.key(for: "💇🏽"), "💇")
        // «woman getting a haircut» isn't listed — its first emoji is.
        XCTAssertEqual(IconSet.key(for: "💇🏽‍♀️"), "💇")
    }

    func test_catalogueKeys_areAlreadyNormalised() {
        for key in IconCatalog.glyphs.keys { XCTAssertEqual(IconSet.key(for: key), key) }
    }

    // MARK: - Colours

    func test_outline_isVisibleOnItsTile_lightAndDark() {
        for (hex, _) in CategoryPalette.colors {
            let base = SRGBColor(hex: hex)!
            for (dark, card) in [(false, SRGBColor(r: 1, g: 1, b: 1)), (true, SRGBColor(hex: "#1C1C1E")!)] {
                let tile = card.mixed(with: base, 0.15)
                let contrast = IconInk.lineColor(base, dark: dark).contrast(with: tile)
                XCTAssertGreaterThanOrEqual(contrast, IconInk.glyphContrast - 0.05, "\(hex) dark=\(dark)")
            }
        }
    }

    func test_solidTile_carriesWhite_evenForYellowAndWhite() {
        let white = SRGBColor(r: 1, g: 1, b: 1)
        for hex in CategoryPalette.colors.map(\.hex) + ["#FFFFFF", "#FFFF00", "#000000"] {
            let contrast = IconInk.solidColor(SRGBColor(hex: hex)!).contrast(with: white)
            XCTAssertGreaterThanOrEqual(contrast, IconInk.solidContrast - 0.05, hex)
        }
    }

    // MARK: - Text only

    func test_title_keepsTheEmoji_onlyInTheEmojiSet() {
        XCTAssertEqual(IconSet.emoji.title("💳", "Тинькофф"), "💳 Тинькофф")
        for set in Self.drawn { XCTAssertEqual(set.title("💳", "Тинькофф"), "Тинькофф") }
    }

    @MainActor
    func test_menuPicture_existsInDrawnSetsOnly() {
        XCTAssertNil(IconMenuImage.image(for: "🛒", in: .emoji, hex: "#60A5FA", dark: false))
        for set in Self.drawn {
            XCTAssertNotNil(IconMenuImage.image(for: "🛒", in: set, hex: "#60A5FA", dark: false))
            XCTAssertNil(IconMenuImage.image(for: "🧿", in: set, hex: "#60A5FA", dark: false))
        }
    }

    // MARK: - Choice

    func test_stored_unknownValueIsEmoji() {
        let defaults = WidgetSettings.defaults
        let before = defaults.string(forKey: IconSet.storageKey)
        defer { defaults.set(before, forKey: IconSet.storageKey) }
        defaults.removeObject(forKey: IconSet.storageKey)
        XCTAssertEqual(IconSet.stored, .emoji)
        defaults.set("retired", forKey: IconSet.storageKey)
        XCTAssertEqual(IconSet.stored, .emoji)
        defaults.set("volume", forKey: IconSet.storageKey)
        XCTAssertEqual(IconSet.stored, .volume)
    }

    func test_titles_areTranslated() {
        for language in ["ru", "en", "es"] {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { XCTFail(language); continue }
            for key in IconSet.allCases.map(\.titleKey) + ["settings.icons", "settings.icons.footer"] {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: key, table: nil), key, "\(language) \(key)")
            }
        }
    }

    func test_samples_preferOwnCategories_withoutRepeats() {
        func category(_ icon: String, _ color: String) -> AkifiIOS.Category {
            AkifiIOS.Category(id: UUID().uuidString, userId: "u", name: icon, icon: icon, color: color, type: .expense, isActive: true, createdAt: nil)
        }
        let samples = IconSetPickerView.samples(from: [
            category("🧿", "#000000"), category("🐕", "#111111"), category("🐕", "#222222"),
        ])
        XCTAssertEqual(samples.count, 6)
        XCTAssertEqual(samples.first, .init(icon: "🐕", hex: "#111111"))
        XCTAssertFalse(samples.contains { $0.icon == "🧿" })
        XCTAssertEqual(Set(samples.map(\.icon)).count, 6)
    }

    // MARK: - Source guard

    /// A stored icon written as plain text ignores the setting. Everything
    /// goes through `EntityIcon`, `EntityIconTile`, `EntityLabel` or
    /// `iconSet.title`; the files below draw emoji that aren't anybody's
    /// category, account or goal.
    func test_views_neverDrawAStoredIconAsText() throws {
        let allowed: Set<String> = [
            "JournalNoteFormView.swift", "JournalNoteDetailView.swift", "JournalNoteCardView.swift",  // moods
            "EvidenceCardView.swift", "QuickPromptsView.swift",                                       // assistant
            "TutorialView.swift", "WelcomeDesign.swift",                                              // samples
            "SkillTreeView.swift", "StreakMilestoneView.swift", "LevelUpView.swift",                  // badges
            "InvestmentHoldingFormView.swift",
        ]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let pattern = try NSRegularExpression(
            pattern: #"Text\((verbatim: )?[A-Za-z_.?$0-9]*(icon|emoji)(\)| \?\?)|\\\([A-Za-z_.?$0-9]*\.(icon|emoji)\)"#,
            options: .caseInsensitive
        )
        var seen = 0
        for folder in ["AkifiIOS/Views", "AkifiIOS/ViewModels"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                seen += 1
                guard !allowed.contains(url.lastPathComponent) else { continue }
                for (number, line) in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").enumerated()
                where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !line.contains("title(") && !line.contains("EntityLabel") {
                    let range = NSRange(line.startIndex..., in: line)
                    XCTAssertNil(pattern.firstMatch(in: line, range: range), "\(url.lastPathComponent):\(number + 1) \(line)")
                }
            }
        }
        XCTAssertGreaterThan(seen, 100)
    }
}
