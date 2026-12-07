import XCTest
@testable import AkifiIOS

/// Home's streak card and the «день без трат» marks (1.6.5).
final class StreakCardTests: XCTestCase {
    private func streak(
        days: Int, recordedToday: Bool = false, atRisk: Bool = false, brokenRun: Int = 0, best: Int = 0,
        freezes: Int = 0, frozen: [String] = [], returnable: [String] = []
    ) -> AkiStreak {
        AkiStreak(days: days, recordedToday: recordedToday, atRisk: atRisk, brokenRun: brokenRun,
                  best: max(best, days), freezes: freezes, frozenSinceLast: frozen, returnable: returnable)
    }

    private func card(_ s: AkiStreak, hour: Int = 12, noSpend: Set<String> = []) -> StreakCardContent? {
        StreakCardContent.make(streak: s, hour: hour, today: "2026-12-07", noSpendDays: noSpend)
    }

    func testTheMorningBeforeTheFirstEntryShowsTheRunNotZero() {
        let c = card(streak(days: 11, atRisk: false, freezes: 1), hour: 10)
        XCTAssertEqual(c?.title, .days(11))
        XCTAssertEqual(c?.line, .waitingCovered)
        XCTAssertEqual(c?.freezes, 1)
        XCTAssertNil(c?.action, "no «без трат» in the morning — the day has just begun")
    }

    func testTheEveningOffersADayWithoutSpending() {
        let c = card(streak(days: 4, atRisk: true), hour: StreakCardContent.markFromHour)
        XCTAssertEqual(c?.line, .waiting)
        XCTAssertEqual(c?.action, .markToday)
    }

    func testATodayMarkedNoSpendSaysSo() {
        let c = card(streak(days: 5, recordedToday: true), hour: 20, noSpend: ["2026-12-07"])
        XCTAssertEqual(c?.line, .noSpendToday)
        XCTAssertNil(c?.action)
        XCTAssertEqual(card(streak(days: 5, recordedToday: true), hour: 20)?.line, .recordedToday)
    }

    func testAFreezeThatHeldYesterdayIsNamed() {
        let c = card(streak(days: 9, frozen: ["2026-12-06"]))
        XCTAssertEqual(c?.line, .frozen(days: 1))
    }

    func testAPausedRunOffersToReturnTheMissedDays() {
        let c = card(streak(days: 0, brokenRun: 11, best: 17, returnable: ["2026-12-06"]))
        XCTAssertEqual(c?.title, .paused)
        XCTAssertEqual(c?.line, .paused(run: 11))
        XCTAssertEqual(c?.action, .returnDays(["2026-12-06"]))
    }

    func testNoRunButARecordShowsAFreshStartAndNeverARunToday() {
        let c = card(streak(days: 0, best: 17), hour: 9)
        XCTAssertEqual(c?.title, .fresh)
        XCTAssertEqual(c?.line, .fresh(best: 17))
        XCTAssertNil(card(streak(days: 0)), "never had a run: nothing to show")
    }

    func testTheHeroCaptionIsThePhraseWithoutItsNumber() {
        let caption = StreakDetailView.inRowCaption(11)
        XCTAssertFalse(caption.contains("11"))
        XCTAssertFalse(caption.isEmpty)
    }

    // MARK: - Marks

    @MainActor
    func testAMarkShowsAtOnceAndGoesAgainAfterNoNetwork() async {
        let suite = "NoSpendDaysTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NoSpendDaysStore(defaults: defaults)
        let server = MarksServer()
        await server.setOnline(false)
        store.remote = server.remote
        var changes = 0
        store.onChange = { changes += 1 }

        await store.mark("2026-12-07", userId: "U1")
        XCTAssertEqual(store.days, ["2026-12-07"], "shown at once")
        XCTAssertEqual(changes, 1, "the widget snapshot is rewritten")
        var sent = await server.days
        XCTAssertTrue(sent.isEmpty)

        // Kept on the phone across launches…
        let relaunched = NoSpendDaysStore(defaults: defaults)
        relaunched.remote = server.remote
        await server.setOnline(true)
        await relaunched.refresh(userId: "u1")
        XCTAssertEqual(relaunched.days, ["2026-12-07"])
        // …and sent when the network is back.
        sent = await server.days
        XCTAssertEqual(sent, ["2026-12-07"])

        await relaunched.unmark("2026-12-07")
        XCTAssertTrue(relaunched.days.isEmpty)
        sent = await server.days
        XCTAssertTrue(sent.isEmpty)
    }

    @MainActor
    func testMarksAreForgottenOnSignOutAndKeptPerUser() async {
        let suite = "NoSpendDaysTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NoSpendDaysStore(defaults: defaults)
        let server = MarksServer()
        store.remote = server.remote
        await store.mark("2026-12-07", userId: "a")
        store.reset()
        XCTAssertTrue(store.days.isEmpty)
        await server.clear()
        await store.refresh(userId: "b")
        XCTAssertTrue(store.days.isEmpty, "another user never sees them")
    }
}

/// A server for the marks that can go offline.
private actor MarksServer {
    private(set) var days: Set<String> = []
    private var online = true

    func setOnline(_ value: Bool) { online = value }
    func clear() { days = [] }

    func add(_ day: String) throws {
        guard online else { throw URLError(.notConnectedToInternet) }
        days.insert(day)
    }

    func remove(_ day: String) throws {
        guard online else { throw URLError(.notConnectedToInternet) }
        days.remove(day)
    }

    func all() throws -> [String] {
        guard online else { throw URLError(.notConnectedToInternet) }
        return Array(days)
    }

    nonisolated var remote: NoSpendDaysStore.Remote {
        NoSpendDaysStore.Remote(
            fetchAll: { try await self.all() },
            add: { try await self.add($0) },
            remove: { try await self.remove($0) }
        )
    }
}
