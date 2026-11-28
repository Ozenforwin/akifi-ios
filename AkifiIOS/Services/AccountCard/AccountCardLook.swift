import Foundation

/// A texture drawn over a coloured account card (`accounts.card_texture`).
/// The raw value is what the database stores; a key this build doesn't
/// know (written by a newer app) draws no texture.
enum AccountCardTexture: String, CaseIterable, Sendable, Identifiable {
    case dots, lines, waves, grid, grain, weave

    var id: String { rawValue }

    /// Settings name («Точки», …).
    var titleKey: String {
        "account.card.texture.\(rawValue)"
    }
}

/// How an account card without a cover photo is coloured
/// (`accounts.card_tint`, `accounts.card_texture`).
///
/// Strength 0 is the light wash of the account colour every card had
/// before 1.6.1; strength 1 fills the card with the colour, as deep as it
/// takes for white text at WCAG AA (a light amber becomes a gold card, not
/// a yellow one with unreadable text). In between the wash fades into the
/// full colour, and the text is whichever of white and black reads better;
/// where neither reaches 4.5:1 (a narrow band in the middle) white text
/// gets a shadow, like text over a cover (`textShadow`). Pure — the view
/// layer only draws what this computes.
struct AccountCardLook: Equatable, Sendable {
    /// The account colour, sRGB 0…1.
    let color: SRGBColor
    /// 0…1 (`card_tint` / 100; nil → 0).
    let strength: Double
    let texture: AccountCardTexture?

    init(colorHex: String, tint: Int?, texture: String?) {
        self.color = SRGBColor(hex: colorHex) ?? SRGBColor(r: 0.65, g: 0.55, b: 0.98)
        self.strength = Double(min(max(tint ?? 0, 0), 100)) / 100
        self.texture = texture.flatMap(AccountCardTexture.init(rawValue:))
    }

    /// The card as it always was: `.akifiCard(tint:)` draws it unchanged.
    var isDefault: Bool { strength == 0 && texture == nil }

    // MARK: Constants

    /// The wash at strength 0 — same values as `CardStyle.tintWash`.
    static let wash = (start: 0.10, end: 0.22)
    /// At full strength the bottom-trailing end is this much darker than
    /// the top-leading one (a gradient, not a flat fill).
    static let gradientShade = 0.18
    /// Normal text on the card (WCAG AA), with the same safety margin as
    /// the cover scrim — room for the texture drawn over the colour.
    static let contrastTarget = 4.5
    static let margin = AccountCoverScrim.margin

    /// The card background a gradient is laid over
    /// (`secondarySystemGroupedBackground`).
    enum Backdrop: Sendable {
        case light, dark

        var rgb: SRGBColor {
            switch self {
            case .light: SRGBColor(r: 1, g: 1, b: 1)
            case .dark: SRGBColor(r: 28 / 255, g: 28 / 255, b: 30 / 255)
            }
        }
    }

    // MARK: Colours

    /// The colour at full strength: the account colour darkened just
    /// enough for white text at `contrastTarget` × `margin`.
    var fullColor: SRGBColor {
        let darkening = AccountCoverScrim.requiredOpacity(
            backgroundLuminance: color.luminance,
            textLuminance: 1,
            contrast: Self.contrastTarget * Self.margin
        )
        return color.scaled(1 - darkening)
    }

    /// The gradient's two ends (top-leading, bottom-trailing) with their
    /// opacities over the backdrop.
    var gradient: (start: SRGBColor, startOpacity: Double, end: SRGBColor, endOpacity: Double) {
        let full = fullColor
        let fullEnd = full.scaled(1 - Self.gradientShade)
        let s = strength
        return (
            start: color.mixed(with: full, s),
            startOpacity: lerp(Self.wash.start, 1, s),
            end: color.mixed(with: fullEnd, s),
            endOpacity: lerp(Self.wash.end, 1, s)
        )
    }

    /// What the eye sees at each end of the card over `backdrop`.
    func composited(over backdrop: Backdrop) -> (start: SRGBColor, end: SRGBColor) {
        let g = gradient
        return (
            start: backdrop.rgb.mixed(with: g.start, g.startOpacity),
            end: backdrop.rgb.mixed(with: g.end, g.endOpacity)
        )
    }

    // MARK: Text

    struct Ink: Equatable, Sendable {
        /// White text (else black).
        let isLight: Bool
        /// The worst contrast of that text anywhere on the card.
        let contrast: Double
    }

    /// Black when it reaches the target everywhere on the card, else white
    /// (with `textShadow` making up whatever white lacks).
    func ink(over backdrop: Backdrop) -> Ink {
        let ends = composited(over: backdrop)
        let lums = [ends.start.luminance, ends.end.luminance]
        let black = lums.map { AccountCoverScrim.contrastRatio(0, $0) }.min() ?? 1
        if black >= Self.contrastTarget {
            return Ink(isLight: false, contrast: black)
        }
        let white = lums.map { AccountCoverScrim.contrastRatio(1, $0) }.min() ?? 1
        return Ink(isLight: true, contrast: white)
    }

    /// 0…1 strength of the shadow under white text: 0 at the target, a
    /// full shadow when a third of the contrast is missing. Only the
    /// middle of the slider ever needs it, and there only ~10 % is
    /// missing — a shadow that weak wouldn't be seen at `1 − ratio`.
    func textShadow(over backdrop: Backdrop) -> Double {
        let ink = ink(over: backdrop)
        guard ink.isLight else { return 0 }
        return min(max(1 - ink.contrast / Self.contrastTarget, 0), 1) * 3
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}

/// An sRGB colour, components 0…1 (gamma-encoded, as the compositor blends).
struct SRGBColor: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// `#RRGGBB` (the `#` optional); nil when malformed.
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        r = Double((value >> 16) & 0xFF) / 255
        g = Double((value >> 8) & 0xFF) / 255
        b = Double(value & 0xFF) / 255
    }

    var luminance: Double {
        AccountCoverScrim.relativeLuminance(r: r, g: g, b: b)
    }

    /// Each channel × `factor` (black over it at `1 − factor`).
    func scaled(_ factor: Double) -> SRGBColor {
        SRGBColor(r: r * factor, g: g * factor, b: b * factor)
    }

    /// `other` over `self` at opacity `t`.
    func mixed(with other: SRGBColor, _ t: Double) -> SRGBColor {
        SRGBColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }
}
