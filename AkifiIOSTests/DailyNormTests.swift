import XCTest
@testable import AkifiIOS

/// The widgets' daily norm (Settings → «Виджеты», 2026-11-29): `DailyNorm`,
/// the snapshot's rollover into a new period, and what Аки says in each
/// state. The fixture is shaped like the owner's November: three category
/// budgets in ₽ and ₫ on the shared RUB account «Семейный», all overspent,
/// no overall budget, 90+ days of history — the widget said «Можно ещё 0 ₽ ·
/// 0 из 0 ₽».
final class DailyNormTests: XCTestCase {

    // MARK: Fixture

    /// The device calendar: budget periods (`BudgetMath.daysMeta`) use it.
    private var cal: Calendar { SharedSnapshot.dayCalendar }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 14) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func key(_ date: Date) -> String { SharedSnapshot.dayKey(for: date, calendar: cal) }

    /// USD pivot: 1 $ = 80 ₽ = 26 000 ₫.
    private let rates: [String: Decimal] = ["USD": 1, "RUB": 80, "VND": 26_000]

    private var family: Account {
        Account(id: "acc-family", userId: "u1", name: "Семейный", icon: "👪", color: "#3B82F6",
                initialBalance: 0, isPrimary: true, currency: "RUB")
    }

    private var context: BudgetMath.CurrencyContext {
        (["acc-family": family], rates, "RUB")
    }

    private var now: Date { at(2026, 11, 29) }

    private func budget(_ id: String, _ name: String, _ amount: Int64, _ currency: String,
                        categories: [String]? = ["cat-\(UUID().uuidString)"]) -> Budget {
        Budget(id: id, userId: "u1", budgetName: name, accountIds: ["acc-family"], amount: amount,
               billingPeriod: .monthly, categoryIds: categories, isActive: true, currency: currency)
    }

    private func input(_ budget: Budget, spent: Int64, spentToday: Int64 = 0) -> DailyNorm.BudgetInput {
        let metrics = BudgetMath.assemble(
            limit: budget.amount, carryIn: 0, spent: spent, subscriptionCommitted: 0,
            period: (at(2026, 11, 1, 0), at(2026, 11, 30, 0)), today: now
        )
        return DailyNorm.BudgetInput(budget: budget, metrics: metrics, spentToday: spentToday)
    }

    /// Байк 3 000 000 ₫ (spent 3 338 480 ₫), Спорт 4 000 000 ₫ (4 076 225 ₫),
    /// Питание 40 000 ₽ (68 946 ₽) — minor units ×100.
    private var ownersBudgets: [DailyNorm.BudgetInput] {
        [
            input(budget("b-bike", "Байк", 3_000_000_00, "VND"), spent: 3_338_480_00),
            input(budget("b-sport", "Спорт", 4_000_000_00, "VND"), spent: 4_076_225_00),
            input(budget("b-food", "Питание", 40_000_00, "RUB"), spent: 68_946_00),
        ]
    }

    /// 90+ days: 400 000 ₫ a day on the ₫ card, 1 500 ₽ every third day on
    /// «Семейный»; 120 000 ₫ today; one old row outside the window.
    private var ownersHistory: [DailyNorm.Expense] {
        var rows: [DailyNorm.Expense] = []
        for offset in 1...90 {
            let day = key(cal.date(byAdding: .day, value: -offset, to: now)!)
            rows.append(.init(day: day, accountId: "acc-vnd", amount: 400_000_00, currency: "VND"))
            if offset % 3 == 0 {
                rows.append(.init(day: day, accountId: "acc-family", amount: 1_500_00, currency: "RUB"))
            }
        }
        rows.append(.init(day: key(cal.date(byAdding: .day, value: -120, to: now)!), accountId: "acc-vnd", amount: 99_000_000_00, currency: "VND"))
        rows.append(.init(day: key(now), accountId: "acc-vnd", amount: 120_000_00, currency: "VND"))
        return rows
    }

    private func resolve(_ source: WidgetSettings.NormSource, currency: String = "VND",
                         accounts: Set<String>? = nil, budgets: [DailyNorm.BudgetInput]? = nil,
                         expenses: [DailyNorm.Expense]? = nil) -> DailyNorm.Result {
        DailyNorm.resolve(DailyNorm.Input(
            source: source, currency: currency, accountIds: accounts,
            budgets: budgets ?? ownersBudgets, expenses: expenses ?? ownersHistory,
            currencyContext: context, now: now, calendar: cal
        ))
    }

    // MARK: The owner's November

    func test_owner_auto_usesTheHistoryAverage_notAnExhaustedCategoryBudget() {
        let r = resolve(.auto)
        // 90 × 400 000 ₫ + 30 × 1 500 ₽ (= 487 500 ₫ each) over 90 days
        // = 562 500 ₫ a day; spent today 120 000 ₫.
        XCTAssertEqual(r.state, .normal(limit: 562_500_00, spentToday: 120_000_00))
        XCTAssertEqual(r.info.basis, .average)
        XCTAssertEqual(r.info.average, 562_500_00)
        XCTAssertNil(r.info.budgetName, "no category budget sneaks in")
    }

    func test_owner_pickedBike_isExhaustedWithTheOverspend() {
        let r = resolve(.budget(id: "b-bike"))
        // «Бюджет „Байк“ исчерпан · перерасход 338 480 ₫».
        XCTAssertEqual(r.state, .exhausted(name: "Байк", overspend: 338_480_00))
        XCTAssertTrue(r.info.exhausted)
        XCTAssertEqual(r.info.periodLimit, 3_000_000_00)
        XCTAssertEqual(r.info.periodStart, "2026-11-01")
        XCTAssertEqual(r.info.periodEnd, "2026-11-30")
        XCTAssertEqual(r.info.stepMonths, 1)

        // In a ₽ widget the overspend is converted, never raw minor units.
        guard case .exhausted(_, let rub) = resolve(.budget(id: "b-bike"), currency: "RUB").state else {
            return XCTFail("exhausted")
        }
        XCTAssertEqual(Double(rub), 338_480_00.0 / 26_000 * 80, accuracy: 1)
    }

    func test_owner_customAmount_spreadsWhatIsLeftOverTheDaysLeft() {
        // 15 000 000 ₫ a month on the ₫ card: 28 × 400 000 ₫ spent before
        // today, 3 800 000 ₫ left for 29–30 Nov → 1 900 000 ₫ a day.
        let r = resolve(.custom(amount: 15_000_000_00, currency: "VND"), accounts: ["acc-vnd"])
        XCTAssertEqual(r.state, .normal(limit: 1_900_000_00, spentToday: 120_000_00))
        XCTAssertEqual(r.leftover, 3_680_000_00)
        XCTAssertEqual(r.info.periodEnd, "2026-11-30")

        let over = resolve(.custom(amount: 10_000_000_00, currency: "VND"), accounts: ["acc-vnd"])
        XCTAssertEqual(over.state, .exhausted(name: nil, overspend: 1_320_000_00))
    }

    func test_customAmount_inAnotherCurrency_isConverted() {
        // 200 000 ₽ a month = 65 000 000 ₫.
        let r = resolve(.custom(amount: 200_000_00, currency: "RUB"), accounts: ["acc-vnd"])
        XCTAssertEqual(r.info.periodLimit, 65_000_000_00)
        guard case .normal(let limit, _) = r.state else { return XCTFail("normal") }
        XCTAssertEqual(limit, (65_000_000_00 - 28 * 400_000_00) / 2)
    }

    func test_accountsFilter_limitsTheAverage() {
        let r = resolve(.auto, accounts: ["acc-family"])
        // Only «Семейный»: 30 × 1 500 ₽ (487 500 ₫ each) over the 90 days
        // since its oldest row in the window.
        guard case .normal(let limit, let spent) = r.state else { return XCTFail("normal") }
        XCTAssertEqual(spent, 0, "today's row is on the other account")
        XCTAssertEqual(limit, 30 * 487_500_00 / 90)
    }

    // MARK: Choosing among budgets

    func test_auto_overallBudget_comparedInOneCurrency() {
        // 100 000 ₽ vs 10 000 000 ₫ (≈ 30 769 ₽): raw minor units would pick
        // the ₽ one (10 000 000 < 1 000 000 000), the right answer is ₫.
        let rub = budget("o-rub", "Общий ₽", 100_000_00, "RUB", categories: nil)
        let vnd = budget("o-vnd", "Общий ₫", 10_000_000_00, "VND", categories: [])
        let r = resolve(.auto, budgets: ownersBudgets + [input(rub, spent: 0), input(vnd, spent: 0)])
        XCTAssertEqual(r.info.basis, .budget)
        XCTAssertEqual(r.info.budgetName, "Общий ₫")
        guard case .normal(let limit, _) = r.state else { return XCTFail("normal") }
        // 10 000 000 ₫ over 29–30 Nov.
        XCTAssertEqual(limit, 5_000_000_00)
    }

    func test_notSet_withoutBudgetsAndHistory_orAGoneBudget() {
        XCTAssertEqual(resolve(.auto, budgets: [], expenses: []).state, .notSet)
        XCTAssertEqual(resolve(.auto, budgets: [], expenses: [.init(day: key(now), accountId: "a", amount: 1, currency: "VND")]).state,
                       .notSet, "only today: nothing to average yet")
        let gone = resolve(.budget(id: "deleted"))
        XCTAssertEqual(gone.state, .notSet)
        XCTAssertEqual(gone.info.basis, .notSet)
        XCTAssertEqual(gone.info.source, .budget)
    }

    func test_budgetWithRoomLeft_isNormalWithLeftover() {
        let b = budget("b", "Кафе", 30_000_00, "RUB")
        let r = resolve(.budget(id: "b"), currency: "RUB", budgets: [input(b, spent: 20_000_00, spentToday: 1_000_00)])
        // 10 000 ₽ over 29–30 Nov.
        XCTAssertEqual(r.state, .normal(limit: 5_000_00, spentToday: 1_000_00))
        XCTAssertEqual(r.leftover, 10_000_00)
        XCTAssertFalse(r.info.exhausted)
    }

    // MARK: Snapshot rollover (Nov 30 → Dec 1)

    private func snapshot(_ info: DailyNormInfo, limit: Int64?, leftover: Int64?, day: String) -> SharedSnapshot {
        var s = SharedSnapshot.placeholder
        s.dayKey = day
        s.dailyLimit = limit
        s.dailySpentToday = 500_00
        s.dailyLimitLeftover = leftover
        s.dailyLimitPeriodEnd = info.periodEnd
        s.dailyNorm = info
        return s
    }

    private func bikeInfo(exhausted: Bool) -> DailyNormInfo {
        var info = DailyNormInfo(source: .budget, basis: .budget)
        info.budgetName = "Байк"
        info.exhausted = exhausted
        info.overspend = exhausted ? 338_480_00 : 0
        info.periodLimit = 3_100_000_00
        info.periodStart = "2026-11-01"
        info.periodEnd = "2026-11-30"
        info.stepMonths = 1
        return info
    }

    func test_rollover_exhaustedBudget_newMonthStartsFresh() {
        let s = snapshot(bikeInfo(exhausted: true), limit: 0, leftover: 0, day: "2026-11-30")
        XCTAssertEqual(s.normState, .exhausted(name: "Байк", overspend: 338_480_00))

        let dec1 = s.rolledOver(to: at(2026, 12, 1, 8), calendar: cal)
        // 3 100 000 ₫ over 31 December days, not a stale 0.
        XCTAssertEqual(dec1.normState, .normal(limit: 100_000_00, spentToday: 0))
        XCTAssertEqual(dec1.dailyNorm?.periodStart, "2026-12-01")
        XCTAssertEqual(dec1.dailyNorm?.periodEnd, "2026-12-31")
        XCTAssertEqual(dec1.dailyLimitPeriodEnd, "2026-12-31")
        XCTAssertEqual(dec1.dailyNorm?.exhausted, false)

        // Still exhausted later the same month.
        XCTAssertEqual(s.rolledOver(to: at(2026, 11, 30, 23), calendar: cal).normState, s.normState)
    }

    func test_rollover_sameMonth_respreadsTheLeftover() {
        var info = bikeInfo(exhausted: false)
        info.periodEnd = "2026-11-30"
        let s = snapshot(info, limit: 150_000_00, leftover: 300_000_00, day: "2026-11-28")
        let nov30 = s.rolledOver(to: at(2026, 11, 30, 9), calendar: cal)
        XCTAssertEqual(nov30.normState, .normal(limit: 300_000_00, spentToday: 0))
    }

    func test_rollover_monthsLater_landsInTheRightPeriod() {
        let s = snapshot(bikeInfo(exhausted: true), limit: 0, leftover: 0, day: "2026-11-30")
        let jan = s.rolledOver(to: at(2027, 1, 15), calendar: cal)
        XCTAssertEqual(jan.dailyNorm?.periodStart, "2027-01-01")
        XCTAssertEqual(jan.dailyNorm?.periodEnd, "2027-01-31")
        XCTAssertEqual(jan.normState, .normal(limit: 100_000_00, spentToday: 0))
    }

    func test_rollover_average_staysTheSame_spentResets() {
        var info = DailyNormInfo(source: .auto, basis: .average)
        info.average = 562_500_00
        let s = snapshot(info, limit: 562_500_00, leftover: nil, day: "2026-11-30")
        XCTAssertEqual(s.rolledOver(to: at(2026, 12, 1), calendar: cal).normState, .normal(limit: 562_500_00, spentToday: 0))
    }

    func test_rollover_custom_newMonth_fullAmountOverItsDays() {
        var info = DailyNormInfo(source: .custom, basis: .custom)
        info.periodLimit = 15_500_000_00
        info.periodStart = "2026-11-01"
        info.periodEnd = "2026-11-30"
        info.stepMonths = 1
        let s = snapshot(info, limit: 1_900_000_00, leftover: 3_680_000_00, day: "2026-11-30")
        XCTAssertEqual(s.rolledOver(to: at(2026, 12, 1), calendar: cal).normState, .normal(limit: 500_000_00, spentToday: 0))
    }

    func test_rollover_weeklyBudget_andOneOffPeriod() {
        var weekly = DailyNormInfo(source: .budget, basis: .budget)
        weekly.periodLimit = 7_000_00
        weekly.periodStart = "2026-11-23"
        weekly.periodEnd = "2026-11-29"
        weekly.stepDays = 7
        let s = snapshot(weekly, limit: 0, leftover: 0, day: "2026-11-29")
        let monday = s.rolledOver(to: at(2026, 11, 30), calendar: cal)
        XCTAssertEqual(monday.dailyNorm?.periodEnd, "2026-12-06")
        XCTAssertEqual(monday.normState, .normal(limit: 1_000_00, spentToday: 0))

        var oneOff = weekly
        oneOff.stepDays = nil
        let ended = snapshot(oneOff, limit: 0, leftover: 0, day: "2026-11-29").rolledOver(to: at(2026, 11, 30), calendar: cal)
        XCTAssertEqual(ended.normState, .notSet, "no next period: «Норма не задана», not a stale 0")
    }

    func test_snapshot_decodesWithoutTheNewFields_andRoundTrips() throws {
        var s = SharedSnapshot.placeholder
        s.dailyNorm = bikeInfo(exhausted: true)
        s.hidesLockScreenAmounts = false
        let data = try SharedSnapshotStore.encode(s)
        XCTAssertEqual(SharedSnapshotStore.decode(data), s)
        // A payload from before: no norm → the old limit reads as normal.
        XCTAssertEqual(SharedSnapshot.placeholder.normState, .normal(limit: 1_200_00, spentToday: 450_00))
    }

    // MARK: What Аки says

    private func day(_ s: SharedSnapshot) -> AkiDay { AkiDay(snapshot: s, now: at(2026, 11, 29, 12), calendar: cal) }

    func test_copy_exhausted_isCalmAndShowsTheOverspend() {
        var s = SharedSnapshot.placeholder
        s.dailyNorm = bikeInfo(exhausted: true)
        s.dailyLimit = 0
        let d = day(s)
        XCTAssertEqual(d.exhausted, AkiDay.Exhausted(name: "Байк", overspend: 338_480_00))
        XCTAssertEqual(AkiMoodResolver.mood(for: d, on: .limit), .worried, "worried, not the red «broke»")
        let card = AkiCopy.limitCard(s, day: d)
        XCTAssertTrue(card.foot.contains("338"), card.foot)
        XCTAssertTrue(card.caption.contains("Байк"), card.caption)
        XCTAssertFalse(AkiCopy.meta(s, day: d).contains("0 из 0"))
        XCTAssertTrue(AkiCopy.headline(s, day: d, mood: .worried).contains("Байк"))
        XCTAssertTrue(AkiCopy.lockScreenShowsMoney(day: d))
    }

    func test_copy_notSet_offersSetUp() {
        var s = SharedSnapshot.placeholder
        var info = DailyNormInfo(source: .auto, basis: .notSet)
        info.budgetName = nil
        s.dailyNorm = info
        s.dailyLimit = nil
        let d = day(s)
        XCTAssertTrue(d.normNotSet)
        let card = AkiCopy.limitCard(s, day: d)
        XCTAssertEqual(card.deepLink, "akifi://settings/widgets")
        XCTAssertEqual(card.big, "—")
        XCTAssertEqual(AkiCopy.headline(s, day: d, mood: .calm),
                       String(localized: "aki.norm.notSet", defaultValue: "Норма не задана"))
        XCTAssertEqual(DeepLink.parse(URL(string: card.deepLink)!), .screen(.widgetSettings))
    }

    func test_copy_normal_saysSpentOfLimit() {
        let s = SharedSnapshot.placeholder
        let d = day(s)
        let meta = AkiCopy.meta(s, day: d)
        XCTAssertEqual(meta.components(separatedBy: " · ").first,
                       AkiCopy.spentOfNorm(450_00, 1_200_00, s))
    }

    func test_lockScreen_settingCanShowAmounts() {
        var s = SharedSnapshot.placeholder
        XCTAssertTrue(AkiCopy.lockScreenRedacts(day: day(s)), "on by default")
        s.hidesLockScreenAmounts = false
        XCTAssertFalse(AkiCopy.lockScreenRedacts(day: day(s)))
        XCTAssertTrue(AkiCopy.lockScreenShowsMoney(day: day(s)))
    }

    func test_deepLink_settingsWidgets() {
        XCTAssertEqual(DeepLink.parse(URL(string: "akifi://settings/widgets")!), .screen(.widgetSettings))
        XCTAssertNil(DeepLink.parse(URL(string: "akifi://settings/other")!))
    }

    func test_widgetSettings_roundTripInDefaults() {
        let suite = "DailyNormTests.settings"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(WidgetSettings.load(from: defaults), WidgetSettings(), "defaults: Авто, all accounts, base currency, hidden")
        XCTAssertTrue(WidgetSettings().hideAmountsOnLockScreen)
        let custom = WidgetSettings(norm: .custom(amount: 15_000_000_00, currency: "VND"), accountIds: ["acc-vnd"],
                                    currency: "VND", hideAmountsOnLockScreen: false)
        custom.save(to: defaults)
        XCTAssertEqual(WidgetSettings.load(from: defaults), custom)
    }
}
