import SwiftUI
import UIKit

/// Press, hold, and keep dragging — one touch, one gesture. SwiftUI's
/// `LongPressGesture.sequenced(before: DragGesture())` blocks the scroll
/// view it sits in; a UIKit long press doesn't until it is recognised, and
/// then owns the touch (the scroll view's pan can no longer start).
///
/// While a finger is held near the top or bottom edge, the enclosing
/// scroll view scrolls — only while the finger is over `draggable`, so it
/// stops at the end of what can be arranged instead of running on through
/// the page. `onMoved` keeps coming with the new location.
struct HoldAndDragGesture: UIGestureRecognizerRepresentable {
    var isEnabled = true
    /// Shorter than this, or moving before it is up, a touch is left to the
    /// scroll view.
    var holdDuration: TimeInterval
    /// A touch that starts right of this (window points) is a drag at once:
    /// the column of grips. nil = none.
    var gripMinX: CGFloat?
    /// What can be dragged, top to bottom.
    var draggable: ClosedRange<CGFloat>
    /// Locations are in the space of the view the gesture is attached to.
    var onBegan: (CGPoint) -> Void
    var onMoved: (CGPoint) -> Void
    var onEnded: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = holdDuration
        recognizer.isEnabled = isEnabled
        recognizer.delegate = context.coordinator
        context.coordinator.holdDuration = holdDuration
        context.coordinator.gripMinX = gripMinX
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.isEnabled != isEnabled { recognizer.isEnabled = isEnabled }
        context.coordinator.holdDuration = holdDuration
        context.coordinator.gripMinX = gripMinX
        // Never in the middle of a touch: the hold that opens a mode
        // changes the duration for the NEXT touch.
        if recognizer.state == .possible, recognizer.minimumPressDuration != holdDuration {
            recognizer.minimumPressDuration = holdDuration
        }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let location = context.converter.localLocation
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began:
            coordinator.onMoved = onMoved
            coordinator.draggable = draggable
            coordinator.begin(recognizer, at: location)
            onBegan(location)
        case .changed:
            coordinator.onMoved = onMoved
            onMoved(coordinator.location(otherwise: location))
        case .ended, .cancelled, .failed:
            coordinator.end()
            recognizer.minimumPressDuration = holdDuration
            onEnded()
        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onMoved: ((CGPoint) -> Void)?
        var draggable: ClosedRange<CGFloat> = 0...0
        var holdDuration: TimeInterval = 0
        var gripMinX: CGFloat?

        private weak var recognizer: UIGestureRecognizer?
        private weak var scrollView: UIScrollView?
        /// From the scroll view's content to the gesture's view. SwiftUI's
        /// own conversion doesn't follow the content while it scrolls under
        /// the finger; the content's coordinates do.
        private var shift: CGPoint = .zero
        private var link: CADisplayLink?

        func begin(_ recognizer: UIGestureRecognizer, at location: CGPoint) {
            end()
            guard let window = recognizer.view?.window,
                  let scrollView = Self.scrollView(at: recognizer.location(in: window), in: window) else { return }
            self.recognizer = recognizer
            self.scrollView = scrollView
            let point = recognizer.location(in: scrollView)
            shift = CGPoint(x: location.x - point.x, y: location.y - point.y)
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func end() {
            link?.invalidate()
            link = nil
            scrollView = nil
        }

        /// A hold over a button is a hold, not a press: buttons wait until
        /// it fails — which a tap makes it do the moment the finger lifts.
        /// Pans (scrolling, swiping the cards) don't wait.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }

        /// Asked as the finger comes down — in time to choose how long this
        /// touch has to hold.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if let hold = recognizer as? UILongPressGestureRecognizer, hold.state == .possible, hold.numberOfTouches == 0 {
                hold.minimumPressDuration = self.hold(atX: touch.location(in: nil).x)
            }
            return true
        }

        /// How long a touch that starts at `x` (window points) has to hold.
        func hold(atX x: CGFloat) -> TimeInterval {
            gripMinX.map { x >= $0 } ?? false ? 0 : holdDuration
        }

        func location(otherwise fallback: CGPoint) -> CGPoint {
            guard let recognizer, let scrollView else { return fallback }
            let point = recognizer.location(in: scrollView)
            return CGPoint(x: point.x + shift.x, y: point.y + shift.y)
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let recognizer, let scrollView, let window = scrollView.window else { return end() }
            let visible = scrollView.convert(scrollView.bounds, to: window)
                .inset(by: UIEdgeInsets(top: scrollView.adjustedContentInset.top, left: 0,
                                        bottom: scrollView.adjustedContentInset.bottom, right: 0))
            let speed = EdgeScroll.speed(y: recognizer.location(in: window).y, top: visible.minY, bottom: visible.maxY)
            guard speed != 0 else { return }
            // How far the content may still slide under the finger.
            let y = location(otherwise: .zero).y
            let room = speed < 0 ? draggable.lowerBound - y : draggable.upperBound - y
            guard speed * room > 0 else { return }
            let frame = speed * CGFloat(link.targetTimestamp - link.timestamp)
            let step = abs(frame) < abs(room) ? frame : room
            let lowest = -scrollView.adjustedContentInset.top
            let highest = max(lowest, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            let target = min(max(scrollView.contentOffset.y + step, lowest), highest)
            guard abs(target - scrollView.contentOffset.y) > 0.1 else { return }
            scrollView.contentOffset.y = target
            // The content slid under a finger that stayed put.
            onMoved?(location(otherwise: .zero))
        }

        private static func scrollView(at point: CGPoint, in window: UIWindow) -> UIScrollView? {
            var view = window.hitTest(point, with: nil)
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled { return scroll }
                view = current.superview
            }
            return nil
        }
    }
}

/// How fast a list scrolls under a finger near its edge — pure, tested.
enum EdgeScroll {
    /// The zone at either edge, points.
    static let zone: CGFloat = 56
    /// Points per second right at the edge.
    static let maxSpeed: CGFloat = 520

    /// Negative = up, positive = down, 0 away from the edges.
    static func speed(y: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        guard bottom - top > zone * 2 else { return 0 }
        if y < top + zone { return -maxSpeed * min((top + zone - y) / zone, 1) }
        if y > bottom - zone { return maxSpeed * min((y - (bottom - zone)) / zone, 1) }
        return 0
    }
}
