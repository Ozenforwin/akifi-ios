import SwiftUI

// Account cards without a cover (1.6.1): the account colour from the light
// wash to the full colour («Насыщенность») and an optional texture. The
// numbers come from `AccountCardLook` (pure, unit-tested); this file only
// draws them. Still content, not glass: no shadow, a hairline in the
// colour. A cover photo, when set, replaces all of it
// (`AccountCoverBackdrop.swift`).

extension AccountCardLook.Backdrop {
    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}

extension SRGBColor {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

extension AccountCardPalette {
    /// Text and controls on a coloured card: one ink (white or black, from
    /// `AccountCardLook.ink`) for everything — income and expense keep
    /// their signs and arrows, red or green on a red or green card would
    /// not read.
    static func onColor(lightInk: Bool) -> AccountCardPalette {
        let ink: Color = lightInk ? .white : .black
        return AccountCardPalette(
            primary: ink, secondary: ink, controlFill: ink.opacity(lightInk ? 0.22 : 0.10),
            income: ink, expense: ink, mark: ink,
            iconTileFill: ink.opacity(lightInk ? 0.22 : 0.10)
        )
    }

    /// The palette for `look` in `scheme`: the wash keeps the system
    /// colours it always had; any stronger colour gets one ink.
    static func forLook(_ look: AccountCardLook, scheme: ColorScheme) -> AccountCardPalette {
        guard look.strength > 0 else { return .tinted(look.color.color) }
        return .onColor(lightInk: look.ink(over: .init(scheme)).isLight)
    }
}

/// The coloured card's frame: same padding, corners and container shape
/// as `.akifiCard(tint:)` — which it IS while the look is the default.
struct AccountColorCardStyle: ViewModifier {
    let look: AccountCardLook

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if look.isDefault {
            content.akifiCard(tint: look.color.color)
        } else {
            let shape = RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous)
            let backdrop = AccountCardLook.Backdrop(scheme)
            let shadow = look.textShadow(over: backdrop)
            content
                .shadow(color: .black.opacity(0.6 * shadow), radius: 1.5, x: 0, y: 0.5)
                .shadow(color: .black.opacity(0.4 * shadow), radius: 6, x: 0, y: 0)
                .padding(CardStyle.Size.regular.defaultPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    AccountCardColorFill(look: look, shape: shape, showsTexture: contrast != .increased)
                }
                .containerShape(shape)
        }
    }
}

/// The colour, the texture and the hairline — the background of a
/// coloured card, also used by the texture swatches in the account form.
struct AccountCardColorFill<S: InsettableShape>: View {
    let look: AccountCardLook
    let shape: S
    /// Off under Increase Contrast: the texture is decoration.
    var showsTexture = true

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let gradient = look.gradient
        let backdrop = AccountCardLook.Backdrop(scheme)
        ZStack {
            shape.fill(Color(.secondarySystemGroupedBackground))
            shape.fill(
                LinearGradient(
                    colors: [
                        gradient.start.color.opacity(gradient.startOpacity),
                        gradient.end.color.opacity(gradient.endOpacity),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            if showsTexture, let texture = look.texture {
                AccountCardTextureView(texture: texture, lightInk: look.strength > 0
                                       ? look.ink(over: backdrop).isLight
                                       : scheme == .dark)
                    .clipShape(shape)
            }
            shape.strokeBorder(look.color.color.opacity(CardStyle.tintStroke), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// A texture in the card's ink, quiet enough to stay behind the text
/// (`AccountCardLook.margin` leaves room for it). Drawn, not an image: it
/// stays sharp at any card size and costs no asset.
struct AccountCardTextureView: View {
    let texture: AccountCardTexture
    let lightInk: Bool

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            AccountCardTexturePainter.paint(texture, in: &context, size: size, lightInk: lightInk)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum AccountCardTexturePainter {
    /// Ink opacity: white reads weaker than black at the same alpha.
    static func opacity(_ texture: AccountCardTexture, lightInk: Bool) -> Double {
        let base: Double
        switch texture {
        case .dots: base = 0.18
        case .lines: base = 0.12
        case .waves: base = 0.16
        case .grid: base = 0.12
        case .grain: base = 0.20
        case .weave: base = 0.11
        }
        return lightInk ? base : base * 0.6
    }

    static func paint(_ texture: AccountCardTexture, in context: inout GraphicsContext, size: CGSize, lightInk: Bool) {
        let ink = (lightInk ? Color.white : Color.black).opacity(opacity(texture, lightInk: lightInk))
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }

        switch texture {
        case .dots:
            // A staggered grid, like a perforated metal card.
            let step: CGFloat = 8, r: CGFloat = 1.05
            var path = Path()
            var row = 0
            var y: CGFloat = step / 2
            while y < h + step {
                var x: CGFloat = (row % 2 == 0 ? step / 2 : step)
                while x < w + step {
                    path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    x += step
                }
                y += step * 0.866
                row += 1
            }
            context.fill(path, with: .color(ink))

        case .lines:
            // Fine 45° hatching.
            let step: CGFloat = 7
            var path = Path()
            var x: CGFloat = -h
            while x < w {
                path.move(to: CGPoint(x: x, y: h))
                path.addLine(to: CGPoint(x: x + h, y: 0))
                x += step
            }
            context.stroke(path, with: .color(ink), lineWidth: 0.8)

        case .waves:
            // Guilloche-like: two families of sine waves, half a phase apart.
            let spacing: CGFloat = 11, amplitude: CGFloat = 3.5, wavelength: CGFloat = 48
            var path = Path()
            for family in 0..<2 {
                let phase = CGFloat(family) * .pi
                var y: CGFloat = -amplitude
                while y < h + amplitude * 2 {
                    var x: CGFloat = 0
                    path.move(to: CGPoint(x: 0, y: y + amplitude * sin(phase)))
                    while x <= w {
                        x += 3
                        path.addLine(to: CGPoint(x: x, y: y + amplitude * sin(x / wavelength * 2 * .pi + phase)))
                    }
                    y += spacing
                }
            }
            context.stroke(path, with: .color(ink), lineWidth: 0.7)

        case .grid:
            let step: CGFloat = 14
            var path = Path()
            var x: CGFloat = step
            while x < w { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: h)); x += step }
            var y: CGFloat = step
            while y < h { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: w, y: y)); y += step }
            context.stroke(path, with: .color(ink), lineWidth: 0.6)

        case .grain:
            // Deterministic noise (the same card looks the same every
            // frame): specks in three strengths.
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 11) / Double(1 << 53)
            }
            var paths = [Path(), Path(), Path()]
            let count = Int(w * h / 10)
            for _ in 0..<count {
                let x = next() * w, y = next() * h
                let level = min(Int(next() * 3), 2)
                paths[level].addRect(CGRect(x: x, y: y, width: 1, height: 1))
            }
            for (level, path) in paths.enumerated() {
                context.fill(path, with: .color(ink.opacity(Double(level + 1) / 3)))
            }

        case .weave:
            // Basket weave: pairs of bars alternating direction per cell.
            let cell: CGFloat = 8, bar: CGFloat = 3
            var path = Path()
            var row = 0
            var y: CGFloat = 0
            while y < h {
                var col = 0
                var x: CGFloat = 0
                while x < w {
                    if (row + col) % 2 == 0 {
                        path.addRoundedRect(in: CGRect(x: x + 0.5, y: y + 0.5, width: cell - 1, height: bar), cornerSize: CGSize(width: 1, height: 1))
                        path.addRoundedRect(in: CGRect(x: x + 0.5, y: y + cell / 2 + 0.5, width: cell - 1, height: bar), cornerSize: CGSize(width: 1, height: 1))
                    } else {
                        path.addRoundedRect(in: CGRect(x: x + 0.5, y: y + 0.5, width: bar, height: cell - 1), cornerSize: CGSize(width: 1, height: 1))
                        path.addRoundedRect(in: CGRect(x: x + cell / 2 + 0.5, y: y + 0.5, width: bar, height: cell - 1), cornerSize: CGSize(width: 1, height: 1))
                    }
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
            context.fill(path, with: .color(ink))
        }
    }
}

extension View {
    /// See `AccountColorCardStyle`.
    func accountColorCard(_ look: AccountCardLook) -> some View {
        modifier(AccountColorCardStyle(look: look))
    }
}

// MARK: - Running glow

/// A short arc of light running round a shape's outline — the «Новый счёт»
/// card's call to action (Vladimir, 2026-11-29: «добавь анимацию свечения
/// по кругу, чтобы она шла по обводке»). The one sanctioned animated
/// gradient (design doc §9).
///
/// It redraws a blurred stroke for every frame it runs, so it runs as
/// little as it can (UX audit, 2026-11-29: it spun at 120 Hz forever on
/// Home's empty state and whenever the card was in front): at most
/// 30 frames a second, and only while the card is on screen — not scrolled
/// out of its scroll view, not on a hidden tab, not with the app in the
/// background. Reduce Motion: none — the card's static outline stays.
struct RunningGlowBorder<S: InsettableShape>: View {
    let shape: S
    var color: Color = .accent
    var lineWidth: CGFloat = 2
    /// One lap, seconds.
    var period: Double = 3.2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// In the window (`onAppear` / `onDisappear` — a tab switched away
    /// disappears) …
    @State private var isOnScreen = false
    /// … and inside its scroll view's visible area.
    @State private var isScrolledIntoView = true

    /// 30 fps: the arc moves ~3.5° a frame on a 3.2 s lap — smooth to the
    /// eye at a quarter of the 120 Hz work.
    static var frameInterval: Double { 1.0 / 30 }

    /// Whether the light should be moving now.
    nonisolated static func runs(reduceMotion: Bool, onScreen: Bool, scrolledIntoView: Bool, sceneActive: Bool) -> Bool {
        !reduceMotion && onScreen && scrolledIntoView && sceneActive
    }

    /// Where the arc starts at `time`, degrees.
    nonisolated static func phase(at time: TimeInterval, period: Double) -> Double {
        guard period > 0, time.isFinite else { return 0 }
        return time.truncatingRemainder(dividingBy: period) / period * 360
    }

    private var runs: Bool {
        Self.runs(reduceMotion: reduceMotion, onScreen: isOnScreen, scrolledIntoView: isScrolledIntoView, sceneActive: scenePhase == .active)
    }

    var body: some View {
        Group {
            if reduceMotion {
                // The card's own static outline stays (design doc §9).
                EmptyView()
            } else {
                TimelineView(.animation(minimumInterval: Self.frameInterval, paused: !runs)) { context in
                    arc(phase: Self.phase(at: context.date.timeIntervalSinceReferenceDate, period: period))
                }
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onScrollVisibilityChange(threshold: 0.01) { visible in
            isScrolledIntoView = visible
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func arc(phase: Double) -> some View {
        let gradient = AngularGradient(
            gradient: Gradient(stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color.opacity(0), location: 0.70),
                .init(color: color, location: 0.88),
                .init(color: color.opacity(0), location: 1),
            ]),
            center: .center,
            startAngle: .degrees(phase),
            endAngle: .degrees(phase + 360)
        )
        return ZStack {
            // A soft halo under a crisp line.
            shape.strokeBorder(gradient, lineWidth: lineWidth * 3).blur(radius: 6)
            shape.strokeBorder(gradient, lineWidth: lineWidth)
        }
        // The halo stays inside the card: the carousel clips to a
        // rectangle and cut the outer half with straight edges.
        .clipShape(shape)
    }
}
