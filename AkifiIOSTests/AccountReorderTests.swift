import XCTest
@testable import AkifiIOS

/// Moving accounts on Home: hold a card, drag, «Готово» (1.6.6).
final class AccountOrderTests: XCTestCase {
    private func account(_ id: String, primary: Bool = false, created: String = "2026-01-01") -> Account {
        Account(id: id, userId: "u1", name: id, icon: "💳", color: "#3B82F6", initialBalance: 0,
                isPrimary: primary, currency: "RUB", createdAt: created)
    }

    func testWithoutAnOrderOfTheirOwnThePrimaryComesFirstThenTheOldest() {
        let accounts = [account("new", created: "2026-03-01"), account("old", created: "2026-01-01"),
                        account("main", primary: true, created: "2026-02-01")]
        XCTAssertEqual(AccountOrder.sorted(accounts, positions: [:]).map(\.id), ["main", "old", "new"])
    }

    func testThePlacesTheUserGaveWinOverThePrimary() {
        let accounts = [account("main", primary: true), account("a"), account("b")]
        XCTAssertEqual(
            AccountOrder.sorted(accounts, positions: ["b": 1, "a": 2, "main": 3]).map(\.id),
            ["b", "a", "main"]
        )
    }

    func testAnAccountAddedLaterGoesLast() {
        let accounts = [account("new", primary: true, created: "2026-05-01"), account("a"), account("b")]
        XCTAssertEqual(AccountOrder.sorted(accounts, positions: ["b": 1, "a": 2]).map(\.id), ["b", "a", "new"])
    }

    func testApplyKeepsWhatTheListDoesNotName() {
        let accounts = ["a", "b", "c", "d"].map { account($0) }
        XCTAssertEqual(AccountOrder.apply(["c", "gone", "a"], to: accounts).map(\.id), ["c", "a", "b", "d"])
        XCTAssertEqual(AccountOrder.apply([], to: accounts).map(\.id), ["a", "b", "c", "d"])
    }

    func testMoved() {
        XCTAssertEqual(AccountOrder.moved(["a", "b", "c", "d"], from: 0, to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(AccountOrder.moved(["a", "b", "c", "d"], from: 3, to: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(AccountOrder.moved(["a", "b"], from: 0, to: 9), ["b", "a"])
        XCTAssertEqual(AccountOrder.moved(["a", "b"], from: 5, to: 0), ["a", "b"])
    }

    // MARK: Which card was held

    func testTheDeckKnowsWhichCardIsUnderTheFinger() {
        // Five cards, the second in front: strips of the 3rd and 4th peek out above it.
        let slots = (0..<5).map { AccountDeckLayout.slot(index: $0, selected: 1, count: 5, fanned: false) }
        XCTAssertEqual(AccountDeckLayout.topmost(atY: 5, slots: slots), 3, "the top strip, not a card hidden behind it")
        XCTAssertEqual(AccountDeckLayout.topmost(atY: 45, slots: slots), 2)
        XCTAssertEqual(AccountDeckLayout.topmost(atY: 200, slots: slots), 1, "the front card")
        XCTAssertNil(AccountDeckLayout.topmost(atY: -1, slots: slots))
    }

    @MainActor
    func testTheCarouselsCardIsTheSelectedAccount() {
        let map = AccountCardHitMap()
        XCTAssertEqual(map.accountId(atY: 100, selected: "a"), "a")
        map.slots = [(AccountDeckLayout.slot(index: 0, selected: 0, count: 1, fanned: false), nil)]
        XCTAssertNil(map.accountId(atY: 100, selected: "a"), "«Новый счёт» is no account")
    }

    // MARK: Edge scrolling

    /// With nothing on screen but rows, only the grips may take a touch at
    /// once — everything else is left to the scroll view.
    @MainActor
    func testOnlyTheGripsDragWithoutAHold() {
        let gesture = HoldAndDragGesture.Coordinator()
        gesture.holdDuration = 0.2
        gesture.gripMinX = 330
        XCTAssertEqual(gesture.hold(atX: 366), 0)
        XCTAssertEqual(gesture.hold(atX: 330), 0)
        XCTAssertEqual(gesture.hold(atX: 200), 0.2)
        // The cards, before the list opens: no grips at all.
        gesture.gripMinX = nil
        gesture.holdDuration = 0.4
        XCTAssertEqual(gesture.hold(atX: 366), 0.4)
    }

    func testAFingerAtTheEdgeScrollsTheList() {
        XCTAssertEqual(EdgeScroll.speed(y: 400, top: 100, bottom: 800), 0)
        XCTAssertEqual(EdgeScroll.speed(y: 100, top: 100, bottom: 800), -EdgeScroll.maxSpeed)
        XCTAssertEqual(EdgeScroll.speed(y: 900, top: 100, bottom: 800), EdgeScroll.maxSpeed)
        XCTAssertLessThan(abs(EdgeScroll.speed(y: 150, top: 100, bottom: 800)), EdgeScroll.maxSpeed)
    }
}

@MainActor
final class AccountReorderModelTests: XCTestCase {
    private let metrics = AccountReorderMetrics(rowHeight: 60, spacing: 8)
    private let ids = ["a", "b", "c", "d"]

    private func drag(_ model: AccountReorderModel, to y: CGFloat) {
        if let order = model.drag(toY: y, metrics: metrics) { model.arrange(order) }
    }

    func testHoldingACardAloneMovesNothing() {
        let model = AccountReorderModel()
        // «d» is held with the finger where the first row will be.
        model.begin(ids: ids, holding: "d", fingerY: 30)
        XCTAssertTrue(model.isEditing)
        drag(model, to: 34)
        XCTAssertEqual(model.order, ids, "a tremble is not a drag")
        model.drop()
        XCTAssertNil(model.finish(), "nothing moved — nothing to save")
    }

    func testTheSameFingerGoesOnDraggingTheHeldCard() {
        let model = AccountReorderModel()
        model.begin(ids: ids, holding: "d", fingerY: 30)
        drag(model, to: 80)
        XCTAssertEqual(model.held?.centerY, 80, "the card is under the finger")
        XCTAssertEqual(model.order, ["a", "d", "b", "c"])
        drag(model, to: 20)
        XCTAssertEqual(model.order, ["d", "a", "b", "c"])
        model.drop()
        XCTAssertEqual(model.finish(), ["d", "a", "b", "c"])
        XCTAssertFalse(model.isEditing)
    }

    func testARowIsPickedUpWhereItWasTouched() {
        let model = AccountReorderModel()
        model.begin(ids: ids)
        XCTAssertTrue(model.pickUp(atY: 70, metrics: metrics))          // top edge of «b» (68…128)
        XCTAssertEqual(model.held?.id, "b")
        XCTAssertEqual(model.held?.centerY, 98, "no jump under the finger")
        drag(model, to: 138)                                            // one row down
        XCTAssertEqual(model.held?.centerY, 166)
        XCTAssertEqual(model.order, ["a", "c", "b", "d"])
    }

    func testARowCannotLeaveTheList() {
        let model = AccountReorderModel()
        model.begin(ids: ids)
        model.pickUp(atY: 30, metrics: metrics)
        drag(model, to: 5_000)
        XCTAssertEqual(model.order, ["b", "c", "d", "a"])
        XCTAssertEqual(model.held?.centerY, metrics.height(count: 4) - 15, "a quarter of the row hangs over")
        drag(model, to: -5_000)
        XCTAssertEqual(model.order, ids)
    }

    func testATouchBelowTheListPicksUpNothing() {
        let model = AccountReorderModel()
        model.begin(ids: ids)
        XCTAssertFalse(model.pickUp(atY: metrics.height(count: 4) + 5, metrics: metrics))
        XCTAssertNil(model.drag(toY: 10, metrics: metrics))
    }

    func testPuttingEverythingBackSavesNothing() {
        let model = AccountReorderModel()
        model.begin(ids: ids)
        model.move("a", by: 1)
        XCTAssertEqual(model.order, ["b", "a", "c", "d"])
        model.move("a", by: -1)
        model.move("a", by: -1)
        XCTAssertNil(model.finish())
    }

    func testOneAccountHasNothingToArrange() {
        let model = AccountReorderModel()
        model.begin(ids: ["a"], holding: "a", fingerY: 10)
        XCTAssertFalse(model.isEditing)
    }

    func testAnAccountThatComesOrGoesKeepsTheArrangement() {
        let model = AccountReorderModel()
        model.begin(ids: ids, holding: "a", fingerY: 10)
        model.move("d", by: -1)                                         // a b d c
        model.sync(with: ["b", "c", "d", "e"])
        XCTAssertEqual(model.order, ["b", "d", "c", "e"])
        XCTAssertNil(model.held, "the account in hand is gone")
        XCTAssertEqual(model.finish(), ["b", "d", "c", "e"])
    }

    func testAnAccountThatArrivesAloneIsNotAReorder() {
        let model = AccountReorderModel()
        model.begin(ids: ids)
        model.sync(with: ids + ["e"])
        XCTAssertNil(model.finish())
    }
}

// MARK: - Saving the order

private struct Refused: Error {}

/// The server side of the order: what it lists, what it was sent.
private actor OrderServer {
    var list: [String]
    var refuses: Bool
    private(set) var saved: [[String]] = []
    private(set) var fetches = 0
    private var holdsFetch = false
    private var parked: CheckedContinuation<Void, Never>?

    init(list: [String], refuses: Bool = false) {
        self.list = list
        self.refuses = refuses
    }

    func setRefuses(_ value: Bool) { refuses = value }
    func holdNextFetch() { holdsFetch = true }
    func letFetchGo() { parked?.resume(); parked = nil }
    var isFetchParked: Bool { parked != nil }

    func save(_ ids: [String]) throws {
        if refuses { throw Refused() }
        saved.append(ids)
        list = ids
    }

    func fetch() async -> [String] {
        fetches += 1
        let answer = list
        if holdsFetch {
            holdsFetch = false
            await withCheckedContinuation { parked = $0 }
        }
        return answer
    }
}

@MainActor
final class AccountOrderStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        try await super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("AccountOrder-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        try await super.tearDown()
    }

    nonisolated private static func account(_ id: String, type: AccountType = .checking) -> Account {
        Account(id: id, userId: "u1", name: id, icon: "💳", color: "#3B82F6", initialBalance: 0,
                currency: "RUB", accountType: type)
    }

    private func store(_ server: OrderServer, online: Bool = true) -> DataStore {
        let store = DataStore(cache: PersistenceManager(directory: dir))
        store.isConnectedProvider = { online }
        store.sessionValidator = { true }
        store.localSessionPresent = { true }
        store.currentUserIdProvider = { "u1" }
        store.offlineQueue.sessionUserIdProvider = { "u1" }
        store.offlineQueue.currentUserIdProvider = { "u1" }
        store.remote = DataStoreRemote(
            fetchAll: { _ in
                var r = RemoteFetchResult()
                r.accounts = await server.fetch().map { Self.account($0) }
                r.transactions = []
                return r
            },
            fetchTransactions: { [] },
            createTransaction: { _ in throw Refused() },
            updateTransaction: { _, _ in },
            deleteTransaction: { _ in }
        )
        store.remote.saveAccountOrder = { try await server.save($0) }
        store.remote.createStarterCategories = { _ in throw Refused() }
        return store
    }

    func testTheNewOrderShowsAtOnceAndIsSent() async {
        let server = OrderServer(list: ["a", "b", "c"])
        let store = store(server)
        await store.loadAll()

        store.setAccountOrder(["c", "a", "b"])
        XCTAssertEqual(store.accounts.map(\.id), ["c", "a", "b"])

        await store.syncAccountOrder()
        let saved = await server.saved
        XCTAssertEqual(saved, [["c", "a", "b"]])
        XCTAssertNil(store.pendingAccountOrder)

        await store.loadAll()
        XCTAssertEqual(store.accounts.map(\.id), ["c", "a", "b"])
        let after = await server.saved
        XCTAssertEqual(after.count, 1, "sent once")
    }

    func testTheSameOrderIsNotSent() async {
        let server = OrderServer(list: ["a", "b"])
        let store = store(server)
        await store.loadAll()
        store.setAccountOrder(["a", "b"])
        XCTAssertNil(store.pendingAccountOrder)
    }

    func testAnOrderTheServerRefusedIsKeptAndSentByTheNextLoad() async {
        let server = OrderServer(list: ["a", "b", "c"], refuses: true)
        let store = store(server)
        await store.loadAll()
        store.setAccountOrder(["b", "c", "a"])
        await store.syncAccountOrder()
        await store.loadAll()
        XCTAssertEqual(store.accounts.map(\.id), ["b", "c", "a"], "the server's old order doesn't win")
        XCTAssertNotNil(store.pendingAccountOrder)

        await server.setRefuses(false)
        await store.loadAll()
        let saved = await server.saved
        XCTAssertEqual(saved, [["b", "c", "a"]])
        XCTAssertNil(store.pendingAccountOrder)
    }

    func testAnOrderSetOfflineSurvivesARestart() async {
        let server = OrderServer(list: ["a", "b", "c"])
        let first = store(server)
        await first.loadAll()
        first.isConnectedProvider = { false }
        first.setAccountOrder(["c", "b", "a"])
        await first.syncAccountOrder()
        first.flushPendingWrites()
        XCTAssertNotNil(first.pendingAccountOrder)

        let relaunched = store(server, online: false)
        await relaunched.loadAll()
        XCTAssertEqual(relaunched.accounts.map(\.id), ["c", "b", "a"])

        relaunched.isConnectedProvider = { true }
        await relaunched.loadAll()
        let saved = await server.saved
        XCTAssertEqual(saved, [["c", "b", "a"]])
        XCTAssertEqual(relaunched.accounts.map(\.id), ["c", "b", "a"])
    }

    func testALoadThatReadTheOldOrderDoesNotBringItBack() async throws {
        let server = OrderServer(list: ["a", "b", "c"])
        let store = store(server)
        await store.loadAll()

        await server.holdNextFetch()
        let load = Task { await store.loadAll() }
        while await !server.isFetchParked { try await Task.sleep(for: .milliseconds(5)) }
        // Moved and saved while that load waits with the old list in hand.
        store.setAccountOrder(["c", "a", "b"])
        await store.syncAccountOrder()
        XCTAssertNil(store.pendingAccountOrder)
        await server.letFetchGo()
        await load.value
        XCTAssertEqual(store.accounts.map(\.id), ["c", "a", "b"])
    }

    func testSignOutForgetsTheOrder() async {
        let server = OrderServer(list: ["a", "b"], refuses: true)
        let store = store(server)
        await store.loadAll()
        store.setAccountOrder(["b", "a"])
        store.resetForSignOut()
        XCTAssertNil(store.pendingAccountOrder)
        XCTAssertNil(PersistenceManager(directory: dir).loadPendingAccountOrder())
    }

    func testDebtsStayOutOfTheOrder() async {
        let server = OrderServer(list: ["a", "b"])
        let store = store(server)
        store.allAccounts = [Self.account("debt", type: .debt), Self.account("a"), Self.account("b")]
        store.setAccountOrder(["b", "a"])
        XCTAssertEqual(store.accounts.map(\.id), ["b", "a"])
        XCTAssertEqual(store.debtAccounts.map(\.id), ["debt"])
        XCTAssertEqual(store.pendingAccountOrder, ["b", "a"])
    }
}
