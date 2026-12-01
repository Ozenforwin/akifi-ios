import XCTest
@testable import AkifiIOS

/// The «+» beside the minimised iOS 26 tab bar (2026-12-01).
final class TabBarMinimizeTests: XCTestCase {
    // Measured on iOS 26.5 (iPhone 17, 402 × 874): the bar is 0,791 402×83;
    // expanded platter 21,791 360×62, minimised button 28,798 48×48.
    private let wide = CGRect(x: 21, y: 791, width: 360, height: 62)
    private let round = CGRect(x: 28, y: 798, width: 48, height: 48)

    func testExpandedBarIsNotMinimized() {
        let state = TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, true), (round, false)])
        XCTAssertEqual(state, TabBarMinimizeState())
    }

    func testMinimizedBarReportsItsButton() {
        let state = TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, false), (round, true)])
        XCTAssertTrue(state.isMinimized)
        XCTAssertEqual(state.buttonMidY, 822)
    }

    /// iOS 27.2: both are visible (plus a 100 pt morph view) for ~0.8 s; the
    /// «+» goes with the start of the change, either way.
    func testDuringTheMorphThePlusFollowsTheDirection() {
        let morph = CGRect(x: 21, y: 791, width: 100, height: 54)
        let both: [(frame: CGRect, visible: Bool)] = [(round, true), (wide, true), (morph, true)]
        let shrinking = TabBarMinimizeObserver.state(barWidth: 402, subviews: both, stable: TabBarMinimizeState())
        XCTAssertTrue(shrinking.isMinimized)
        XCTAssertEqual(shrinking.buttonMidY, 822, "the round button, not the morph view")
        let growing = TabBarMinimizeObserver.state(barWidth: 402, subviews: both,
                                                   stable: TabBarMinimizeState(isMinimized: true, buttonMidY: 822))
        XCTAssertFalse(growing.isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.isStable(barWidth: 402, subviews: both))
        XCTAssertTrue(TabBarMinimizeObserver.isStable(barWidth: 402, subviews: [(round, true), (wide, false)]))
    }

    func testUnknownLayoutsKeepThePlusWhereItWas() {
        // iOS 18's classic bar: no subviews of this kind, or all wide.
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 402, subviews: []).isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, false), (round, false)]).isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 0, subviews: [(round, true)]).isMinimized)
    }

    func testPlusCentresOnTheMinimizedButton() {
        // 874 − 822 − 28 = 24: the 56 pt «+» shares the round button's centre.
        XCTAssertEqual(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 822, screenMaxY: 874, buttonSize: 56), 24)
        // Implausible measurements fall back (nil).
        XCTAssertNil(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 400, screenMaxY: 874, buttonSize: 56))
        XCTAssertNil(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 870, screenMaxY: 874, buttonSize: 56))
    }
}
