import SwiftUI
import UIKit

// The first-run look (sign-in, the auth sheets, onboarding — 2026-11-29
// redesign): a soft living mesh backdrop in Akifi's colours, Аки as the
// host, glass controls floating above. Everything here respects Reduce
// Motion (a still backdrop, a still Аки, crossfades) and stays decorative
// for VoiceOver.

// MARK: - Motion

/// Every spring, period and delay of the first-run screens in one place, so
/// they can be swapped for the app-wide motion tokens later.
enum WelcomeMotion {
    /// Аки moving, cards landing, a step changing.
    static let spring = Animation.spring(duration: 0.55, bounce: 0.28)
    /// Small state changes (a chip lighting up, the progress bar).
    static let snappy = Animation.spring(duration: 0.32, bounce: 0.18)
    /// What Reduce Motion gets instead of movement.
    static let crossfade = Animation.easeInOut(duration: 0.25)

    /// `base`, or a crossfade with Reduce Motion.
    static func animation(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? crossfade : base
    }

    /// The backdrop's slow drift (seconds per cycle of its slowest point).
    static let meshPeriod: Double = 16
    /// Аки breathing, swaying, bobbing.
    static let breathPeriod: Double = 3.4
    static let swayPeriod: Double = 5.2
    static let bobPeriod: Double = 4.1
    /// The floating cards and chips of the welcome hero.
    static let floatPeriod: Double = 7.5
    /// Value-prop pages on the welcome screen.
    static let pageInterval: Duration = .seconds(4.2)
    /// Аки's speech bubble types this fast.
    static let typingInterval: Duration = .milliseconds(22)
    /// The live demos inside the value-prop pages.
    static let demoTypingInterval: Duration = .milliseconds(120)
    /// The entrance of the hero's pieces, one after another.
    static let entranceStagger: Double = 0.07
    /// Timeline refresh for the ambient motion — 30 fps is plenty for a
    /// slow drift and keeps the battery out of it.
    static let ambientFrameInterval: Double = 1.0 / 30
}

// MARK: - Backdrop

/// The full-bleed backdrop of the first-run screens: a 3 × 3 `MeshGradient`
/// in Akifi's colours (sky, lavender, Аки's peach and butter, mint) whose
/// inner points drift slowly. Light and dark variants; Reduce Motion keeps
/// it still; Increase Contrast drops it for the plain system background.
struct AuthBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if contrast == .increased {
                Color(.systemBackground)
            } else if reduceMotion {
                mesh(at: 0)
            } else {
                TimelineView(.animation(minimumInterval: WelcomeMotion.ambientFrameInterval)) { context in
                    mesh(at: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func mesh(at time: TimeInterval) -> some View {
        MeshGradient(
            width: 3, height: 3,
            points: Self.points(at: time),
            colors: scheme == .dark ? Self.dark : Self.light,
            smoothsColors: true
        )
    }

    /// Corners stay put; the edge midpoints slide along their edges and the
    /// centre wanders — a slow, never-repeating-looking drift.
    static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        let w = 2 * Double.pi / WelcomeMotion.meshPeriod
        func f(_ value: Double) -> Float { Float(value) }
        return [
            [0, 0], [f(0.5 + 0.10 * sin(time * w * 1.3)), 0], [1, 0],
            [0, f(0.5 + 0.10 * cos(time * w * 1.1))],
            [f(0.5 + 0.12 * sin(time * w)), f(0.48 + 0.12 * cos(time * w * 0.9))],
            [1, f(0.5 + 0.09 * sin(time * w * 1.2 + 1))],
            [0, 1], [f(0.5 + 0.10 * cos(time * w * 1.25)), 1], [1, 1],
        ]
    }

    private static let light: [Color] = [
        Color(hex: "#CFE3FF"), Color(hex: "#E6DDFF"), Color(hex: "#FFE1D2"),
        Color(hex: "#DCF1FF"), Color(hex: "#F7F8FF"), Color(hex: "#FFF0C7"),
        Color(hex: "#D5F4E6"), Color(hex: "#E2E8FF"), Color(hex: "#F4DDFF"),
    ]

    private static let dark: [Color] = [
        Color(hex: "#0E2350"), Color(hex: "#21185A"), Color(hex: "#3A1A3A"),
        Color(hex: "#0B2A4A"), Color(hex: "#0A0F24"), Color(hex: "#33240F"),
        Color(hex: "#08332E"), Color(hex: "#141C44"), Color(hex: "#2E1450"),
    ]
}

// MARK: - Аки, alive

/// Аки with a gentle idle loop: he breathes, sways and bobs. A mood change
/// pops him in (a crossfade with Reduce Motion, which also stops the loop).
struct AkiAnimatedView: View {
    let mood: AkiMood
    var isAnimating = true
    /// Bump to make him react (a little hop) without changing his mood —
    /// the onboarding does it on every answer.
    var bounce = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pop = false

    var body: some View {
        ZStack {
            if reduceMotion || !isAnimating {
                AkiMascotView(mood: mood)
                    .id(mood)
                    .transition(.opacity)
            } else {
                TimelineView(.animation(minimumInterval: WelcomeMotion.ambientFrameInterval)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let breath = sin(t * 2 * .pi / WelcomeMotion.breathPeriod)
                    AkiMascotView(mood: mood)
                        .scaleEffect(x: 1 - 0.012 * breath, y: 1 + 0.028 * breath, anchor: .bottom)
                        .rotationEffect(.degrees(2.4 * sin(t * 2 * .pi / WelcomeMotion.swayPeriod)), anchor: .bottom)
                        .offset(y: -3 * (1 + sin(t * 2 * .pi / WelcomeMotion.bobPeriod)))
                }
                .id(mood)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .scaleEffect(pop ? 1.08 : 1)
        .animation(WelcomeMotion.animation(WelcomeMotion.spring, reduceMotion: reduceMotion), value: mood)
        .onChange(of: mood) { _, _ in hop() }
        .onChange(of: bounce) { _, _ in hop() }
        .accessibilityHidden(true)
    }

    private func hop() {
        guard !reduceMotion else { return }
        withAnimation(.spring(duration: 0.22, bounce: 0.5)) { pop = true }
        withAnimation(WelcomeMotion.spring.delay(0.18)) { pop = false }
    }
}

// MARK: - Speech bubble

/// What Аки says, typed out letter by letter (all at once with Reduce
/// Motion). The bubble is sized for the whole line from the start, so the
/// layout never jumps while it types; VoiceOver reads the whole line.
struct AkiSpeechBubble: View {
    let text: String
    /// The side of the bubble that points at Аки.
    var tail: Edge = .leading
    var font: Font = .headline

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(verbatim: text).hidden()
            Text(verbatim: String(text.prefix(visible)))
        }
        .font(font)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            SpeechBubbleShape(tail: tail)
                .fill(Color(.secondarySystemGroupedBackground))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
        .task(id: text) {
            if reduceMotion || UIAccessibility.isVoiceOverRunning {
                visible = text.count
                if UIAccessibility.isVoiceOverRunning { AccessibilityNotification.Announcement(text).post() }
                return
            }
            visible = 0
            for index in 1...max(text.count, 1) {
                try? await Task.sleep(for: WelcomeMotion.typingInterval)
                if Task.isCancelled { return }
                visible = index
            }
        }
    }
}

/// A rounded bubble with a small tail on one side.
struct SpeechBubbleShape: Shape {
    var tail: Edge
    var cornerRadius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        var tip = Path()
        let size: CGFloat = 10
        switch tail {
        case .leading:
            let y = min(rect.minY + 26, rect.midY)
            tip.move(to: CGPoint(x: rect.minX + 1, y: y - size))
            tip.addLine(to: CGPoint(x: rect.minX - size + 2, y: y + 2))
            tip.addLine(to: CGPoint(x: rect.minX + 1, y: y + size))
        case .trailing:
            let y = min(rect.minY + 26, rect.midY)
            tip.move(to: CGPoint(x: rect.maxX - 1, y: y - size))
            tip.addLine(to: CGPoint(x: rect.maxX + size - 2, y: y + 2))
            tip.addLine(to: CGPoint(x: rect.maxX - 1, y: y + size))
        case .top:
            tip.move(to: CGPoint(x: rect.midX - size, y: rect.minY + 1))
            tip.addLine(to: CGPoint(x: rect.midX, y: rect.minY - size + 2))
            tip.addLine(to: CGPoint(x: rect.midX + size, y: rect.minY + 1))
        case .bottom:
            tip.move(to: CGPoint(x: rect.midX - size, y: rect.maxY - 1))
            tip.addLine(to: CGPoint(x: rect.midX, y: rect.maxY + size - 2))
            tip.addLine(to: CGPoint(x: rect.midX + size, y: rect.maxY - 1))
        }
        tip.closeSubpath()
        path.addPath(tip)
        return path
    }
}

// MARK: - Confetti

/// A one-shot burst of confetti in Akifi's and Аки's colours, fired each
/// time `trigger` changes. Nothing with Reduce Motion.
struct ConfettiBurst: View {
    let trigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    private static let duration: Double = 2.6
    private static let gravity: Double = 900

    private struct Piece {
        let vx, vy, spin, size: Double
        let color: Color
        let isCircle: Bool
    }

    private static let pieces: [Piece] = {
        var seed: UInt64 = 0xC0FFEE
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        let colors = ["#3B82F6", "#F67E6F", "#FCD45E", "#10B981", "#8B5CF6", "#FD9F7B", "#F472B6"].map { Color(hex: $0) }
        return (0..<80).map { i in
            Piece(
                vx: (next() - 0.5) * 620,
                vy: -(240 + next() * 460),
                spin: (next() - 0.5) * 14,
                size: 6 + next() * 6,
                color: colors[i % colors.count],
                isCircle: i % 4 == 0
            )
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: start == nil)) { context in
            Canvas { gc, size in
                guard let start else { return }
                let t = context.date.timeIntervalSince(start)
                guard t >= 0, t < Self.duration else { return }
                let origin = CGPoint(x: size.width / 2, y: size.height * 0.32)
                let fade = t > Self.duration - 0.7 ? (Self.duration - t) / 0.7 : 1
                for piece in Self.pieces {
                    let x = origin.x + piece.vx * t
                    let y = origin.y + piece.vy * t + 0.5 * Self.gravity * t * t
                    var p = gc
                    p.opacity = fade
                    p.translateBy(x: x, y: y)
                    p.rotate(by: .radians(piece.spin * t))
                    let rect = CGRect(x: -piece.size / 2, y: -piece.size / 4, width: piece.size, height: piece.size / 2)
                    let shape = piece.isCircle ? Path(ellipseIn: CGRect(x: -3, y: -3, width: 6, height: 6)) : Path(roundedRect: rect, cornerRadius: 1.5)
                    p.fill(shape, with: .color(piece.color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, _ in
            guard !reduceMotion else { return }
            let fired = Date()
            start = fired
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.duration))
                if start == fired { start = nil }
            }
        }
    }
}

// MARK: - Mini account card

/// A small account card in the real card look (`AccountCardLook` at full
/// colour, its texture, the card ink) — the welcome hero's floating cards
/// and the value-prop pages. Decorative.
struct WelcomeMiniAccountCard: View {
    let name: String
    let icon: String
    let amount: String
    let colorHex: String
    var texture: AccountCardTexture?
    var isShared = false
    var width: CGFloat = 172

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = AccountCardLook(colorHex: colorHex, tint: 100, texture: texture?.rawValue)
        let palette = AccountCardPalette.forLook(look, scheme: scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(verbatim: icon)
                    .font(.footnote)
                    .frame(width: 26, height: 26)
                    .background(palette.iconTileFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(verbatim: name)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isShared {
                    Image(systemName: "person.2.fill")
                        .font(.caption2)
                }
            }
            Spacer(minLength: 6)
            Text(verbatim: amount)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(palette.primary)
        .frame(height: width * 0.42, alignment: .topLeading)
        .accountColorCard(look)
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

/// A floating glass chip («☕ Кафе»). Decorative.
struct WelcomeGlassChip: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: icon)
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .akifiGlass()
        .accessibilityHidden(true)
    }
}

// MARK: - Auth screen header

/// Аки and a large title over the backdrop — the top of every auth sheet.
struct AuthScreenHeader<Accessory: View>: View {
    let mood: AkiMood
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    @ScaledMetric(relativeTo: .largeTitle) private var akiSize: CGFloat = 112
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .topTrailing) {
                AkiAnimatedView(mood: mood)
                    .frame(width: min(akiSize, typeSize.isAccessibilitySize ? 96 : 140),
                           height: min(akiSize, typeSize.isAccessibilitySize ? 96 : 140))
                accessory
            }
            VStack(spacing: 8) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension AuthScreenHeader where Accessory == EmptyView {
    init(mood: AkiMood, title: String, subtitle: String? = nil) {
        self.init(mood: mood, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A small glass badge next to Аки's head: «?» while he thinks, an
/// envelope bobbing while he waits for the mail.
struct AkiBadge: View {
    let systemImage: String
    var bobs = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.accent)
            .frame(width: 44, height: 44)
            .akifiGlass(in: Circle())
            .offset(x: 18, y: up ? -14 : -4)
            .rotationEffect(.degrees(up ? 8 : -6))
            .onAppear {
                guard bobs, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { up = true }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Auth sheet chrome

extension View {
    /// The auth sheets: the backdrop behind their scroll content, the app
    /// tint (no tab view sets it signed out).
    func authSheetBackground() -> some View {
        background { AuthBackdrop() }
            .tint(Color.accent)
    }
}
