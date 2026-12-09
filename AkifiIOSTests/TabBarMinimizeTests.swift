import Observation
import XCTest
@testable import AkifiIOS

/// The «+» beside the minimised iOS 26 tab bar (2026-12-01).
final class TabBarMinimizeTests: XCTestCase {
    // Measured on iOS 26.5 (iPhone 17, 402 × 874): the bar is 0,791 402×83;
    // expanded platter 21,791 360×62, minimised button 28,798 48×48.
    private let wide = CGRect(x: 21, y: 791, width: 360, height: 62)
    private let round = CGRect(x: 28, y: 798, width: 48, height: 48)

    func testExpandedBarIsNotMinimized() {
        let state = TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, true), (round, false)], rendering: .liquidGlass)
        XCTAssertEqual(state, TabBarMinimizeState())
    }

    func testMinimizedBarReportsItsButton() {
        let state = TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, false), (round, true)], rendering: .liquidGlass)
        XCTAssertTrue(state.isMinimized)
        XCTAssertEqual(state.buttonMidY, 822)
    }

    /// iOS 27.2: both are visible (plus a 100 pt morph view) for ~0.8 s; the
    /// «+» goes with the start of the change, either way.
    func testDuringTheMorphThePlusFollowsTheDirection() {
        let morph = CGRect(x: 21, y: 791, width: 100, height: 54)
        let both: [(frame: CGRect, visible: Bool)] = [(round, true), (wide, true), (morph, true)]
        let shrinking = TabBarMinimizeObserver.state(barWidth: 402, subviews: both, stable: TabBarMinimizeState(), rendering: .liquidGlass)
        XCTAssertTrue(shrinking.isMinimized)
        XCTAssertEqual(shrinking.buttonMidY, 822, "the round button, not the morph view")
        let growing = TabBarMinimizeObserver.state(barWidth: 402, subviews: both,
                                                   stable: TabBarMinimizeState(isMinimized: true, buttonMidY: 822), rendering: .liquidGlass)
        XCTAssertFalse(growing.isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.isStable(barWidth: 402, subviews: both))
        XCTAssertTrue(TabBarMinimizeObserver.isStable(barWidth: 402, subviews: [(round, true), (wide, false)]))
    }

    /// iOS 18.6, iPhone 11 (414 pt): the classic bar's full-width
    /// background and its four narrow tab buttons read as the iOS 26 morph,
    /// and the «+» dropped onto «Бюджеты» (2026-12-09). Before iOS 26 the
    /// bar never minimises.
    func testClassicBarNeverMinimizes() {
        let background = CGRect(x: 0, y: 813, width: 414, height: 83)
        let tabs: [(frame: CGRect, visible: Bool)] = (0..<4).map { i in
            (CGRect(x: 2 + CGFloat(i) * 103.5, y: 814, width: 99, height: 48), true)
        }
        let state = TabBarMinimizeObserver.state(barWidth: 414, subviews: [(background, true)] + tabs,
                                                 rendering: .material)
        XCTAssertEqual(state, TabBarMinimizeState())
        // The same shape on iOS 26 is the morph — still read as one there.
        XCTAssertTrue(TabBarMinimizeObserver.state(barWidth: 414, subviews: [(background, true)] + tabs,
                                                   rendering: .liquidGlass).isMinimized)
    }

    func testUnknownLayoutsKeepThePlusWhereItWas() {
        // iOS 18's classic bar: no subviews of this kind, or all wide.
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 402, subviews: [], rendering: .liquidGlass).isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 402, subviews: [(wide, false), (round, false)], rendering: .liquidGlass).isMinimized)
        XCTAssertFalse(TabBarMinimizeObserver.state(barWidth: 0, subviews: [(round, true)], rendering: .liquidGlass).isMinimized)
    }

    func testPlusCentresOnTheMinimizedButton() {
        // 874 − 822 − 28 = 24: the 56 pt «+» shares the round button's centre.
        XCTAssertEqual(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 822, screenMaxY: 874, buttonSize: 56), 24)
        // Implausible measurements fall back (nil).
        XCTAssertNil(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 400, screenMaxY: 874, buttonSize: 56))
        XCTAssertNil(AkifiChrome.floatingButtonBottomInset(besideMinimizedBarMidY: 870, screenMaxY: 874, buttonSize: 56))
    }

    // MARK: - Placement

    func testPlusSitsBesideTheMinimisedButtonOtherwiseAboveTheBar() {
        let minimised = TabBarMinimizeState(isMinimized: true, buttonMidY: 822)
        // Beside the round button: centred on it, 874 − 822 − 28.
        XCTAssertEqual(TabBarPlacement.addButtonBottomInset(minimize: minimised, tabBarTop: 791, screenMaxY: 874), 24)
        // Expanded: the bar's top plus the gap, 874 − 791 + 12.
        XCTAssertEqual(TabBarPlacement.addButtonBottomInset(minimize: TabBarMinimizeState(), tabBarTop: 791, screenMaxY: 874), 95)
        // A minimised state without a usable button: above the bar.
        let odd = TabBarMinimizeState(isMinimized: true, buttonMidY: 400)
        XCTAssertEqual(TabBarPlacement.addButtonBottomInset(minimize: odd, tabBarTop: 791, screenMaxY: 874), 95)
    }

    @MainActor
    func testPlacementKeepsTopsPerTabAndIgnoresRepeats() {
        let placement = TabBarPlacement()
        placement.reportTop(791, from: .home)
        placement.reportTop(874, from: .budgets)
        XCTAssertEqual(placement.tops, [.home: 791, .budgets: 874])
        XCTAssertEqual(placement.addButtonBottomInset(selectedTab: .home, screenMaxY: 874), 95)

        let woken = Flag()
        withObservationTracking { _ = placement.tops } onChange: { woken.value = true }
        placement.reportTop(791, from: .home)
        XCTAssertFalse(woken.value, "the same top again doesn't wake the «+»")
        placement.reportTop(780, from: .home)
        XCTAssertTrue(woken.value)
    }
}

/// Set from an observation callback (`@Sendable`), read after it.
private final class Flag: @unchecked Sendable {
    var value = false
}
