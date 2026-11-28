import XCTest
@testable import AkifiIOS

/// Home's account cards: the deck's slots and the carousel's motion
/// (Settings → «Карты счетов», 1.6.1).
final class AccountDeckLayoutTests: XCTestCase {

    // MARK: Deck

    func testDepthWrapsAroundFromTheSelectedCard() {
        XCTAssertEqual(AccountDeckLayout.depth(of: 2, selected: 2, count: 5), 0)
        XCTAssertEqual(AccountDeckLayout.depth(of: 3, selected: 2, count: 5), 1)
        XCTAssertEqual(AccountDeckLayout.depth(of: 0, selected: 2, count: 5), 3)
        XCTAssertEqual(AccountDeckLayout.depth(of: 1, selected: 2, count: 5), 4)
        XCTAssertEqual(AccountDeckLayout.depth(of: 0, selected: 0, count: 0), 0, "no accounts never divides by zero")
    }

    func testCollapsedTheNextCardsPeekOutAboveTheFrontOne() {
        let count = 5, selected = 1
        let slots = (0..<count).map { AccountDeckLayout.slot(index: $0, selected: selected, count: count, fanned: false) }
        let front = slots[selected]
        XCTAssertEqual(front.depth, 0)
        XCTAssertEqual(front.scale, 1)
        XCTAssertEqual(front.y, AccountDeckLayout.peek * CGFloat(AccountDeckLayout.maxBehind))
        XCTAssertEqual(front.zIndex, slots.map(\.zIndex).max(), "the front card is on top")

        let right = slots[2], farther = slots[3]
        XCTAssertEqual(right.depth, 1)
        XCTAssertEqual(right.y, front.y - AccountDeckLayout.peek, "one strip above the front card")
        XCTAssertLessThan(right.scale, 1)
        XCTAssertLessThan(farther.scale, right.scale, "deeper is narrower")
        XCTAssertEqual(farther.y, 0)
        XCTAssertTrue([right, farther].allSatisfy(\.isVisible))

        // Beyond `maxBehind` the cards wait unseen.
        XCTAssertFalse(slots[4].isVisible)
        XCTAssertFalse(slots[0].isVisible)
        XCTAssertEqual(Set(slots.map(\.zIndex)).count, count, "no two cards on the same layer")
    }

    func testFewAccountsShowNoEmptyStrips() {
        let single = AccountDeckLayout.slot(index: 0, selected: 0, count: 1, fanned: false)
        XCTAssertEqual(single.y, 0, "one account: no strip above it")
        let pairFront = AccountDeckLayout.slot(index: 1, selected: 1, count: 2, fanned: false)
        XCTAssertEqual(pairFront.y, AccountDeckLayout.peek, "two accounts: one strip")
    }

    func testFannedOutEveryCardShowsItsHeaderWithTheSelectedAtTheBottom() {
        let count = 4, selected = 2
        let slots = (0..<count).map { AccountDeckLayout.slot(index: $0, selected: selected, count: count, fanned: true) }
        XCTAssertTrue(slots.allSatisfy(\.isVisible))
        XCTAssertTrue(slots.allSatisfy { $0.scale == 1 })
        XCTAssertEqual(slots[selected].y, AccountDeckLayout.fannedPeek * CGFloat(count - 1))
        XCTAssertEqual(Set(slots.map(\.y)).count, count, "one strip each")
        XCTAssertEqual(slots.map(\.y).min(), 0)
    }

    // MARK: Carousel

    func testTheCarouselCardTurnsAwayAsItLeaves() {
        let still = AccountCarouselMotion.transform(position: 0, reduceMotion: false)
        XCTAssertEqual(still.scale, 1)
        XCTAssertEqual(still.angle, 0)
        XCTAssertEqual(still.opacity, 1)

        let half = AccountCarouselMotion.transform(position: -0.5, reduceMotion: false)
        XCTAssertLessThan(half.scale, 1)
        XCTAssertGreaterThan(half.angle, 0, "leaving to the left turns its face right")
        let away = AccountCarouselMotion.transform(position: 1, reduceMotion: false)
        XCTAssertEqual(away.scale, AccountCarouselMotion.farScale, accuracy: 1e-9)
        XCTAssertEqual(away.angle, -AccountCarouselMotion.farAngle, accuracy: 1e-9)
        // A fast fling past one card never over-turns.
        let fling = AccountCarouselMotion.transform(position: 3, reduceMotion: false)
        XCTAssertEqual(fling.angle, away.angle, accuracy: 1e-9)
        XCTAssertEqual(fling.scale, away.scale, accuracy: 1e-9)
    }

    func testReduceMotionKeepsThePlainSlide() {
        let t = AccountCarouselMotion.transform(position: 0.7, reduceMotion: true)
        XCTAssertEqual(t.scale, 1)
        XCTAssertEqual(t.angle, 0)
        XCTAssertEqual(t.opacity, 1)
    }

    // MARK: Setting

    func testTheCarouselStaysTheDefault() {
        let suite = "AccountDeckLayoutTests.style"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let stored = defaults.string(forKey: AccountCardsStyle.storageKey).flatMap(AccountCardsStyle.init(rawValue:))
        XCTAssertNil(stored, "nothing chosen yet → Home shows the carousel (@AppStorage default)")
        XCTAssertEqual(AccountCardsStyle(rawValue: "deck"), .deck)
        XCTAssertEqual(AccountCardsStyle.allCases.map(\.titleKey), ["settings.accountCards.carousel", "settings.accountCards.deck"])
    }
}

/// Settings → «Вид категорий», back in 1.6.1 with grid and list.
final class CategoryLayoutSettingTests: XCTestCase {
    func testAChoiceMadeBefore16ComesBack() {
        XCTAssertEqual(CategoryLayout(rawValue: "wheel"), .wheel, "«Кольцо» is back («круга не вижу»)")
        XCTAssertEqual(CategoryLayout(rawValue: "list"), .list)
        XCTAssertEqual(CategoryLayout(rawValue: "grid"), .grid)
        XCTAssertEqual(CategoryLayout.storageKey, "categoryLayout", "the pre-1.6 key, so an old choice comes back")
    }

    func testTheWheelPagesEightAroundACircle() {
        XCTAssertEqual(CategoryWheelLayout.pageCount(0), 1)
        XCTAssertEqual(CategoryWheelLayout.pageCount(8), 1)
        XCTAssertEqual(CategoryWheelLayout.pageCount(9), 2)
        let items = Array(0..<11)
        XCTAssertEqual(Array(CategoryWheelLayout.page(0, of: items)), Array(0..<8))
        XCTAssertEqual(Array(CategoryWheelLayout.page(1, of: items)), [8, 9, 10])
        XCTAssertTrue(CategoryWheelLayout.page(2, of: items).isEmpty)

        let points = CategoryWheelLayout.positions(count: 4, radius: 100)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0].x, 0, accuracy: 1e-9)
        XCTAssertEqual(points[0].y, -100, accuracy: 1e-9, "the first at 12 o'clock")
        XCTAssertEqual(points[1].x, 100, accuracy: 1e-9, "then clockwise")
        for p in CategoryWheelLayout.positions(count: 8, radius: 100) {
            XCTAssertEqual((p.x * p.x + p.y * p.y).squareRoot(), 100, accuracy: 1e-9)
        }
        XCTAssertTrue(CategoryWheelLayout.positions(count: 0).isEmpty)
    }

    func testEveryLayoutHasANameInAllThreeLanguages() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkifiIOS/Localization/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try XCTUnwrap(json?["strings"] as? [String: Any])
        let keys = CategoryLayout.allCases.map(\.titleKey) + AccountCardsStyle.allCases.map(\.titleKey)
            + ["settings.categoryLayout", "settings.accountCards"]
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for lang in ["ru", "en", "es"] {
                XCTAssertNotNil(localizations[lang], "\(key) \(lang)")
            }
        }
    }
}

/// The donuts that work as a filter (Analytics «По категориям», Операции →
/// «Обзор расходов»): where a tap landed.
final class DonutHitTests: XCTestCase {
    private let plot = CGRect(x: 0, y: 0, width: 200, height: 200)

    func testTheHoleClearsAndBeyondTheRingIsIgnored() {
        XCTAssertEqual(DonutHit.hit(at: CGPoint(x: 100, y: 100), in: plot), .hole)
        XCTAssertEqual(DonutHit.hit(at: CGPoint(x: 100, y: 60), in: plot), .hole, "40 pt from the centre, inside 0.55 × 100")
        XCTAssertEqual(DonutHit.hit(at: CGPoint(x: 100, y: -30), in: plot), .outside)
        XCTAssertEqual(DonutHit.hit(at: CGPoint(x: 0, y: 0), in: CGRect.zero), .outside)
    }

    func testTheRingIsReadClockwiseFromTwelve() {
        func fraction(_ point: CGPoint) -> Double? {
            if case .slice(let f) = DonutHit.hit(at: point, in: plot) { return f }
            return nil
        }
        XCTAssertEqual(fraction(CGPoint(x: 100, y: 15)) ?? -1, 0, accuracy: 1e-9, "12 o'clock")
        XCTAssertEqual(fraction(CGPoint(x: 185, y: 100)) ?? -1, 0.25, accuracy: 1e-9, "3 o'clock")
        XCTAssertEqual(fraction(CGPoint(x: 100, y: 185)) ?? -1, 0.5, accuracy: 1e-9, "6 o'clock")
        XCTAssertEqual(fraction(CGPoint(x: 15, y: 100)) ?? -1, 0.75, accuracy: 1e-9, "9 o'clock")
        // A finger a little past the ring still counts.
        XCTAssertNotNil(fraction(CGPoint(x: 100, y: -8)))
    }

    func testAFractionPicksItsSlice() {
        let amounts: [Decimal] = [50, 30, 20]
        XCTAssertEqual(DonutHit.index(atFraction: 0, amounts: amounts), 0)
        XCTAssertEqual(DonutHit.index(atFraction: 0.49, amounts: amounts), 0)
        XCTAssertEqual(DonutHit.index(atFraction: 0.5, amounts: amounts), 1)
        XCTAssertEqual(DonutHit.index(atFraction: 0.79, amounts: amounts), 1)
        XCTAssertEqual(DonutHit.index(atFraction: 0.81, amounts: amounts), 2)
        XCTAssertEqual(DonutHit.index(atFraction: 0.999, amounts: amounts), 2)
        XCTAssertNil(DonutHit.index(atFraction: 0.3, amounts: [Decimal]()))
        XCTAssertEqual(DonutHit.index(atFraction: 0.6, amounts: [Int64(10), 10]), 1, "kopecks work the same")
    }
}

/// The tour's card goes next to the highlighted element, never on it
/// (device, 2026-11-29).
final class SpotlightTooltipLayoutTests: XCTestCase {
    private let screen: CGFloat = 874

    func testBelowWhenThereIsRoom() {
        let highlight = CGRect(x: 16, y: 160, width: 370, height: 300)
        let y = SpotlightTooltipLayout.centerY(highlight: highlight, height: 200, preferred: .below, screenHeight: screen)
        XCTAssertEqual(y - 100, highlight.maxY + SpotlightTooltipLayout.gap, "the card's top right under the ring")
    }

    func testAboveWhenBelowHasNoRoom() {
        let highlight = CGRect(x: 300, y: 720, width: 70, height: 70)
        let y = SpotlightTooltipLayout.centerY(highlight: highlight, height: 200, preferred: .below, screenHeight: screen)
        XCTAssertEqual(y + 100, highlight.minY - SpotlightTooltipLayout.gap, "the card's bottom right over the ring")
    }

    func testATallerCardMovesFurtherAway() {
        let highlight = CGRect(x: 16, y: 160, width: 370, height: 300)
        let short = SpotlightTooltipLayout.centerY(highlight: highlight, height: 140, preferred: .below, screenHeight: screen)
        let tall = SpotlightTooltipLayout.centerY(highlight: highlight, height: 220, preferred: .below, screenHeight: screen)
        XCTAssertEqual(tall - short, 40, accuracy: 1e-9, "the measured height, not a guess")
    }

    func testAHighlightFillingTheScreenPutsTheCardAtTheBottom() {
        let highlight = CGRect(x: 0, y: 70, width: 402, height: 760)
        let y = SpotlightTooltipLayout.centerY(highlight: highlight, height: 200, preferred: .above, screenHeight: screen)
        XCTAssertEqual(y, screen - SpotlightTooltipLayout.bottomMargin - 100)
    }
}
