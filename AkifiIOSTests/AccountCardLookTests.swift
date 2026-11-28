import XCTest
import SwiftUI
@testable import AkifiIOS

/// Account card «Насыщенность» and «Текстура» (accounts.card_tint /
/// card_texture, migration 20261128120000): from the light wash to the full
/// colour, text always readable.
final class AccountCardLookTests: XCTestCase {

    /// The colours the account form offers (`AccountFormView.colors`), the
    /// form's default, and a few a user can't pick but rows can carry.
    private let colors = [
        "#4ADE80", "#60A5FA", "#F472B6", "#FBBF24", "#A78BFA",
        "#FB923C", "#F87171", "#34D399", "#38BDF8", "#C084FC",
        "#FFFFFF", "#000000", "#FFFF00", "#1E293B",
    ]
    private let backdrops: [AccountCardLook.Backdrop] = [.light, .dark]

    // MARK: Default look

    func testNoTintAndNoTextureIsTheCardAsItWas() {
        for tint in [nil, 0] as [Int?] {
            let look = AccountCardLook(colorHex: "#60A5FA", tint: tint, texture: nil)
            XCTAssertTrue(look.isDefault)
            XCTAssertEqual(look.strength, 0)
            let g = look.gradient
            // Same wash as `.akifiCard(tint:)` draws.
            XCTAssertEqual(g.startOpacity, CardStyle.tintWash.start, accuracy: 1e-9)
            XCTAssertEqual(g.endOpacity, CardStyle.tintWash.end, accuracy: 1e-9)
            XCTAssertEqual(g.start, look.color)
            XCTAssertEqual(g.end, look.color)
        }
        XCTAssertFalse(AccountCardLook(colorHex: "#60A5FA", tint: 0, texture: "dots").isDefault)
        XCTAssertFalse(AccountCardLook(colorHex: "#60A5FA", tint: 1, texture: nil).isDefault)
    }

    func testStrengthIsClampedAndATintOutOfRangeNeverBreaksTheCard() {
        XCTAssertEqual(AccountCardLook(colorHex: "#60A5FA", tint: 250, texture: nil).strength, 1)
        XCTAssertEqual(AccountCardLook(colorHex: "#60A5FA", tint: -4, texture: nil).strength, 0)
        XCTAssertEqual(AccountCardLook(colorHex: "#60A5FA", tint: 40, texture: nil).strength, 0.4, accuracy: 1e-9)
        // A malformed colour still draws (the form's default violet).
        XCTAssertNotNil(AccountCardLook(colorHex: "nope", tint: 100, texture: nil).gradient)
    }

    // MARK: Full colour

    func testFullStrengthFillsTheCardDeepEnoughForWhiteText() {
        for hex in colors {
            let look = AccountCardLook(colorHex: hex, tint: 100, texture: nil)
            let g = look.gradient
            XCTAssertEqual(g.startOpacity, 1, accuracy: 1e-9)
            XCTAssertEqual(g.endOpacity, 1, accuracy: 1e-9)
            for backdrop in backdrops {
                let ink = look.ink(over: backdrop)
                // Opaque: the backdrop no longer matters.
                XCTAssertGreaterThanOrEqual(ink.contrast, AccountCardLook.contrastTarget, "\(hex) \(backdrop)")
                XCTAssertEqual(look.textShadow(over: backdrop), 0, "\(hex) \(backdrop)")
            }
            // Coloured cards get white text, as in the reference app —
            // except a colour that is already black.
            if hex != "#000000" {
                XCTAssertTrue(look.ink(over: .light).isLight, hex)
            }
        }
    }

    func testFullColourKeepsTheHueAndDarkensOnlyAsMuchAsNeeded() {
        // Already dark enough for white text: untouched.
        let navy = AccountCardLook(colorHex: "#1E293B", tint: 100, texture: nil)
        XCTAssertEqual(navy.fullColor, navy.color)
        // A light amber is darkened (into a gold card), never inverted:
        // the channels keep their order.
        let amber = AccountCardLook(colorHex: "#FBBF24", tint: 100, texture: nil)
        let full = amber.fullColor
        XCTAssertLessThan(full.luminance, amber.color.luminance)
        XCTAssertGreaterThan(full.r, full.g)
        XCTAssertGreaterThan(full.g, full.b)
        // Not darker than it takes: just under the margin-adjusted target.
        let contrast = AccountCoverScrim.contrastRatio(1, full.luminance)
        XCTAssertLessThan(contrast, AccountCardLook.contrastTarget * AccountCardLook.margin * 1.15)
    }

    // MARK: Every slider position

    func testTextIsReadableAtEverySliderPosition() {
        for hex in colors {
            for tint in 0...100 {
                let look = AccountCardLook(colorHex: hex, tint: tint, texture: "dots")
                for backdrop in backdrops {
                    let ink = look.ink(over: backdrop)
                    let shadow = look.textShadow(over: backdrop)
                    if ink.contrast >= AccountCardLook.contrastTarget {
                        XCTAssertEqual(shadow, 0, "\(hex) \(tint) \(backdrop)")
                    } else {
                        // Only white text can fall short (black is chosen
                        // only when it reaches the target), and then by
                        // little, with a shadow under it.
                        XCTAssertTrue(ink.isLight, "\(hex) \(tint) \(backdrop)")
                        XCTAssertGreaterThan(ink.contrast, 3.5, "\(hex) \(tint) \(backdrop)")
                        XCTAssertGreaterThan(shadow, 0, "\(hex) \(tint) \(backdrop)")
                    }
                }
            }
        }
    }

    func testTheWashKeepsTheSystemTextColours() {
        // Strength 0 keeps black text in light mode and white in dark —
        // what `.primary` gave the tinted card.
        for hex in colors where hex != "#000000" && hex != "#1E293B" {
            let look = AccountCardLook(colorHex: hex, tint: 0, texture: nil)
            XCTAssertFalse(look.ink(over: .light).isLight, hex)
        }
        for hex in colors where hex != "#FFFFFF" && hex != "#FFFF00" {
            let look = AccountCardLook(colorHex: hex, tint: 0, texture: nil)
            XCTAssertTrue(look.ink(over: .dark).isLight, hex)
        }
    }

    func testTheColourDeepensSteadilyAlongTheSlider() {
        for hex in colors where hex != "#000000" {
            var previous = -1.0
            for tint in stride(from: 0, through: 100, by: 10) {
                let look = AccountCardLook(colorHex: hex, tint: tint, texture: nil)
                let start = look.gradient.startOpacity
                XCTAssertGreaterThan(start, previous, "\(hex) \(tint)")
                previous = start
            }
        }
    }

    // MARK: Texture

    func testTextureKeys() {
        XCTAssertEqual(AccountCardLook(colorHex: "#60A5FA", tint: 0, texture: "waves").texture, .waves)
        XCTAssertNil(AccountCardLook(colorHex: "#60A5FA", tint: 0, texture: nil).texture)
        // A key from a newer app draws nothing (but the account keeps it).
        XCTAssertNil(AccountCardLook(colorHex: "#60A5FA", tint: 0, texture: "holo_foil").texture)
        // Every key fits the database check `^[a-z][a-z0-9_]{0,23}$`.
        let pattern = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{0,23}$")
        for texture in AccountCardTexture.allCases {
            let key = texture.rawValue
            XCTAssertNotNil(pattern.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)), key)
        }
    }

    func testEveryTextureHasANameInAllThreeLanguages() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.main.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Self.sourceCatalog())
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try XCTUnwrap(json?["strings"] as? [String: Any])
        let keys = AccountCardTexture.allCases.map(\.titleKey) + ["account.card.texture.none"]
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for lang in ["ru", "en", "es"] {
                XCTAssertNotNil(localizations[lang], "\(key) \(lang)")
            }
        }
    }

    private static func sourceCatalog() -> URL? {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkifiIOS/Localization/Localizable.xcstrings")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Palette

    @MainActor
    func testPaletteFollowsTheInk() {
        let wash = AccountCardLook(colorHex: "#60A5FA", tint: nil, texture: "dots")
        // The wash keeps the system colours (`.tinted`).
        XCTAssertEqual(AccountCardPalette.forLook(wash, scheme: .light).primary, Color.primary)
        let full = AccountCardLook(colorHex: "#60A5FA", tint: 100, texture: nil)
        let palette = AccountCardPalette.forLook(full, scheme: .light)
        XCTAssertEqual(palette.primary, Color.white)
        // Income / expense in the ink — green or red on a green or red card
        // would not read.
        XCTAssertEqual(palette.income, Color.white)
        XCTAssertEqual(palette.expense, Color.white)
    }

    // MARK: Account row

    func testAccountDecodesTheLookTolerantly() throws {
        func decode(_ extra: String) throws -> Account {
            let json = """
            {"id":"a","user_id":"u","name":"Card","icon":"💳","color":"#60A5FA","initial_balance":10,"currency":"rub"\(extra)}
            """
            return try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        }
        let plain = try decode("")
        XCTAssertNil(plain.cardTint)
        XCTAssertNil(plain.cardTexture)
        XCTAssertTrue(plain.cardLook.isDefault)

        let styled = try decode(#","card_tint":70,"card_texture":"grain""#)
        XCTAssertEqual(styled.cardTint, 70)
        XCTAssertEqual(styled.cardTexture, "grain")
        XCTAssertEqual(styled.cardLook.texture, .grain)

        let odd = try decode(#","card_tint":"x","card_texture":"""#)
        XCTAssertNil(odd.cardTint)
        XCTAssertNil(odd.cardTexture)

        XCTAssertNil(try decode(#","card_tint":101"#).cardTint)

        // Round trip through the local cache.
        let data = try JSONEncoder().encode(styled)
        let back = try JSONDecoder().decode(Account.self, from: data)
        XCTAssertEqual(back.cardTint, 70)
        XCTAssertEqual(back.cardTexture, "grain")
    }

    func testUpdateSendsTheLookOnlyWhenItChanged() throws {
        func encode(_ appearance: AccountRepository.CardAppearance?, balance: Int64? = nil) throws -> [String: Any] {
            let input = AccountRepository.updateInput(
                name: "Card", icon: "💳", color: "#60A5FA", currency: "rub",
                initialBalance: balance, appearance: appearance
            )
            return try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        }
        let untouched = try encode(nil)
        XCTAssertNil(untouched["card_tint"])
        XCTAssertNil(untouched["card_texture"])
        // M1: an untouched balance is not sent either.
        XCTAssertNil(untouched["initial_balance"])

        let cleared = try encode(AccountRepository.CardAppearance(tint: nil, texture: nil))
        // Explicit nulls: «Без текстуры» / back to the wash must reach the row.
        XCTAssertTrue(cleared["card_tint"] is NSNull)
        XCTAssertTrue(cleared["card_texture"] is NSNull)

        let styled = try encode(AccountRepository.CardAppearance(tint: 55, texture: "weave"), balance: 12_300)
        XCTAssertEqual(styled["card_tint"] as? Int, 55)
        XCTAssertEqual(styled["card_texture"] as? String, "weave")
        XCTAssertEqual(styled["initial_balance"] as? Int, 123)
    }

    // MARK: Haptics switch

    func testHapticsAreOnUntilTurnedOff() {
        let suite = "AccountCardLookTests.haptics"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(HapticManager.isEnabled(in: defaults))
        defaults.set(false, forKey: HapticManager.enabledKey)
        XCTAssertFalse(HapticManager.isEnabled(in: defaults))
        defaults.set(true, forKey: HapticManager.enabledKey)
        XCTAssertTrue(HapticManager.isEnabled(in: defaults))
    }
}

/// Never «-0 ₽» (device 2026-11-29: «если я на счёте ставлю 0, он пишет
/// -0»). `initial_balance` is whole roubles, so «set the balance to 0»
/// after a 23 500,13 ₽ expense leaves −0,13 ₽ — which a rouble card shows
/// as zero, and zero has no sign.
final class SignedAmountTests: XCTestCase {
    func testZeroShowsNoSign() {
        XCTAssertFalse(CurrencyManager.showsNonZero("0 ₽"))
        XCTAssertFalse(CurrencyManager.showsNonZero("0,00 $"))
        XCTAssertTrue(CurrencyManager.showsNonZero("0,13 $"))
        XCTAssertTrue(CurrencyManager.showsNonZero("1 200 ₽"))
        XCTAssertEqual(CurrencyManager.signed("0 ₽", prefix: "-"), "0 ₽")
        XCTAssertEqual(CurrencyManager.signed("0 ₽", prefix: "+"), "0 ₽")
        XCTAssertEqual(CurrencyManager.signed("1 200 ₽", prefix: "-"), "-1 200 ₽")
    }

    @MainActor
    func testARoubleCardWithAFewKopecksBelowZeroShowsZero() {
        let fmt = CurrencyManager()
        let remainder = Decimal(-13) / 100   // −0,13
        if fmt.formatAmount(remainder) == fmt.formatAmount(0) {
            // Whole-unit display (roubles): zero, not negative.
            XCTAssertEqual(fmt.formatBalance(remainder), fmt.formatAmount(0))
            XCTAssertFalse(fmt.showsNegative(remainder))
        } else {
            // A currency with cents shows the cents, with the minus.
            XCTAssertTrue(fmt.formatBalance(remainder).hasPrefix("-"))
            XCTAssertTrue(fmt.showsNegative(remainder))
        }
        XCTAssertTrue(fmt.formatBalance(-1_000).hasPrefix("-"))
        XCTAssertTrue(fmt.showsNegative(-1_000))
        XCTAssertFalse(fmt.formatBalance(1_000).hasPrefix("-"))
    }

    func testWidgetsShowNoSignOnZero() {
        let ru = Locale(identifier: "ru_RU")
        XCTAssertFalse(WidgetMoney.format(-13, symbol: "₽", decimals: 0, locale: ru).hasPrefix("−"), "−0,13 ₽ shows as 0 ₽")
        XCTAssertTrue(WidgetMoney.format(-13, symbol: "$", decimals: 2, locale: ru).hasPrefix("−"), "−0,13 $ keeps its cents and sign")
        XCTAssertTrue(WidgetMoney.format(-150, symbol: "₽", decimals: 0, locale: ru).hasPrefix("−"))
        XCTAssertFalse(WidgetMoney.format(0, symbol: "₽", decimals: 0, sign: .minus, locale: ru).hasPrefix("−"))
        XCTAssertFalse(WidgetMoney.format(40, symbol: "₽", decimals: 0, sign: .plus, locale: ru).hasPrefix("+"), "+0,40 ₽ shows as 0 ₽")
        XCTAssertTrue(WidgetMoney.format(100, symbol: "₽", decimals: 0, sign: .plus, locale: ru).hasPrefix("+"))
    }
}
