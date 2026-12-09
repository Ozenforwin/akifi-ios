import XCTest
@testable import AkifiIOS

/// A return to the app reloads what the server wrote meanwhile
/// (2026-12-06: a subscription charge announced by a push was missing from
/// the list until a pull).
final class ForegroundRefreshTests: XCTestCase {
    private let loaded = Date(timeIntervalSince1970: 1_796_000_000)

    func testFreshDataIsNotReloaded() {
        XCTAssertFalse(ForegroundRefresh.shouldReload(
            lastLoadAt: loaded, newestNotificationAt: nil, now: loaded.addingTimeInterval(30)
        ))
    }

    func testDataOlderThanTwoMinutesIsReloaded() {
        XCTAssertFalse(ForegroundRefresh.shouldReload(
            lastLoadAt: loaded, newestNotificationAt: nil, now: loaded.addingTimeInterval(119)
        ))
        XCTAssertTrue(ForegroundRefresh.shouldReload(
            lastLoadAt: loaded, newestNotificationAt: nil, now: loaded.addingTimeInterval(120)
        ))
    }

    func testANotificationNewerThanTheDataReloadsAtOnce() {
        XCTAssertTrue(ForegroundRefresh.shouldReload(
            lastLoadAt: loaded, newestNotificationAt: loaded.addingTimeInterval(5), now: loaded.addingTimeInterval(10)
        ))
    }

    func testANotificationTheDataAlreadyHasChangesNothing() {
        XCTAssertFalse(ForegroundRefresh.shouldReload(
            lastLoadAt: loaded, newestNotificationAt: loaded.addingTimeInterval(-60), now: loaded.addingTimeInterval(10)
        ))
    }

    func testNothingIsReloadedBeforeTheFirstLoadLands() {
        XCTAssertFalse(ForegroundRefresh.shouldReload(
            lastLoadAt: nil, newestNotificationAt: loaded, now: loaded.addingTimeInterval(600)
        ))
    }

    @MainActor
    func testEveryArrivedPushIsCounted() {
        let before = PushArrivals.shared.count
        PushArrivals.shared.arrived()
        PushArrivals.shared.arrived()
        XCTAssertEqual(PushArrivals.shared.count, before + 2)
    }
}
