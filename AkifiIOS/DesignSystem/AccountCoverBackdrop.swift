import SwiftUI

// Account covers (1.6.0) — the design-system half: the photo behind an
// account card, the legibility scrim over it and the light palette of the
// text on it. Rules: `.claude/design/liquid-glass.md` §11. The card stays
// content (no glass, no shadow, no hairline).
//
// The scrim is NOT a decorative gradient (§4 "remove decorative
// gradients"): it is the minimum darkening that keeps text on an arbitrary
// photo at WCAG AA, computed from the photo itself (`AccountCoverScrim`,
// unit-tested). Screens use these components instead of drawing their own.

// MARK: - Palette

/// Colours of the account card's text and controls — the tinted card's
/// system colours, or light ones over a cover (all of them covered by the
/// scrim's contrast guarantee).
struct AccountCardPalette {
    var primary: Color
    var secondary: Color
    var controlFill: Color
    var income: Color
    var expense: Color
    /// The primary star.
    var mark: Color
    var iconTileFill: Color
    /// Text and marks are one ink (white on a photo; white or black on a
    /// full colour) rather than the system colours.
    var usesOwnInk = true

    /// How the account's icon is drawn on this card.
    func iconInk(hex: String) -> IconInk {
        usesOwnInk ? .onCard(ink: primary, tile: iconTileFill, hex: hex) : .colored(hex)
    }

    static func tinted(_ accountColor: Color) -> AccountCardPalette {
        AccountCardPalette(
            primary: .primary, secondary: .secondary, controlFill: Color(.tertiarySystemFill),
            income: .income, expense: .expense, mark: accountColor,
            iconTileFill: accountColor.opacity(0.15), usesOwnInk: false
        )
    }

    static let cover = AccountCardPalette(
        primary: .white, secondary: .white, controlFill: .white.opacity(0.22),
        income: Color(hex: AccountCoverScrim.incomeHex), expense: Color(hex: AccountCoverScrim.expenseHex),
        mark: .white, iconTileFill: .white.opacity(0.22)
    )
}

// MARK: - Backdrop

/// The cover photo filling its container, under the scrim. Decorative for
/// VoiceOver.
struct AccountCoverBackdrop: View {
    let cover: AccountCoverImage
    /// Draw the photo (false: only the scrim — the crop screen moves the
    /// photo underneath itself).
    var showsImage = true
    /// Tone override (the crop screen measures the window it shows).
    var tone: AccountCoverTone?
    /// One even scrim instead of the two text bands — for layouts other
    /// than the Home card's (the shared account header).
    var uniformScrim = false
    /// The owner's «Затемнение» (`Account.coverDim`; nil = automatic).
    var dim: Int?

    var body: some View {
        ZStack {
            if showsImage {
                Color.clear
                    .overlay {
                        Image(uiImage: cover.image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            }
            AccountCoverScrimView(tone: tone ?? cover.tone, uniform: uniformScrim, dim: dim)
        }
        // Photo + scrim as ONE bitmap: while the carousel turns and fades
        // the card every frame, the GPU moves a single texture instead of
        // rescaling the photo and blending the gradient over it each time
        // (Vladimir, 2026-11-29: only the photo card stuttered).
        .drawingGroup()
        .accessibilityHidden(true)
    }
}

/// The legibility scrim alone: flat over each text band of the Home card,
/// easing from one to the other in the gap (`AccountCoverScrim.stops`).
struct AccountCoverScrimView: View {
    let tone: AccountCoverTone
    var uniform = false
    /// The owner's «Затемнение» (nil = automatic).
    var dim: Int?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let scrim = AccountCoverScrim.make(for: tone, increasedContrast: contrast == .increased, dim: dim)
        Group {
            if uniform || dynamicTypeSize.isAccessibilitySize {
                // Accessibility sizes move the text out of the bands the
                // tone was measured for: one even scrim, strong enough for
                // the brightest spot anywhere.
                Color.black.opacity(scrim.uniform)
            } else {
                LinearGradient(
                    stops: scrim.stops.map { Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location) },
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// The card's text over a cover the owner made lighter than automatic: a
/// soft dark shadow does what the missing scrim did, in proportion to how
/// much of it is missing (`AccountCoverScrim.textShadow`). Nothing at
/// automatic and darker, nothing without a cover.
struct AccountCoverTextShadow: ViewModifier {
    let tone: AccountCoverTone?
    var dim: Int?
    var uniform = false

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let strength = tone.map {
            AccountCoverScrim.textShadow(
                for: $0, increasedContrast: contrast == .increased, dim: dim,
                uniform: uniform || dynamicTypeSize.isAccessibilitySize
            )
        } ?? 0
        if strength > 0 {
            content
                // One layer for all the text, so each shadow is one blur of
                // that layer — not one per label, redone on every frame of
                // the carousel's turn.
                .compositingGroup()
                // A tight edge for the glyphs, a wide soft halo for the area.
                .shadow(color: .black.opacity(0.6 * strength), radius: 1.5, x: 0, y: 0.5)
                .shadow(color: .black.opacity(0.4 * strength), radius: 6, x: 0, y: 0)
        } else {
            content
        }
    }
}

extension View {
    /// See `AccountCoverTextShadow`. `uniform` for text laid out over the
    /// even scrim (`AccountCoverBackdrop(uniformScrim:)`).
    func accountCoverTextShadow(_ tone: AccountCoverTone?, dim: Int?, uniform: Bool = false) -> some View {
        modifier(AccountCoverTextShadow(tone: tone, dim: dim, uniform: uniform))
    }

    /// The account card's frame with a cover: same padding and corners as
    /// `.akifiCard(tint:)` (20 pt continuous), the photo instead of the
    /// tint, no card shadow, no glass.
    func accountCoverCard(_ cover: AccountCoverImage, dim: Int? = nil, cornerRadius: CGFloat = CardStyle.Size.regular.cornerRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .accountCoverTextShadow(cover.tone, dim: dim)
            .padding(CardStyle.Size.regular.defaultPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { AccountCoverBackdrop(cover: cover, dim: dim) }
            .clipShape(shape)
            .contentShape(shape)
            .containerShape(shape)
    }
}
