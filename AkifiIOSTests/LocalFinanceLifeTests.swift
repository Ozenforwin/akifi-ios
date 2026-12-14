import XCTest
@testable import AkifiIOS

/// What the server did for a person's finances and the phone now does
/// itself: starter categories, subscription charges, a copy, the move.
final class LocalFinanceLifeTests: XCTestCase {
    private let user = "33333333-3333-4333-8333-333333333333"
    private let accountId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let subscriptionId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    private func start(today: String = "2026-12-11", currency: String = "rub") throws -> LocalFinanceTransaction {
        var tx = LocalFinanceTransaction(state: LocalFinanceState(), userId: user, today: today)
        try tx.insert("accounts", [
            "id": .string(accountId), "name": .string("Карта"), "icon": .string("💳"), "color": .string("#fff"),
            "currency": .string(currency), "account_type": .string("checking")
        ])
        return tx
    }

    private func subscribe(_ tx: inout LocalFinanceTransaction, next: String, start: String, amount: String = "10", currency: String = "RUB", period: String = "monthly") throws {
        try tx.insert("subscriptions", [
            "id": .string(subscriptionId), "service_name": .string("Музыка"), "amount": .number(amount), "currency": .string(currency),
            "billing_period": .string(period), "start_date": .string(start), "next_payment_date": .string(next),
            "account_id": .string(accountId), "status": .string("active")
        ])
    }

    private func charges(_ tx: LocalFinanceTransaction) -> [LocalRow] {
        tx.rows("transactions").sorted { ($0["date"]?.text ?? "") < ($1["date"]?.text ?? "") }
    }

    // MARK: Subscriptions

    func testADueSubscriptionIsChargedOnItsOwnDayAndOnce() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-12-05", start: "2026-01-05")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 1)
        let charge = try XCTUnwrap(charges(tx).first)
        XCTAssertEqual(charge["date"]?.text?.prefix(10), "2026-12-05")
        XCTAssertEqual(charge["amount_native"]?.decimal, 10)
        XCTAssertEqual(charge["description"], .string("Подписка: Музыка"))
        XCTAssertNotNil(charge["category_id"]?.text)
        XCTAssertEqual(tx.row("subscriptions", id: subscriptionId)?["next_payment_date"], .string("2027-01-05"))
        XCTAssertEqual(tx.rows("subscription_payments").count, 1)

        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 0)
        XCTAssertEqual(charges(tx).count, 1)
    }

    func testTodayCountsTomorrowDoesNot() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-12-11", start: "2026-12-11")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 1)
        tx = try start()
        try subscribe(&tx, next: "2026-12-12", start: "2026-12-12")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 0)
    }

    func testAfterALongAbsenceOnlyTheLast45DaysAreCharged() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-03-20", start: "2026-01-20")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 1)
        XCTAssertEqual(charges(tx).map { $0["date"]?.text?.prefix(10) }, ["2026-11-20"])
        XCTAssertEqual(tx.row("subscriptions", id: subscriptionId)?["next_payment_date"], .string("2026-12-20"))
    }

    func testTheEndOfTheMonthIsNotForgotten() throws {
        var tx = try start(today: "2027-03-31")
        try subscribe(&tx, next: "2027-02-28", start: "2026-01-31")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 2)
        XCTAssertEqual(charges(tx).map { $0["date"]?.text?.prefix(10) }, ["2027-02-28", "2027-03-31"])
    }

    func testAForeignSubscriptionIsChargedInTheAccountsCurrency() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-12-10", start: "2026-12-10", amount: "10", currency: "USD")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: ["USD": 1, "RUB": 80]), 1)
        let charge = try XCTUnwrap(charges(tx).first)
        XCTAssertEqual(charge["amount_native"]?.decimal, 800)
        XCTAssertEqual(charge["currency"], .string("RUB"))
        XCTAssertEqual(charge["foreign_amount"]?.decimal, 10)
        XCTAssertEqual(charge["foreign_currency"], .string("USD"))
    }

    func testWithoutARateItWaits() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-12-10", start: "2026-12-10", currency: "USD")
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 0)
        XCTAssertEqual(tx.row("subscriptions", id: subscriptionId)?["next_payment_date"], .string("2026-12-10"))
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: ["USD": 1, "RUB": 80]), 1)
    }

    func testAPausedOneIsNotCharged() throws {
        var tx = try start()
        try subscribe(&tx, next: "2026-12-10", start: "2026-12-10")
        try tx.update("subscriptions", key: subscriptionId, ["status": .string("paused")])
        XCTAssertEqual(try LocalSubscriptionCharges.post(in: &tx, rates: [:]), 0)
    }

    // MARK: Categories

    func testStarterCategoriesComeOnce() throws {
        var tx = try start()
        try StarterCategories.seed(in: &tx)
        XCTAssertEqual(tx.rows("categories").count, StarterCategories.all.count)
        XCTAssertEqual(tx.rows("categories").filter { $0["type"]?.text == "income" }.count, 4)
        for row in tx.rows("categories") {
            XCTAssertFalse(row["name"]?.text?.contains("starterCategory") ?? true, "not translated")
        }
        try StarterCategories.seed(in: &tx)
        XCTAssertEqual(tx.rows("categories").count, StarterCategories.all.count)
    }

    // MARK: A copy

    private func life() throws -> LocalFinanceState {
        var tx = try start()
        try StarterCategories.seed(in: &tx)
        let food = tx.rows("categories").first { $0["icon"]?.text == "🍔" }!["id"]!
        for n in 1...700 {
            try tx.insert("transactions", [
                "account_id": .string(accountId), "category_id": food, "type": .string("expense"),
                "amount": .number("\(n).37"), "date": .string("2026-12-11"), "description": .string("Кофе «\(n)»")
            ])
        }
        try subscribe(&tx, next: "2026-12-05", start: "2026-01-05")
        try LocalSubscriptionCharges.post(in: &tx, rates: [:])
        try tx.insert("budgets", ["amount": .number("30000"), "period_type": .string("monthly"), "category_ids": .array([food])])
        _ = try LocalFinanceFunctions.call("create_debt", ["p_currency": .string("rub"), "p_counterparty_name": .string("Катя")], in: &tx)
        let asset = try tx.insert("assets", ["name": .string("Портфель"), "category": .string("investment"), "current_value": .number("0"), "currency": .string("USD")])
        try tx.insert("investment_holdings", [
            "asset_id": asset["id"]!, "ticker": .string("AAPL"), "kind": .string("stock"), "quantity": .number("2"),
            "cost_basis": .number("100"), "last_price": .number("10"), "last_price_date": .string("2026-12-11")
        ])
        let goal = try tx.insert("savings_goals", ["name": .string("Отпуск"), "icon": .string("🏝️"), "color": .string("#000"), "target_amount": .number("1000")])
        try tx.insert("savings_contributions", ["goal_id": goal["id"]!, "amount": .number("50"), "type": .string("contribution")])
        try tx.insert("financial_notes", [
            "user_id": .string(user), "content": .string("Заметка"), "note_type": .string("freeform"),
            "photo_urls": .array([.string(LocalFinanceFiles.address("journal-photos/\(user)/n/p.jpg"))])
        ])
        return tx.state
    }

    /// Every kind of row there is.
    private func everything() throws -> LocalFinanceState {
        var tx = LocalFinanceTransaction(state: try life(), userId: user, today: "2026-12-11")
        let savings = try tx.insert("accounts", [
            "name": .string("Вклад"), "icon": .string("🏦"), "color": .string("#000"),
            "currency": .string("rub"), "account_type": .string("deposit")
        ])["id"]!
        let deposit = try tx.insert("deposits", ["account_id": savings, "interest_rate": .number("12.5"), "start_date": .string("2026-06-01")])
        try tx.insert("deposit_contributions", ["deposit_id": deposit["id"]!, "amount": .number("100000"), "contributed_at": .string("2026-06-01")])
        let transfer = LocalValue.string(UUID().uuidString.lowercased())
        for (account, type) in [(LocalValue.string(accountId), "expense"), (savings, "income")] {
            try tx.insert("transactions", [
                "account_id": account, "type": .string(type), "amount": .number("500"), "date": .string("2026-12-01"),
                "transfer_group_id": transfer
            ])
        }
        try tx.insert("liabilities", ["name": .string("Ипотека"), "category": .string("mortgage"), "current_balance": .number("500000"), "currency": .string("RUB")])
        try tx.insert("net_worth_snapshots", [
            "snapshot_date": .string("2026-12-11"), "accounts_total": .number("1"), "assets_total": .number("2"),
            "liabilities_total": .number("3"), "net_worth": .number("0"), "currency": .string("RUB")
        ])
        try tx.insert("savings_challenges", [
            "type": .string("no_cafe"), "title": .string("Без кафе"), "duration_days": .number("30"),
            "start_date": .string("2026-12-01"), "end_date": .string("2026-12-30")
        ])
        try tx.insert("user_account_defaults", ["account_id": savings, "default_source_id": .string(accountId)])
        try tx.insert("no_spend_days", ["day": .string("2026-08-01")])
        return tx.state
    }

    private func assertSame(_ a: LocalFinanceState, _ b: LocalFinanceState, file: StaticString = #filePath, line: UInt = #line) {
        for table in LocalFinanceSchema.order {
            XCTAssertEqual(a[table].keys.sorted(), b[table].keys.sorted(), table, file: file, line: line)
            for (key, row) in a[table] {
                let differs = Set(row.keys).union(b[table][key]?.keys ?? [:].keys).filter { row[$0] != b[table][key]?[$0] }
                XCTAssertEqual(differs.map { "\($0): \(String(describing: row[$0])) ≠ \(String(describing: b[table][key]?[$0]))" }, [], table, file: file, line: line)
            }
        }
    }

    func testACopyBringsEverythingBack() throws {
        let state = try life()
        let files = ["journal-photos/\(user)/n/p.jpg": Data([1, 2, 3])]
        let copy = LocalFinanceBackup.make(state: state, files: files, userId: user, now: Date())
        let read = try LocalFinanceBackup.read(copy, for: user)
        assertSame(read.state, state)
        XCTAssertEqual(read.files, files)
        XCTAssertEqual(read.summary.accounts, 2)
        XCTAssertEqual(read.summary.transactions, 701)
        XCTAssertNotNil(read.summary.created)
    }

    func testACopyOpensUnderANewAccount() throws {
        let other = "44444444-4444-4444-8444-444444444444"
        let copy = LocalFinanceBackup.make(state: try life(), files: [:], userId: user, now: Date())
        let read = try LocalFinanceBackup.read(copy, for: other)
        XCTAssertEqual(read.summary.transactions, 701)
        for table in LocalFinanceSchema.order {
            for row in read.state[table].values where row["user_id"] != nil {
                XCTAssertEqual(row["user_id"], .string(other), table)
            }
        }
    }

    func testAnythingElseIsNotACopy() {
        for junk in [Data(), Data("{}".utf8), Data("[1,2]".utf8), Data([0xFF, 0xD8, 0xFF]), Data(#"{"format":"akifi-finances"}"#.utf8)] {
            XCTAssertThrowsError(try LocalFinanceBackup.read(junk, for: user)) {
                XCTAssertEqual($0 as? LocalFinanceBackup.Failure, .unreadable)
            }
        }
        XCTAssertThrowsError(try LocalFinanceBackup.read(Data(#"{"format":"akifi-finances","version":99,"tables":{}}"#.utf8), for: user)) {
            XCTAssertEqual($0 as? LocalFinanceBackup.Failure, .newer)
        }
    }

    func testACopyReplacesWhatIsHere() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = LocalFinanceDatabase(userId: user, directory: directory)
        try await database.perform { try StarterCategories.seed(in: &$0) }
        let state = try life()
        try await database.replace(with: state)
        let now = try await LocalFinanceDatabase(userId: user, directory: directory).snapshot()
        assertSame(now, state)
    }

    // MARK: The move

    /// A server that answers like ours: the same engine behind HTTP.
    private final class Server: @unchecked Sendable {
        let database: LocalFinanceDatabase
        private let store: LocalPostgREST
        private let lock = NSLock()
        private var _uploads: [String: Data] = [:]
        private var _requests = 0
        var failAfter = Int.max

        private let ledgerURL: URL

        init(user: String, directory: URL) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            ledgerURL = directory.appendingPathComponent("sent")
            database = LocalFinanceDatabase(userId: user, directory: directory)
            store = LocalPostgREST(database: database)
        }

        var uploads: [String: Data] { lock.withLock { _uploads } }

        func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let count = lock.withLock { _requests += 1; return _requests }
            if count > failAfter { throw URLError(.networkConnectionLost) }
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return try await store.handle(request)
        }

        func remove(_ path: String) { lock.withLock { _uploads[path] = nil } }

        var requests: Int { lock.withLock { _requests } }

        func upload(_ bucket: String, _ path: String, _ data: Data) -> String {
            lock.withLock { _uploads["\(bucket)/\(path)"] = data }
            return "https://server/\(bucket)/\(path)"
        }

        func move(for user: String) -> FinanceMove {
            FinanceMove(
                userId: user, send: { try await self.send($0) }, upload: { self.upload($0, $1, $2) },
                remove: { self.remove($0) }, ledger: FinanceMove.Ledger(url: ledgerURL)
            )
        }
    }

    private func withServer(_ body: (Server, LocalFinanceFiles) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(Server(user: user, directory: directory), LocalFinanceFiles(userId: user, directory: directory))
    }

    func testTheServerGetsEverythingExactly() async throws {
        let state = try everything()
        try await withServer { server, files in
            try files.write(Data([7]), to: "journal-photos/\(user)/n/p.jpg")
            try await server.move(for: user).run(state: state, files: files)
            let there = try await server.database.snapshot()
            for table in LocalFinanceSchema.order where !["account_members", "budget_members", "financial_notes", "no_spend_days"].contains(table) {
                XCTAssertEqual(there[table].keys.sorted(), state[table].keys.sorted(), table)
            }
            var sent = there, had = state
            for table in ["account_members", "budget_members", "financial_notes", "no_spend_days"] {
                sent.tables[table] = nil
                had.tables[table] = nil
            }
            assertSame(sent, had)
            XCTAssertEqual(there["account_members"].count, 3)
            let primary = there["account_members"].values.first { $0["is_primary"]?.flag == true }
            XCTAssertEqual(primary?["account_id"], .string(accountId))
            let photos = there["financial_notes"].values.first?["photo_urls"]?.items
            XCTAssertEqual(photos, [.string("https://server/journal-photos/\(user)/n/p.jpg")])
            XCTAssertEqual(server.uploads.count, 1)
        }
    }

    /// How many requests a move makes from start to end.
    private func length(of state: LocalFinanceState, withCategories: Bool = false) async throws -> Int {
        var length = 0
        try await withServer { server, files in
            try files.write(Data([7]), to: "journal-photos/\(user)/n/p.jpg")
            if withCategories { try await server.database.perform { try StarterCategories.seed(in: &$0) } }
            try await server.move(for: user).run(state: state, files: files)
            length = server.requests
        }
        return length
    }

    /// The phone stays the only place: a run that failed leaves nothing
    /// behind, wherever it stopped.
    func testAMoveThatFailedLeavesNothingOnTheServer() async throws {
        let state = try life()
        let length = try await length(of: state, withCategories: true)
        var wrote = 0
        for requests in 1..<length {
            try await withServer { server, files in
                try files.write(Data([7]), to: "journal-photos/\(user)/n/p.jpg")
                try await server.database.perform { try StarterCategories.seed(in: &$0) }
                let before = try await server.database.snapshot()
                server.failAfter = requests
                let move = server.move(for: user)
                do { try await move.run(state: state, files: files); return XCTFail("\(requests): finished") } catch {}
                if try await server.database.snapshot()["transactions"].count > 0 { wrote += 1 }
                // No network to take it back with either.
                do { try await move.undo() } catch {}
                server.failAfter = .max
                try await server.move(for: user).undo()
                assertSame(try await server.database.snapshot(), before)
                XCTAssertTrue(server.uploads.isEmpty, "\(requests)")
                XCTAssertNil(move.ledger.read())
            }
        }
        XCTAssertGreaterThan(wrote, 10, "the cuts never got as far as the money")
    }

    /// Corrected and deleted between two tries: the server gets what the
    /// phone has now.
    func testTheSecondTryBringsTheLatest() async throws {
        let state = try life()
        try await withServer { server, files in
            let move = server.move(for: user)
            server.failAfter = try await length(of: state) - 4
            do { try await move.run(state: state, files: files); return XCTFail("finished") } catch {}
            server.failAfter = .max
            let sent = try await server.database.snapshot()["transactions"].count
            XCTAssertEqual(sent, 701)
            var later = state
            let ids = state["transactions"].keys.sorted()
            later.tables["transactions"]?[ids[0]]?["amount_native"] = .number("777")
            later.tables["transactions"]?[ids[1]] = nil
            try await server.move(for: user).run(state: later, files: files)
            let there = try await server.database.snapshot()["transactions"]
            XCTAssertEqual(there.count, 700)
            XCTAssertEqual(there[ids[0]]?["amount_native"], .number("777"))
            XCTAssertNil(there[ids[1]])
        }
    }

    /// What the server already had isn't the move's to remove.
    func testTakingBackSparesWhatWasThere() async throws {
        let state = try life()
        try await withServer { server, files in
            try await server.move(for: user).run(state: state, files: files)
            server.move(for: user).ledger.clear()
            let before = try await server.database.snapshot()
            server.failAfter = server.requests * 2 - 4
            do { try await server.move(for: user).run(state: state, files: files); return XCTFail("finished") } catch {}
            server.failAfter = .max
            try await server.move(for: user).undo()
            assertSame(try await server.database.snapshot(), before)
        }
    }

    func testAMoveCutShortIsFinishedLater() async throws {
        let state = try life()
        try await withServer { server, files in
            server.failAfter = 5
            do {
                try await server.move(for: user).run(state: state, files: files)
                XCTFail("finished without a network")
            } catch {}
            server.failAfter = .max
            try await server.move(for: user).run(state: state, files: files)
            let there = try await server.database.snapshot()
            XCTAssertEqual(there["transactions"].count, 701)
            XCTAssertEqual(there["subscription_payments"].count, 1)
            let goal = there["savings_goals"].values.first?["current_amount"]?.decimal
            XCTAssertEqual(goal, 50)
        }
    }

    func testCategoriesThatAreAlreadyThereAreNotDoubled() async throws {
        let state = try life()
        try await withServer { server, files in
            try await server.database.perform { try StarterCategories.seed(in: &$0) }
            let before = try await server.database.snapshot()["categories"].keys.sorted()
            try await server.move(for: user).run(state: state, files: files)
            let there = try await server.database.snapshot()
            // Only «Подписки», which the charge made here, is new.
            XCTAssertEqual(there["categories"].count - before.count, state["categories"].count - StarterCategories.all.count)
            let food = there["categories"].values.first { $0["icon"]?.text == "🍔" }?["id"]
            XCTAssertEqual(there["transactions"].values.filter { $0["category_id"] == food }.count, 700)
            XCTAssertEqual(there["budgets"].values.first?["category_ids"]?.items, food.map { [$0] })
        }
    }

    func testARefusedRowStopsTheMove() async throws {
        let state = try life()
        try await withServer { _, files in
            let move = FinanceMove(userId: user, send: { request in
                if request.httpMethod == "GET" { return (Data("[]".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
                return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }, upload: { _, _, _ in "" }, remove: { _ in }, ledger: FinanceMove.Ledger(
                url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            ))
            do {
                try await move.run(state: state, files: files)
                XCTFail("a server that kept nothing passed the check")
            } catch let error as FinanceMove.Failure {
                guard case .incomplete = error else { return XCTFail("\(error)") }
            }
        }
    }
}
