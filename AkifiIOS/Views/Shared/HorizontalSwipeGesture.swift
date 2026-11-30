import SwiftUI
import UIKit

/// A UIKit-backed pan gesture that only starts when the user drags
/// predominantly horizontally. Designed to coexist with an enclosing
/// `ScrollView` so vertical pans are never swallowed.
///
/// Standard iOS pattern for swipe-to-delete rows inside vertical scrollers.
///
/// Prefer `HorizontalPanGesture` (below): laid over content as a view, this
/// one swallows the taps of buttons underneath it (the insight card's ✕).
struct HorizontalSwipeGesture: UIViewRepresentable {
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let recognizer = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        recognizer.delegate = context.coordinator
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onChanged = onChanged
        context.coordinator.onEnded = onEnded
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onChanged: onChanged, onEnded: onEnded)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onChanged: (CGFloat) -> Void
        var onEnded: (CGFloat) -> Void

        init(onChanged: @escaping (CGFloat) -> Void, onEnded: @escaping (CGFloat) -> Void) {
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            let translation = g.translation(in: g.view)
            switch g.state {
            case .changed:
                onChanged(translation.x)
            case .ended, .cancelled, .failed:
                onEnded(translation.x)
            default:
                break
            }
        }

        /// Only begin recognition when the user's initial direction is
        /// clearly horizontal. This check runs once at gesture start — after
        /// that, the system manages the lifecycle normally.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        /// Allow the enclosing ScrollView's pan recogniser to run alongside
        /// ours, so vertical scrolling works even when the user's finger is
        /// on a card. We'll still decline to start in `shouldBegin` when the
        /// motion is vertical.
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

// MARK: - Horizontal pan as a SwiftUI gesture

/// The same horizontal-only pan as `HorizontalSwipeGesture`, attached with
/// `.gesture(_:)` (iOS 18 `UIGestureRecognizerRepresentable`) instead of a
/// UIKit view laid over the content — so buttons and menus inside the
/// swiped view keep their taps. For Home's account carousel and deck (UX
/// audit, 2026-11-29): a `DragGesture` there had no direction check (the
/// carousel) or checked it only while moving (the deck), and a drag the
/// system cancelled left the card where the finger had pulled it.
///
/// - It begins only when the finger moves more sideways than up / down, so
///   a vertical scroll that starts on a card never moves the card.
/// - `onEnded` always comes — with `cancelled: true` when the system took
///   the touch away (a scroll won, an alert came up); callers snap back.
struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    struct End: Equatable {
        /// Horizontal travel, points (negative = to the left).
        var translation: CGFloat
        /// Horizontal speed at release, points per second.
        var velocity: CGFloat
        /// The system ended the drag, not the finger.
        var cancelled: Bool

        /// Where the drag would come to rest with this speed — the same
        /// idea as `DragGesture.Value.predictedEndTranslation` (UIKit's
        /// normal deceleration, ~0.2 s of travel at release speed).
        var predictedTranslation: CGFloat { translation + velocity * 0.2 }
    }

    var isEnabled = true
    var onChanged: (CGFloat) -> Void
    var onEnded: (End) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.maximumNumberOfTouches = 1
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != isEnabled { recognizer.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed:
            onChanged(translation)
        case .ended:
            onEnded(End(translation: translation, velocity: recognizer.velocity(in: recognizer.view).x, cancelled: false))
        case .cancelled, .failed:
            onEnded(End(translation: translation, velocity: 0, cancelled: true))
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Starts only on a mostly-horizontal movement.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return HorizontalPanGesture.isHorizontal(velocity)
        }

        /// The scroll view keeps its own pan; ours declines vertical starts.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }

    /// Mostly sideways: more horizontal than vertical speed.
    nonisolated static func isHorizontal(_ velocity: CGPoint) -> Bool {
        abs(velocity.x) > abs(velocity.y)
    }
}
