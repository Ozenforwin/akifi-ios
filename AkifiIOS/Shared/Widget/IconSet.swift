import SwiftUI
import UIKit
import WidgetKit

/// Settings → «Иконки»: how the icons of categories, accounts and goals are
/// drawn. What is stored stays an emoji — the sets are only a way to draw
/// it, so a shared account looks to everybody the way they chose. An emoji
/// the sets don't know (`IconCatalog`) is drawn as itself in each of them.
/// Per device, in the App Group defaults (the widgets read it too).
enum IconSet: String, CaseIterable, Identifiable, Sendable {
    case emoji
    /// An outline in the category's colour (Phosphor, duotone).
    case line
    /// A white glyph on the category's colour (Phosphor, fill).
    case solid
    /// 3D pictures (Microsoft Fluent Emoji).
    case volume

    static let storageKey = "iconSet"

    var id: String { rawValue }

    var titleKey: String { "settings.icons.\(rawValue)" }

    static var stored: IconSet {
        WidgetSettings.defaults.string(forKey: storageKey).flatMap(IconSet.init) ?? .emoji
    }

    /// The picture for `icon`; nil = draw the emoji itself.
    func asset(for icon: String) -> String? {
        guard self != .emoji, let key = Self.key(for: icon), let glyph = IconCatalog.glyphs[key] else { return nil }
        switch self {
        case .emoji: return nil
        case .line: return "icon-line-\(glyph)"
        case .solid: return "icon-tile-\(glyph)"
        case .volume: return "icon-volume-" + key.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: "-")
        }
    }

    /// The catalogue's spelling of an emoji: without the «draw as emoji»
    /// mark and the skin tone; a sequence it doesn't list («runner, woman»)
    /// falls back to its first emoji.
    static func key(for icon: String) -> String? {
        var plain = String.UnicodeScalarView()
        for scalar in icon.trimmingCharacters(in: .whitespaces).unicodeScalars
        where scalar.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains(scalar.value) {
            plain.append(scalar)
        }
        let key = String(plain)
        if IconCatalog.glyphs[key] != nil { return key }
        let zeroWidthJoiner: Unicode.Scalar = "\u{200D}"
        guard let first = plain.split(separator: zeroWidthJoiner).first else { return nil }
        let base = String(String.UnicodeScalarView(first))
        return IconCatalog.glyphs[base] != nil ? base : nil
    }
}

private struct IconSetKey: EnvironmentKey {
    static var defaultValue: IconSet { .stored }
}

extension EnvironmentValues {
    /// Set at the app's root (`IconSetRoot`); anywhere else the stored one.
    var iconSet: IconSet {
        get { self[IconSetKey.self] }
        set { self[IconSetKey.self] = newValue }
    }
}

// MARK: - Colours

/// The colours an icon is drawn with.
struct IconInk {
    /// Behind an emoji, an outline or a 3D picture.
    var tile: Color
    /// The outline.
    var glyph: Color
    /// «Заливка»: the tile and the glyph on it.
    var solid: Color
    var onSolid: Color

    /// A tinted or clear Home Screen, the Lock Screen: the system colours
    /// everything itself, by opacity.
    static let monochrome = IconInk(
        tile: .primary.opacity(0.12), glyph: .primary, solid: .primary.opacity(0.12), onSolid: .primary
    )

    /// A graphic that carries meaning (WCAG 1.4.11).
    static let glyphContrast = 3.0
    /// White on the category's colour: less than 3:1, or yellow would turn
    /// brown — the shape is large and the name is next to it.
    static let solidContrast = 2.0

    private static let white = SRGBColor(r: 1, g: 1, b: 1)
    private static let black = SRGBColor(r: 0, g: 0, b: 0)
    /// `secondarySystemGroupedBackground` in dark mode.
    private static let darkCard = SRGBColor(r: 28 / 255, g: 28 / 255, b: 30 / 255)
    private static let fallback = SRGBColor(r: 0x3B / 255, g: 0x82 / 255, b: 0xF6 / 255)

    /// In a category's, goal's or account's own colour.
    static func colored(_ hex: String, wash: Double = 0.15) -> IconInk {
        colored(SRGBColor(hex: hex) ?? fallback, wash: wash)
    }

    static func colored(_ color: Color, wash: Double = 0.15) -> IconInk {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return colored(SRGBColor(r: r, g: g, b: b), wash: wash)
    }

    static func colored(_ base: SRGBColor, wash: Double = 0.15) -> IconInk {
        let light = lineColor(base, dark: false).uiColor
        let dark = lineColor(base, dark: true).uiColor
        return IconInk(
            tile: base.color.opacity(wash),
            glyph: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light }),
            solid: solidColor(base).color,
            onSolid: .white
        )
    }

    /// On a photo or a fully coloured account card: one ink for the card's
    /// text and the outline; «Заливка» turns white — a tile in the
    /// account's colour would vanish on a card of that colour.
    static func onCard(ink: Color, tile: Color, hex: String) -> IconInk {
        let base = SRGBColor(hex: hex) ?? fallback
        return IconInk(
            tile: tile, glyph: ink,
            solid: .white, onSolid: lineColor(base, dark: false).color
        )
    }

    /// Public for the tests and the menu pictures.
    static func lineColor(_ base: SRGBColor, dark: Bool) -> SRGBColor {
        let card = dark ? darkCard : white
        return base.readable(on: card.mixed(with: base, 0.15), contrast: glyphContrast, towards: dark ? white : black)
    }

    static func solidColor(_ base: SRGBColor) -> SRGBColor {
        base.readable(on: white, contrast: solidContrast, towards: black)
    }
}

// MARK: - Views

/// An icon by itself, next to text. Reads the set from the environment.
struct EntityIcon: View {
    private let icon: String
    private let color: SRGBColor?
    private let font: Font
    @ScaledMetric private var side: CGFloat

    @Environment(\.iconSet) private var iconSet

    /// - Parameter hex: the category's colour; nil = the colour of the text
    ///   around it (a chip, a line of secondary text).
    init(_ icon: String, hex: String? = nil, _ style: Font.TextStyle = .body) {
        self.icon = icon
        self.color = hex.flatMap(SRGBColor.init(hex:))
        self.font = .system(style)
        _side = ScaledMetric(wrappedValue: style.iconSide, relativeTo: style)
    }

    var body: some View {
        if let asset = iconSet.asset(for: icon) {
            picture(asset)
                .frame(width: side, height: side)
                // On the line of the text, not standing on its baseline.
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - side * 0.18 }
                .alignmentGuide(.lastTextBaseline) { $0[.bottom] - side * 0.18 }
                .accessibilityHidden(true)
        } else {
            Text(verbatim: icon)
                .font(font)
        }
    }

    @ViewBuilder
    private func picture(_ asset: String) -> some View {
        switch (iconSet, color) {
        case (.volume, _):
            Image(asset).resizable().volumePicture()
        case (.solid, let color?):
            let ink = IconInk.colored(color)
            Image(asset).resizable()
                .foregroundStyle(ink.onSolid)
                .padding(side * 0.14)
                .background(ink.solid, in: RoundedRectangle(cornerRadius: side * 0.28, style: .continuous))
        case (_, let color?):
            Image(asset).resizable()
                .foregroundStyle(IconInk.colored(color).glyph)
        case (_, nil):
            Image(asset).resizable()
        }
    }
}

/// An icon on its tile: a circle, or a rounded square with `radius`.
struct EntityIconTile: View {
    let icon: String
    let ink: IconInk
    let side: CGFloat
    /// The emoji's font; the drawn icons follow `side`.
    var font: Font = .title3
    var radius: CGFloat?

    @Environment(\.iconSet) private var iconSet

    init(_ icon: String, ink: IconInk, side: CGFloat, font: Font = .title3, radius: CGFloat? = nil) {
        self.icon = icon
        self.ink = ink
        self.side = side
        self.font = font
        self.radius = radius
    }

    var body: some View {
        let asset = iconSet.asset(for: icon)
        Group {
            if let asset, iconSet == .volume {
                Image(asset).resizable().volumePicture()
                    .frame(width: side * share, height: side * share)
            } else if let asset {
                Image(asset).resizable()
                    .foregroundStyle(iconSet == .solid ? ink.onSolid : ink.glyph)
                    .frame(width: side * share, height: side * share)
            } else {
                Text(verbatim: icon)
                    .font(font)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .frame(width: side, height: side)
        .background(iconSet == .solid && asset != nil ? ink.solid : ink.tile, in: shape)
        .accessibilityHidden(true)
    }

    private var share: CGFloat { iconSet == .volume ? 0.66 : 0.56 }

    private var shape: AnyShape {
        radius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .continuous)) } ?? AnyShape(Circle())
    }
}

private extension Image {
    /// On a tinted Home Screen a widget's pictures turn into white
    /// silhouettes unless they ask to stay pictures.
    func volumePicture() -> some View {
        widgetAccentedRenderingMode(.desaturated)
    }
}

private extension Font.TextStyle {
    /// About the width an emoji has at this text style's default size.
    var iconSide: CGFloat {
        switch self {
        case .extraLargeTitle2, .extraLargeTitle, .largeTitle: 44
        case .title: 36
        case .title2: 28
        case .title3: 26
        case .headline, .body, .callout: 22
        case .subheadline: 20
        case .footnote: 18
        case .caption, .caption2: 16
        @unknown default: 22
        }
    }
}
