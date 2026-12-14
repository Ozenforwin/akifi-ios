import XCTest
@testable import AkifiIOS

/// The categories everyone starts with, on the server (on this iPhone —
/// `LocalFinanceLifeTests`).
@MainActor
final class StarterCategoriesTests: XCTestCase {
    private struct Refused: Error {}

    private actor Server {
        var accounts: [Account]? = []
        var categories: [AkifiIOS.Category]? = []
        var refuses = false
        private(set) var asked: [String] = []

        func set(accounts: [Account]?) { self.accounts = accounts }
        func set(categories: [AkifiIOS.Category]?) { self.categories = categories }
        func set(refuses: Bool) { self.refuses = refuses }

        func fetch() -> RemoteFetchResult {
            var result = RemoteFetchResult()
            result.accounts = accounts
            result.transactions = []
            result.categories = categories
            return result
        }

        func create(_ userId: String) throws -> [AkifiIOS.Category] {
            asked.append(userId)
            if refuses { throw Refused() }
            let made = StarterCategories.rows(userId: userId).enumerated().map { index, row in
                AkifiIOS.Category(id: "s\(index)", userId: userId, accountId: nil, name: row.name, icon: row.icon,
                                  color: row.color, type: CategoryType(rawValue: row.type) ?? .expense,
                                  isActive: true, createdAt: row.created_at)
            }
            categories = (categories ?? []) + made
            return made
        }
    }

    private var dir: URL!

    override func setUp() async throws {
        try await super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Starter-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        try await super.tearDown()
    }

    nonisolated private static let account = Account(
        id: "a", userId: "u1", name: "a", icon: "💳", color: "#3B82F6", initialBalance: 0, currency: "RUB"
    )

    nonisolated private static func category(user: String, active: Bool = true) -> AkifiIOS.Category {
        AkifiIOS.Category(id: UUID().uuidString, userId: user, accountId: nil, name: "Моя", icon: "🍔",
                          color: "#ef4444", type: .expense, isActive: active, createdAt: nil)
    }

    private func store(_ server: Server, onDevice: Bool = false) -> DataStore {
        let store = DataStore(cache: PersistenceManager(directory: dir))
        store.isConnectedProvider = { true }
        store.sessionValidator = { true }
        store.localSessionPresent = { true }
        store.financesOnDevice = { onDevice }
        store.currentUserIdProvider = { "u1" }
        store.offlineQueue.sessionUserIdProvider = { "u1" }
        store.offlineQueue.currentUserIdProvider = { "u1" }
        store.remote = DataStoreRemote(
            fetchAll: { _ in await server.fetch() },
            fetchTransactions: { [] },
            createTransaction: { _ in throw Refused() },
            updateTransaction: { _, _ in },
            deleteTransaction: { _ in }
        )
        store.remote.createStarterCategories = { try await server.create($0) }
        return store
    }

    // MARK: When

    func testTheyComeWithTheFirstAccountAndOnce() async {
        let server = Server()
        let store = store(server)
        await store.loadAll()
        var asked = await server.asked
        XCTAssertEqual(asked, [], "nobody to give them to yet")

        await server.set(accounts: [Self.account])
        await store.loadAll()
        asked = await server.asked
        XCTAssertEqual(asked, ["u1"])
        XCTAssertEqual(store.displayCategories.count, StarterCategories.all.count, "already there for the first expense")

        await store.loadAll()
        asked = await server.asked
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(store.categories.count, StarterCategories.all.count)
    }

    func testAFailureIsQuietAndTriedAgain() async {
        let server = Server()
        await server.set(accounts: [Self.account])
        await server.set(refuses: true)
        let store = store(server)
        await store.loadAll()
        XCTAssertEqual(store.categories.count, 0)
        XCTAssertNil(store.issue)
        XCTAssertEqual(store.accounts.count, 1)

        await server.set(refuses: false)
        await store.loadAll()
        XCTAssertEqual(store.categories.count, StarterCategories.all.count)
    }

    func testNotOverOnesOwnEvenHidden() async {
        let server = Server()
        await server.set(accounts: [Self.account])
        await server.set(categories: [Self.category(user: "U1", active: false)])
        await store(server).loadAll()
        let asked = await server.asked
        XCTAssertEqual(asked, [])
    }

    func testAPartnersCategoryIsNotOnesOwn() async {
        let server = Server()
        await server.set(accounts: [Self.account])
        await server.set(categories: [Self.category(user: "u2")])
        let store = store(server)
        await store.loadAll()
        XCTAssertEqual(store.categories.count, StarterCategories.all.count + 1)
    }

    /// A list that failed to load is not an empty list.
    func testNotWhenTheListIsUnknown() async {
        let server = Server()
        await server.set(accounts: [Self.account])
        await server.set(categories: nil)
        await store(server).loadAll()
        await server.set(accounts: nil)
        await server.set(categories: [])
        await store(server).loadAll()
        let asked = await server.asked
        XCTAssertEqual(asked, [])
    }

    /// Nothing about the finances goes to the server.
    func testNotForFinancesOnThisIPhone() async {
        let server = Server()
        await server.set(accounts: [Self.account])
        await store(server, onDevice: true).loadAll()
        let asked = await server.asked
        XCTAssertEqual(asked, [])
    }

    // MARK: What

    func testTheRowsKeepTheOrderOfTheList() {
        let rows = StarterCategories.rows(userId: "u1", now: Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertEqual(rows.map(\.icon), StarterCategories.all.map(\.icon))
        XCTAssertEqual(Set(rows.map(\.created_at)).count, rows.count)
        XCTAssertEqual(rows.map(\.created_at), rows.map(\.created_at).sorted())
        XCTAssertEqual(Set(rows.map(\.user_id)), ["u1"])
        XCTAssertFalse(rows.contains { $0.name.contains("starterCategory") })
    }

    /// The server takes one name per person and type — the whole request
    /// fails on a repeat, in any of the languages.
    func testNoNameRepeatsInAnyLanguage() throws {
        let keys: [CategoryType: [String]] = [
            .expense: ["food", "transport", "housing", "utilities", "health", "shopping", "entertainment",
                       "education", "savings", "other"],
            .income: ["salary", "sideJob", "gifts", "other"]
        ]
        XCTAssertEqual(keys.values.map(\.count).reduce(0, +), StarterCategories.all.count)
        for language in ["ru", "en", "es"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for (type, names) in keys {
                let translated = names.map { bundle.localizedString(forKey: "starterCategory.\($0)", value: nil, table: nil) }
                XCTAssertFalse(translated.contains { $0.hasPrefix("starterCategory.") }, language)
                XCTAssertEqual(Set(translated.map { $0.lowercased() }).count, names.count, "\(language) \(type)")
            }
        }
    }
}
