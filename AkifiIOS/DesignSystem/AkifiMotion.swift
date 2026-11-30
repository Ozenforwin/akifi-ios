import SwiftUI

/// The app's motion tokens (UX audit, 2026-11-29: about thirteen ad-hoc
/// springs — 0.38/0.82, 0.45/0.8, 0.3/0.7, … — and Reduce Motion honoured
/// in some places only). Four values, each with Reduce Motion built in:
///
/// | Token | When | Normal | Reduce Motion |
/// |---|---|---|---|
/// | `commit` | a user's action lands: a card swiped away, brought forward, dismissed | spring 0.38 / 0.82 | ease-out 0.2 s |
/// | `settle` | something springs back or rolls to a new value: a cancelled drag, numbers, dots | spring 0.3 / 0.8 | ease-out 0.2 s |
/// | `reveal` | something appears, expands or collapses: a pinned bar, a fanned deck, a bar fill | spring 0.45 / 0.86 | ease-in-out 0.2 s |
/// | `fade` | a cross-fade, no movement | ease-in-out 0.25 s | ease-in-out 0.2 s |
///
/// Reduced motion keeps short, unbouncy timing curves (a change still
/// shows, nothing overshoots) and `transition(from:reduceMotion:)` drops
/// sliding for a fade. Pure, unit-tested (`AkifiMotionTests`).
enum AkifiMotion: CaseIterable, Sendable {
    case commit
    case settle
    case reveal
    case fade

    /// A timing curve as data — `Animation` itself can't be inspected.
    enum Curve: Equatable, Sendable {
        case spring(response: Double, dampingFraction: Double)
        case easeOut(duration: Double)
        case easeInOut(duration: Double)

        var animation: Animation {
            switch self {
            case let .spring(response, dampingFraction): .spring(response: response, dampingFraction: dampingFraction)
            case let .easeOut(duration): .easeOut(duration: duration)
            case let .easeInOut(duration): .easeInOut(duration: duration)
            }
        }

        /// Springs and bounces are what Reduce Motion asks to avoid.
        var isSpring: Bool {
            if case .spring = self { return true }
            return false
        }
    }

    /// Duration of every curve under Reduce Motion.
    static let reducedDuration: Double = 0.2

    func curve(reduceMotion: Bool) -> Curve {
        if reduceMotion {
            switch self {
            case .commit, .settle: return .easeOut(duration: Self.reducedDuration)
            case .reveal, .fade: return .easeInOut(duration: Self.reducedDuration)
            }
        }
        switch self {
        case .commit: return .spring(response: 0.38, dampingFraction: 0.82)
        case .settle: return .spring(response: 0.3, dampingFraction: 0.8)
        case .reveal: return .spring(response: 0.45, dampingFraction: 0.86)
        case .fade: return .easeInOut(duration: 0.25)
        }
    }

    func animation(reduceMotion: Bool) -> Animation {
        curve(reduceMotion: reduceMotion).animation
    }

    // MARK: Transitions

    /// How an inserted / removed view moves, as data.
    enum TransitionKind: Equatable, Sendable {
        /// Slides in from (out to) the edge while fading.
        case move(Edge)
        /// Fades only.
        case opacity
    }

    /// A view coming in from `edge`: a slide with a fade, a plain fade under
    /// Reduce Motion.
    static func transitionKind(from edge: Edge, reduceMotion: Bool) -> TransitionKind {
        reduceMotion ? .opacity : .move(edge)
    }

    static func transition(from edge: Edge, reduceMotion: Bool) -> AnyTransition {
        switch transitionKind(from: edge, reduceMotion: reduceMotion) {
        case .move(let edge): .move(edge: edge).combined(with: .opacity)
        case .opacity: .opacity
        }
    }

    /// In from `insertion`, out to `removal`; fades only under Reduce Motion.
    static func transition(in insertion: Edge, out removal: Edge, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: insertion).combined(with: .opacity),
            removal: .move(edge: removal).combined(with: .opacity)
        )
    }
}

/// `withAnimation` with a motion token.
@MainActor
@discardableResult
func withAkifiMotion<Result>(_ motion: AkifiMotion, reduceMotion: Bool, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(motion.animation(reduceMotion: reduceMotion), body)
}

/// `.animation(_:value:)` with a motion token; reads Reduce Motion itself.
private struct AkifiMotionModifier<Value: Equatable>: ViewModifier {
    let motion: AkifiMotion
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduceMotion: reduceMotion), value: value)
    }
}

/// `.transition` from an edge that turns into a fade under Reduce Motion.
private struct AkifiEdgeTransitionModifier: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(AkifiMotion.transition(from: edge, reduceMotion: reduceMotion))
    }
}

extension View {
    /// Animates changes of `value` with a motion token (Reduce Motion built in).
    func akifiAnimation<Value: Equatable>(_ motion: AkifiMotion, value: Value) -> some View {
        modifier(AkifiMotionModifier(motion: motion, value: value))
    }

    /// Slides in from / out to `edge` with a fade; only fades under Reduce Motion.
    func akifiTransition(from edge: Edge) -> some View {
        modifier(AkifiEdgeTransitionModifier(edge: edge))
    }
}
