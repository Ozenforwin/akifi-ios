import SwiftUI
import XCTest
@testable import AkifiIOS

/// UX audit 2026-11-29, Home: «Доступно сегодня» on the account cards,
/// the cards at accessibility sizes, the swipe, the banners above the «+»,
/// the running glow, neutral zeros, insight tones, Аки in empty states, the
/// account form and the motion tokens.
@MainActor
final class HomeCardsAndMotionTests: XCTestCase {

    // MARK: - «Доступно сегодня» (AccountAvailableToday)

    private let rub: BudgetMath.CurrencyContext = ([:], ["USD": 1, "RUB": 90], "RUB")

    /// A period of 21 days starting today: the allowance is a 21st of what
    /// is left.
    private func metrics(limit: Int64, spent: Int64 = 0) -> BudgetMetrics {
        let cal = BudgetMath.calendar
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 20, to: start)!
        return BudgetMath.assemble(limit: limit, carryIn: 0, spent: spent, subscriptionCommitted: 0,
                                   period: (start, end), today: start)
    }

    private func budget(_ id: String, accounts: [String]? = nil, currency: String? = "RUB") -> Budget {
        Budget(id: id, userId: "u1", accountIds: accounts, amount: 21_000_00, billingPeriod: .monthly, currency: currency)
    }

    func testABudgetOnEveryAccountCoversEachCard() {
        XCTAssertTrue(AccountAvailableToday.covers(budget("b"), accountId: "a1"))
        XCTAssertTrue(AccountAvailableToday.covers(budget("b", accounts: []), accountId: "a1"), "an empty list = every account")
        XCTAssertTrue(AccountAvailableToday.covers(budget("b", accounts: ["a1", "a2"]), accountId: "a2"))
        XCTAssertFalse(AccountAvailableToday.covers(budget("b", accounts: ["a2"]), accountId: "a1"))
    }

    func testTheCardShowsTheTightestBudgetThatCoversItsAccount() {
        let budgets = [budget("all"), budget("mine", accounts: ["a1"]), budget("other", accounts: ["a2"])]
        let resolved = [
            "all": metrics(limit: 21_000_00),    // 1 000 ₽ a day
            "mine": metrics(limit: 4_200_00),    // 200 ₽ a day
            "other": metrics(limit: 2_100_00),   // 100 ₽ a day — another account's
        ]
        XCTAssertEqual(AccountAvailableToday.amount(accountId: "a1", budgets: budgets, metrics: resolved, currencyContext: rub), 200)
        XCTAssertEqual(AccountAvailableToday.amount(accountId: "a2", budgets: budgets, metrics: resolved, currencyContext: rub), 100)
        XCTAssertEqual(AccountAvailableToday.amount(accountId: "a3", budgets: budgets, metrics: resolved, currencyContext: rub), 1_000,
                       "an account with no budget of its own gets the one on every account")
    }

    func testWithoutBudgetsTheCardShowsNothing() {
        XCTAssertNil(AccountAvailableToday.amount(accountId: "a1", budgets: [], metrics: [:], currencyContext: rub))
        // A budget on another account only.
        XCTAssertNil(AccountAvailableToday.amount(
            accountId: "a1", budgets: [budget("b", accounts: ["a2"])], metrics: ["b": metrics(limit: 1_000_00)], currencyContext: rub
        ))
        // Metrics not resolved yet.
        XCTAssertNil(AccountAvailableToday.amount(accountId: "a1", budgets: [budget("b")], metrics: [:], currencyContext: rub))
    }

    func testAnOverspentBudgetShowsZeroNotNothing() {
        let value = AccountAvailableToday.amount(
            accountId: "a1", budgets: [budget("b")], metrics: ["b": metrics(limit: 1_000_00, spent: 5_000_00)], currencyContext: rub
        )
        XCTAssertEqual(value, 0)
    }

    func testItIsAnalyticsNumberWhenEveryBudgetCoversTheAccount() {
        let budgets = [budget("b1"), budget("b2", currency: "USD")]
        let resolved = ["b1": metrics(limit: 21_000_00), "b2": metrics(limit: 21_00)]  // 1 000 ₽ vs $1 a day
        let items = budgets.map { (budget: $0, metrics: resolved[$0.id]!) }
        XCTAssertEqual(
            AccountAvailableToday.amount(accountId: "a1", budgets: budgets, metrics: resolved, currencyContext: rub),
            BudgetMath.minDailySafeToSpend(items, currencyContext: rub),
            "the same number as Analytics → «Доступно на сегодня»"
        )
        XCTAssertEqual(AccountAvailableToday.amount(accountId: "a1", budgets: budgets, metrics: resolved, currencyContext: rub), 90,
                       "a dollar budget is converted before the minimum ($1 = 90 ₽)")
    }

    // MARK: - Card height at accessibility sizes

    func testAtAccessibilitySizesTheCardIsAsTallAsItsContent() {
        let aspect = AccountCoverCrop.cardAspect
        let proportional = BankCardProportionLayout.proportionalHeight(width: 370, aspect: aspect, cap: 420)
        XCTAssertEqual(BankCardProportionLayout.height(natural: 150, width: 370, aspect: aspect, cap: 420, keepsProportion: true), proportional)
        XCTAssertEqual(BankCardProportionLayout.height(natural: 600, width: 370, aspect: aspect, cap: 420, keepsProportion: true), 600)
        XCTAssertEqual(BankCardProportionLayout.height(natural: 150, width: 370, aspect: aspect, cap: 420, keepsProportion: false), 150)
    }

    func testDeckStripsGrowWithDynamicType() {
        let normal = AccountDeckLayout.slot(index: 0, selected: 0, count: 3, fanned: false)
        let large = AccountDeckLayout.slot(index: 0, selected: 0, count: 3, fanned: false, peek: 90, fannedPeek: 150)
        XCTAssertEqual(normal.y, AccountDeckLayout.peek * 2)
        XCTAssertEqual(large.y, 180, "two strips of 90 pt above the front card")
        let fanned = AccountDeckLayout.slot(index: 0, selected: 0, count: 3, fanned: true, peek: 90, fannedPeek: 150)
        XCTAssertEqual(fanned.y, 300)
    }

    // MARK: - Swipe

    private func end(_ translation: CGFloat, velocity: CGFloat = 0, cancelled: Bool = false) -> HorizontalPanGesture.End {
        HorizontalPanGesture.End(translation: translation, velocity: velocity, cancelled: cancelled)
    }

    func testASwipePastTheThresholdMovesOn() {
        XCTAssertEqual(CardSwipeOutcome.resolve(end(-100), width: 370, distance: 0.2, fling: 0.4), .next)
        XCTAssertEqual(CardSwipeOutcome.resolve(end(100), width: 370, distance: 0.2, fling: 0.4), .previous)
        XCTAssertEqual(CardSwipeOutcome.resolve(end(-40), width: 370, distance: 0.2, fling: 0.4), .stay)
    }

    func testAFlickCountsByWhereItWouldLand() {
        // 40 pt + 800 pt/s × 0.2 s = 200 pt > 0.4 × 370.
        XCTAssertEqual(CardSwipeOutcome.resolve(end(-40, velocity: -800), width: 370, distance: 0.2, fling: 0.4), .next)
        XCTAssertEqual(CardSwipeOutcome.resolve(end(40, velocity: 800), width: 370, distance: 0.2, fling: 0.4), .previous)
    }

    func testACancelledDragAlwaysSpringsBack() {
        XCTAssertEqual(CardSwipeOutcome.resolve(end(-300, cancelled: true), width: 370, distance: 0.2, fling: 0.4), .stay)
        XCTAssertEqual(CardSwipeOutcome.resolve(end(-300), width: 0, distance: 0.2, fling: 0.4), .stay, "not measured yet")
        XCTAssertEqual(CardSwipeOutcome.resolve(end(.nan), width: 370, distance: 0.2, fling: 0.4), .stay)
    }

    func testThePanStartsOnlyOnASidewaysMovement() {
        XCTAssertTrue(HorizontalPanGesture.isHorizontal(CGPoint(x: 300, y: 40)))
        XCTAssertTrue(HorizontalPanGesture.isHorizontal(CGPoint(x: -300, y: 40)))
        XCTAssertFalse(HorizontalPanGesture.isHorizontal(CGPoint(x: 40, y: 300)), "a vertical scroll that starts on a card")
        XCTAssertFalse(HorizontalPanGesture.isHorizontal(CGPoint(x: 100, y: -100)))
    }

    // MARK: - Banners above the «+»

    func testBannersSitJustAboveTheAddButton() {
        let inset = AkifiChrome.bannerBottomInset(buttonBottomInset: 95, buttonSize: 56)
        XCTAssertEqual(inset, 95 + 56 + AkifiChrome.bannerGapAboveButton)
        XCTAssertEqual(AkifiChrome.bannerBottomInset(buttonBottomInset: nil, buttonSize: 56), AkifiChrome.bannerGapAboveKeyboard,
                       "keyboard up: measured from the keyboard")
        XCTAssertEqual(AkifiChrome.bannerBottomInset(buttonBottomInset: .infinity, buttonSize: 56), AkifiChrome.bannerGapAboveKeyboard)
    }

    // MARK: - Running glow

    func testTheGlowRunsOnlyWhileSeen() {
        XCTAssertTrue(RunningGlowBorder<Capsule>.runs(reduceMotion: false, onScreen: true, scrolledIntoView: true, sceneActive: true))
        XCTAssertFalse(RunningGlowBorder<Capsule>.runs(reduceMotion: true, onScreen: true, scrolledIntoView: true, sceneActive: true))
        XCTAssertFalse(RunningGlowBorder<Capsule>.runs(reduceMotion: false, onScreen: false, scrolledIntoView: true, sceneActive: true))
        XCTAssertFalse(RunningGlowBorder<Capsule>.runs(reduceMotion: false, onScreen: true, scrolledIntoView: false, sceneActive: true))
        XCTAssertFalse(RunningGlowBorder<Capsule>.runs(reduceMotion: false, onScreen: true, scrolledIntoView: true, sceneActive: false))
    }

    func testTheGlowIsCappedAt30FramesASecond() {
        XCTAssertEqual(RunningGlowBorder<Capsule>.frameInterval, 1.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(RunningGlowBorder<Capsule>.phase(at: 1.6, period: 3.2), 180, accuracy: 1e-9)
        XCTAssertEqual(RunningGlowBorder<Capsule>.phase(at: 3.2 * 5 + 0.8, period: 3.2), 90, accuracy: 1e-6)
        XCTAssertEqual(RunningGlowBorder<Capsule>.phase(at: 10, period: 0), 0)
    }

    // MARK: - Neutral zeros

    func testAZeroAmountIsNeitherIncomeNorExpense() {
        XCTAssertFalse(AmountTone.carriesMeaning("0 ₽"))
        XCTAssertFalse(AmountTone.carriesMeaning("0,00 $"))
        XCTAssertTrue(AmountTone.carriesMeaning("+150 000 ₽"))
        XCTAssertTrue(AmountTone.carriesMeaning("-0,13 $"))
        XCTAssertEqual(AmountTone.color(for: "0 ₽", meaning: .red, neutral: .gray), .gray)
        XCTAssertEqual(AmountTone.color(for: "-43 479 ₽", meaning: .red, neutral: .gray), .red)
    }

    // MARK: - Insight tones

    func testABigExpenseIsAFactNotAnAlarm() {
        XCTAssertEqual(InsightTone.of(.bigSingleExpense), .info)
        XCTAssertNil(InsightTone.of(.bigSingleExpense).cardTint, "a plain card")
        XCTAssertEqual(InsightTone.of(.monthMoreExpensive), .alarm, "red stays for going over")
        XCTAssertEqual(InsightTone.of(.budgetWarning), .caution)
        XCTAssertEqual(InsightTone.of(.savingsMilestone), .positive)
        XCTAssertNotNil(InsightTone.of(.budgetWarning).cardTint)
    }

    // MARK: - Аки in empty states

    func testAkiMoodFollowsTheEmptyStatesSubject() {
        XCTAssertEqual(EmptyStateView.mood(for: "tray"), .peek)
        XCTAssertEqual(EmptyStateView.mood(for: "tray.fill"), .peek)
        XCTAssertEqual(EmptyStateView.mood(for: "magnifyingglass"), .peek)
        XCTAssertEqual(EmptyStateView.mood(for: "target"), .happy)
        XCTAssertEqual(EmptyStateView.mood(for: "flag.checkered"), .fire)
        XCTAssertEqual(EmptyStateView.mood(for: "exclamationmark.triangle"), .worried)
        XCTAssertEqual(EmptyStateView.mood(for: "bell.slash"), .sleepy)
        XCTAssertEqual(EmptyStateView.mood(for: "wallet.bifold.fill"), .calm)
        XCTAssertEqual(EmptyStateView.mood(for: "percent"), .calm)
    }

    func testEmptyStateViewKeepsItsOldCallShape() {
        // The trailing closure is still the action (other screens call it so).
        var tapped = false
        let view = EmptyStateView(title: "t", systemImage: "target", description: "d", actionTitle: "a") { tapped = true }
        view.action?()
        XCTAssertTrue(tapped)
        XCTAssertNil(view.mood)
    }

    // MARK: - Account form

    func testTheBalanceShowsItsDigitsGrouped() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(AccountFormView.groupedBalanceText("412350", locale: en), "412,350")
        XCTAssertEqual(AccountFormView.groupedBalanceText("640.55", locale: en), "640.55")
        XCTAssertEqual(AccountFormView.groupedBalanceText("1234567,5", locale: en), "1,234,567.5", "typed fraction digits kept")
        XCTAssertEqual(AccountFormView.groupedBalanceText("12", locale: en), "12")
        XCTAssertEqual(AccountFormView.groupedBalanceText("", locale: en), "")
        XCTAssertEqual(AccountFormView.groupedBalanceText("12a", locale: en), "12a", "not a number: untouched")
        let ru = AccountFormView.groupedBalanceText("412350", locale: Locale(identifier: "ru_RU"))
        XCTAssertEqual(ru.filter(\.isNumber), "412350")
        XCTAssertEqual(ru.count, 7, "one group separator")
    }

    func testTheFormAsksOnlyWhenSomethingChanged() {
        let opened = AccountFormView.Snapshot(name: "Карта", icon: "💳", color: "#4ADE80", currency: "RUB",
                                              balanceText: "100", tint: 0, texture: nil)
        XCTAssertFalse(AccountFormView.hasUnsavedChanges(initial: opened, current: opened))
        XCTAssertFalse(AccountFormView.hasUnsavedChanges(initial: nil, current: opened), "not opened yet")
        var renamed = opened
        renamed.name = "Карта 2"
        XCTAssertTrue(AccountFormView.hasUnsavedChanges(initial: opened, current: renamed))
        var recoloured = opened
        recoloured.color = "#60A5FA"
        XCTAssertTrue(AccountFormView.hasUnsavedChanges(initial: opened, current: recoloured))
    }

    func testEveryAccountColourHasAName() {
        XCTAssertEqual(AccountFormView.palette.count, 10)
        XCTAssertEqual(Set(AccountFormView.palette.map(\.hex)).count, 10)
        for colour in AccountFormView.palette {
            let name = String(localized: String.LocalizationValue(colour.nameKey))
            XCTAssertNotEqual(name, colour.nameKey, "\(colour.nameKey) is in the catalog")
        }
    }

    // MARK: - Motion tokens

    func testReduceMotionHasNoSprings() {
        for motion in AkifiMotion.allCases {
            let reduced = motion.curve(reduceMotion: true)
            XCTAssertFalse(reduced.isSpring, "\(motion) bounces under Reduce Motion")
            switch reduced {
            case .easeOut(let d), .easeInOut(let d): XCTAssertEqual(d, AkifiMotion.reducedDuration)
            case .spring: XCTFail()
            }
        }
    }

    func testMovingTokensSpringWithoutReduceMotion() {
        XCTAssertTrue(AkifiMotion.commit.curve(reduceMotion: false).isSpring)
        XCTAssertTrue(AkifiMotion.settle.curve(reduceMotion: false).isSpring)
        XCTAssertTrue(AkifiMotion.reveal.curve(reduceMotion: false).isSpring)
        XCTAssertFalse(AkifiMotion.fade.curve(reduceMotion: false).isSpring, "a fade does not overshoot")
        XCTAssertEqual(AkifiMotion.commit.curve(reduceMotion: false), .spring(response: 0.38, dampingFraction: 0.82),
                       "the carousel's swipe kept its feel")
    }

    func testSlidesBecomeFadesUnderReduceMotion() {
        XCTAssertEqual(AkifiMotion.transitionKind(from: .top, reduceMotion: false), .move(.top))
        XCTAssertEqual(AkifiMotion.transitionKind(from: .bottom, reduceMotion: false), .move(.bottom))
        XCTAssertEqual(AkifiMotion.transitionKind(from: .top, reduceMotion: true), .opacity)
        XCTAssertEqual(AkifiMotion.transitionKind(from: .leading, reduceMotion: true), .opacity)
    }
}
