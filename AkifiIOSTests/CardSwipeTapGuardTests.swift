import XCTest
@testable import AkifiIOS

/// A swipe through Home's accounts must not toggle the eye under the
/// finger (device, 2026-11-30).
@MainActor
final class CardSwipeTapGuardTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testAPlainTapIsATap() {
        XCTAssertTrue(CardSwipeTapGuard().allowsTap(now: start))
    }

    func testNoTapWhileTheCardIsBeingDragged() {
        let guardian = CardSwipeTapGuard()
        guardian.dragChanged()
        XCTAssertFalse(guardian.allowsTap(now: start))
    }

    func testTheSwipesTouchUpIsNotATap() {
        let guardian = CardSwipeTapGuard()
        guardian.dragChanged()
        guardian.dragEnded(now: start)
        // The button's action right after the pan ended.
        XCTAssertFalse(guardian.allowsTap(now: start.addingTimeInterval(0.05)))
        XCTAssertFalse(guardian.allowsTap(now: start.addingTimeInterval(CardSwipeTapGuard.grace - 0.01)))
        // A deliberate tap a moment later works.
        XCTAssertTrue(guardian.allowsTap(now: start.addingTimeInterval(CardSwipeTapGuard.grace + 0.1)))
    }
}
