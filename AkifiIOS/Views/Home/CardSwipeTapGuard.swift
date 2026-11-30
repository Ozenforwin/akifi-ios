import Foundation

/// Taps on a Home account card that is being swiped — or was a moment
/// ago — are the end of the swipe, not a tap.
///
/// The card travels with the finger, so a swipe that starts on the eye
/// (hide the balance) keeps the finger over the eye the whole way, and its
/// touch-up read as a tap: the balance hid itself while paging through the
/// accounts (device, 2026-11-30: «при листании счетов часто глазик скрытия
/// баланса нажимается непроизвольно»). The carousel and the deck report
/// their drags here; the card's buttons ask before acting. A button's
/// action can come just before or just after the pan's end — the grace
/// window covers both orders.
@MainActor
final class CardSwipeTapGuard {
    /// How long after a swipe a tap still counts as its end.
    static let grace: TimeInterval = 0.35

    private(set) var isDragging = false
    private var lastDragEnd: Date = .distantPast

    /// The pan moved the card.
    func dragChanged() {
        isDragging = true
    }

    /// The finger left (or the system cancelled the pan).
    func dragEnded(now: Date = Date()) {
        isDragging = false
        lastDragEnd = now
    }

    /// Whether a tap on the card's buttons is a real tap now.
    func allowsTap(now: Date = Date()) -> Bool {
        !isDragging && now.timeIntervalSince(lastDragEnd) > Self.grace
    }
}
