import XCTest
@testable import AkifiIOS

/// The softer streak (1.6.5): freezes, «день без трат», returning a run.
final class StreakHistoryTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return c
    }

    /// «2026-12-dd».
    private func d(_ day: Int) -> String { String(format: "2026-12-%02d", day) }

    private func days(_ list: ClosedRange<Int>...) -> Set<String> {
        Set(list.flatMap { $0.map(d) })
    }

    private func noon(_ day: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func history(_ set: Set<String>, today: Int) -> StreakHistory {
        StreakHistory.compute(days: set, today: d(today), calendar: cal)
    }

    private func now(_ h: StreakHistory, on day: Int) -> AkiStreak {
        AkiStreak.resolve(h, on: noon(day), calendar: cal)
    }

    // MARK: History

    func testSevenDaysBankAFreezeAndTwoAtMost() {
        XCTAssertEqual(history(days(1...6), today: 6).freezes, 0)
        let week = history(days(1...7), today: 7)
        XCTAssertEqual(week.freezes, 1)
        XCTAssertEqual(week.towardsFreeze, 0)
        XCTAssertEqual(history(days(1...14), today: 14).freezes, 2)
        XCTAssertEqual(history(days(1...28), today: 28).freezes, 2, "two at most")
        XCTAssertEqual(history(days(1...10), today: 10).towardsFreeze, 3)
    }

    func testAFreezeCoversAMissedDayInsideTheRun() {
        // 1–7 earn a freeze, 8 is missed, 9–10 continue.
        let h = history(days(1...7, 9...10), today: 10)
        XCTAssertEqual(h.run, 9, "frozen days hold the run without adding to it")
        XCTAssertEqual(h.frozenDays, [d(8)])
        XCTAssertEqual(h.freezes, 0)
        XCTAssertEqual(h.best, 9)
    }

    func testWithoutAFreezeAMissedDayEndsTheRun() {
        let h = history(days(1...5, 7...8), today: 8)
        XCTAssertEqual(h.run, 2)
        XCTAssertEqual(h.best, 5)
        XCTAssertTrue(h.frozenDays.isEmpty)
    }

    func testDaysAfterTodayDontCount() {
        let h = history(days(1...3, 9...9), today: 4)
        XCTAssertEqual(h.lastDay, d(3))
        XCTAssertEqual(h.run, 3)
    }

    // MARK: As of now

    func testTodayWithoutAnEntryDoesntEndAnything() {
        let s = now(history(days(1...5), today: 5), on: 6)
        XCTAssertEqual(s.days, 5)
        XCTAssertFalse(s.recordedToday)
        XCTAssertTrue(s.atRisk, "no freeze: it ends at midnight unless today counts")
        XCTAssertTrue(s.waitingForToday)
    }

    func testABankedFreezeCoversYesterdayOnItsOwn() {
        let s = now(history(days(1...7), today: 7), on: 9)
        XCTAssertEqual(s.days, 7)
        XCTAssertEqual(s.frozenSinceLast, [d(8)])
        XCTAssertEqual(s.freezes, 0)
        XCTAssertTrue(s.atRisk)
        XCTAssertEqual(s.brokenRun, 0)
    }

    func testWithAFreezeLeftTonightIsNoRisk() {
        let s = now(history(days(1...14), today: 14), on: 16)
        XCTAssertEqual(s.days, 14)
        XCTAssertEqual(s.freezes, 1)
        XCTAssertFalse(s.atRisk, "a freeze is left for today")
    }

    func testARunEndedUpToTwoDaysAgoCanBeReturned() {
        // Last counted day the 5th, no freezes; the 6th and 7th missed.
        let s = now(history(days(1...5), today: 5), on: 8)
        XCTAssertEqual(s.days, 0)
        XCTAssertEqual(s.brokenRun, 5)
        XCTAssertEqual(s.returnable, [d(6), d(7)])

        // Marking them brings the run back.
        let returned = now(history(days(1...7), today: 8), on: 8)
        XCTAssertEqual(returned.days, 7)
        XCTAssertTrue(returned.waitingForToday)
    }

    func testFreezesCoverTheFirstMissedDaysAndTheRestAreReturnable() {
        // 1–7 bank one freeze; 8 frozen, 9 missed, today the 10th.
        let s = now(history(days(1...7), today: 7), on: 10)
        XCTAssertEqual(s.brokenRun, 7)
        XCTAssertEqual(s.frozenSinceLast, [d(8)])
        XCTAssertEqual(s.returnable, [d(9)])
    }

    func testARunEndedLongAgoIsGoneButTheRecordStays() {
        let s = now(history(days(1...5), today: 5), on: 12)
        XCTAssertEqual(s.days, 0)
        XCTAssertEqual(s.brokenRun, 0)
        XCTAssertTrue(s.returnable.isEmpty)
        XCTAssertEqual(s.best, 5)
    }

    func testTheRealCaseOfDecemberSeventh() {
        // His own entries 26 Nov – 6 Dec (the 6th: the Claude Code charge),
        // the morning of the 7th with nothing yet.
        var set = Set((26...30).map { String(format: "2026-11-%02d", $0) })
        set.formUnion(days(1...6))
        let s = AkiStreak.resolve(
            StreakHistory.compute(days: set, today: d(7), calendar: cal), on: noon(7, hour: 10), calendar: cal
        )
        XCTAssertEqual(s.days, 11, "alive, not burnt")
        XCTAssertEqual(s.freezes, 1, "eleven days banked one freeze")
        XCTAssertFalse(s.atRisk)
    }

    // MARK: Widgets read the same

    func testTheWidgetWeekShowsFrozenDays() {
        var snapshot = SharedSnapshot.placeholder
        snapshot.streakRun = 9
        snapshot.streakLastDay = d(10)
        snapshot.streakFreezes = 0
        snapshot.recentEntryDays = [d(4), d(5), d(6), d(7), d(9), d(10)]
        snapshot.recentFrozenDays = [d(8)]
        let week = AkiCopy.week(snapshot, on: noon(10), calendar: cal, locale: Locale(identifier: "ru_RU"))
        let states = Dictionary(uniqueKeysWithValues: week.map { ($0.id, $0.state) })
        XCTAssertEqual(states[d(8)], .frozen)
        XCTAssertEqual(states[d(9)], .done)
    }

    func testThePausedStreakCardOffersToReturnItNotToStartOver() {
        let s = now(history(days(1...5), today: 5), on: 7)
        let day = AkiDay(hour: 12, streak: s, limit: nil, spent: 0, income: 0, expense: 0, balanceHidden: false)
        let card = AkiCopy.streakCard(day: day)
        XCTAssertNotEqual(card.mood, .sad)
        XCTAssertEqual(card.big, AkiCopy.days(5))
    }
}
