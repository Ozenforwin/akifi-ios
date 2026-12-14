import XCTest
import Supabase
@testable import AkifiIOS

/// The on-device finances (ADR-004): tables, rules and the PostgREST that
/// answers the repositories.
final class LocalFinanceStoreTests: XCTestCase {
    private let user = "11111111-1111-4111-8111-111111111111"
    private var directory: URL!
    private var database: LocalFinanceDatabase!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("finances-\(UUID().uuidString)")
        database = LocalFinanceDatabase(userId: user, directory: directory)
    }

    override func tearDown() {
        database = nil
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func tx(_ state: LocalFinanceState = LocalFinanceState()) -> LocalFinanceTransaction {
        LocalFinanceTransaction(state: state, userId: user)
    }

    private func account(_ tx: inout LocalFinanceTransaction, type: String = "checking", currency: String = "rub") throws -> String {
        let row = try tx.insert("accounts", [
            "name": .string("Карта"), "icon": .string("💳"), "color": .string("#fff"),
            "initial_balance": .number("0"), "currency": .string(currency), "account_type": .string(type)
        ])
        return row["id"]!.text!
    }

    // MARK: The file

    func testWhatWasSavedIsThereAfterARestart() async throws {
        let user = user
        try await database.perform { tx in
            try tx.insert("categories", ["name": .string("Еда 🍔"), "icon": .string("🍔"), "color": .string("#fff"), "type": .string("expense")])
        }
        let reopened = LocalFinanceDatabase(userId: user, directory: directory)
        let state = try await reopened.snapshot()
        XCTAssertEqual(state["categories"].values.first?["name"], .string("Еда 🍔"))
        XCTAssertEqual(state["categories"].values.first?["user_id"], .string(user))
        let before = try await database.snapshot()
        XCTAssertEqual(state, before)
    }

    func testAFailedChangeLeavesNothing() async throws {
        do {
            try await database.perform { tx in
                try tx.insert("categories", ["name": .string("Еда"), "icon": .string("🍔"), "color": .string("#fff"), "type": .string("expense")])
                try tx.insert("transactions", ["type": .string("expense"), "amount": .number("1"), "date": .string("2026-12-11")])
            }
            XCTFail("an operation without an account was saved")
        } catch let error as LocalFinanceError {
            XCTAssertEqual(error.code, "23502")
        }
        let state = try await database.snapshot()
        XCTAssertTrue(state.isEmpty)
        let reopened = try await LocalFinanceDatabase(userId: user, directory: directory).snapshot()
        XCTAssertTrue(reopened.isEmpty)
    }

    func testTheBackupOfThePhoneTakesTheFile() async throws {
        _ = try await database.snapshot()
        let url = LocalFinanceDatabase.url(userId: user, directory: directory)
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertNotEqual(values.isExcludedFromBackup, true)
        XCTAssertFalse(LocalFinanceDatabase.defaultDirectory.path.contains("/Caches/"))
    }

    // MARK: Rules

    func testTheFirstAccountIsThePrimaryOneADebtNever() throws {
        var tx = tx()
        let debt = try account(&tx, type: "debt")
        let first = try account(&tx), second = try account(&tx)
        func isPrimary(_ id: String) -> Bool? { tx.rows("account_members", where: "account_id", is: id).first?["is_primary"]?.flag }
        XCTAssertEqual(isPrimary(debt), false)
        XCTAssertEqual(isPrimary(first), true)
        XCTAssertEqual(isPrimary(second), false)
    }

    func testDeletingAnAccountTakesItsOperations() throws {
        var tx = tx()
        let id = try account(&tx)
        try tx.insert("transactions", ["account_id": .string(id), "type": .string("expense"), "amount": .number("10.55"), "date": .string("2026-12-11")])
        XCTAssertEqual(tx.rows("transactions").first?["amount_native"], .number("10.55"))
        try tx.delete("accounts", key: id)
        XCTAssertTrue(tx.rows("accounts").isEmpty)
        XCTAssertTrue(tx.rows("account_members").isEmpty)
        XCTAssertTrue(tx.rows("transactions").isEmpty)
    }

    func testDeletingACategoryKeepsItsOperations() throws {
        var tx = tx()
        let id = try account(&tx)
        let category = try tx.insert("categories", ["name": .string("Еда"), "icon": .string("🍔"), "color": .string("#fff"), "type": .string("expense")])["id"]!
        try tx.insert("transactions", ["account_id": .string(id), "category_id": category, "type": .string("expense"), "amount": .number("1"), "date": .string("2026-12-11")])
        try tx.delete("categories", key: category.text!)
        XCTAssertEqual(tx.rows("transactions").count, 1)
        XCTAssertEqual(tx.rows("transactions").first?["category_id"], .null)
    }

    func testAnOperationOnAMissingAccountIsRefused() {
        var tx = tx()
        XCTAssertThrowsError(try tx.insert("transactions", [
            "account_id": .string(UUID().uuidString), "type": .string("expense"), "amount": .number("1"), "date": .string("2026-12-11")
        ])) { XCTAssertEqual(($0 as? LocalFinanceError)?.code, "23503") }
    }

    func testTheSameIdTwiceIsADuplicate() throws {
        var tx = tx()
        let id = try account(&tx)
        let row: LocalRow = ["id": .string(UUID().uuidString), "account_id": .string(id), "type": .string("expense"), "amount": .number("1"), "date": .string("2026-12-11")]
        try tx.insert("transactions", row)
        XCTAssertThrowsError(try tx.insert("transactions", row)) {
            XCTAssertEqual(($0 as? LocalFinanceError)?.code, "23505")
        }
    }

    func testAMoneySumKeepsItsKopecks() throws {
        var tx = tx()
        let id = try account(&tx)
        for amount in ["0.1", "0.2", "123456789.99", "1e2"] {
            let row = try tx.insert("transactions", ["account_id": .string(id), "type": .string("income"), "amount": try LocalValue.parse(Data(amount.utf8)), "date": .string("2026-12-11")])
            XCTAssertEqual(row["amount"]?.decimal, Decimal(string: amount))
        }
    }

    func testJSONKeepsWhatWasWritten() throws {
        let text = #"{"a":[8.37,-0.10,1e2,12345678901234.56789,0],"s":"«Кофе» \"1\" \\ \n \u0416 \ud83c\udf54 /","t":true,"f":false,"n":null,"o":{}, "e":[] }"#
        let value = try LocalValue.parse(Data(text.utf8))
        guard case .object(let fields) = value else { return XCTFail("not an object") }
        XCTAssertEqual(fields["a"]?.items?.map(\.text), ["8.37", "-0.10", "1e2", "12345678901234.56789", "0"])
        XCTAssertEqual(fields["s"], .string("«Кофе» \"1\" \\ \n Ж 🍔 /"))
        XCTAssertEqual(fields["t"], .bool(true))
        XCTAssertEqual(fields["n"], .null)
        XCTAssertEqual(try LocalValue.parse(value.json), value)
        for junk in ["", "{", "[1,]", "{\"a\"}", "\"abc", "01a", "-", "1.", "nul", "[1] 2", "\"\\x\"", "\"\\u12\"", String(repeating: "[", count: 5000)] {
            XCTAssertThrowsError(try LocalValue.parse(Data(junk.utf8)), junk)
        }
    }

    // MARK: Requests

    private var client: PostgrestClient { SupabaseManager.onDevice(database) }

    private func seed(_ count: Int) async throws -> String {
        let id = UUID().uuidString.lowercased()
        try await database.perform { tx in
            try tx.insert("accounts", ["id": .string(id), "name": .string("Карта"), "icon": .string("💳"), "color": .string("#fff"), "currency": .string("rub"), "account_type": .string("checking")])
            for n in 0..<count {
                try tx.insert("transactions", [
                    "account_id": .string(id), "type": .string("expense"), "amount": .number("\(n).5"),
                    "date": .string("2026-12-\(String(format: "%02d", n % 28 + 1))"), "description": .string("Покупка \(n), «кофе»")
                ])
            }
        }
        return id
    }

    private struct Row: Decodable { let id: String; let amount: Decimal }

    func testAllRowsComeBackPageByPage() async throws {
        _ = try await seed(2345)
        let client = client
        let rows: [Row] = try await SupabasePaging.all("transactions") { count in
            client.from("transactions").select(count: count).order("date", ascending: false)
        }
        XCTAssertEqual(rows.count, 2345)
        XCTAssertEqual(Set(rows.map(\.id)).count, 2345)
    }

    func testFiltersMeanWhatTheyMeanOnTheServer() async throws {
        _ = try await seed(40)
        func count(_ build: (PostgrestFilterBuilder) -> PostgrestFilterBuilder) async throws -> Int {
            let rows: [Row] = try await build(client.from("transactions").select("id,amount")).execute().value
            return rows.count
        }
        let eq = try await count { $0.eq("amount", value: "3.50") }
        XCTAssertEqual(eq, 1)
        let range = try await count { $0.gte("amount", value: 10).lt("amount", value: 20) }
        XCTAssertEqual(range, 10)
        let dates = try await count { $0.gte("date", value: "2026-12-27").lte("date", value: "2026-12-28T23:59:59") }
        XCTAssertEqual(dates, 2)
        let noGroup = try await count { $0.is("transfer_group_id", value: nil) }
        XCTAssertEqual(noGroup, 40)
        let none = try await count { $0.not("transfer_group_id", operator: .is, value: "null") }
        XCTAssertEqual(none, 0)
        let like = try await count { $0.ilike("description", pattern: "%ПОКУПКА 1, «КОФЕ»%") }
        XCTAssertEqual(like, 1)
        let either = try await count { $0.or("amount.eq.1.5,amount.eq.2.5") }
        XCTAssertEqual(either, 2)
        let some = try await count { $0.in("amount", values: ["1.5", "2.5", "7.5"]) }
        XCTAssertEqual(some, 3)
    }

    func testSingleFailsOnNothingTheWayTheServerDoes() async throws {
        do {
            let _: Row = try await client.from("transactions").select("id,amount").eq("id", value: UUID().uuidString).single().execute().value
            XCTFail("a row out of nowhere")
        } catch let error as PostgrestError {
            XCTAssertEqual(error.code, "PGRST116")
        }
    }

    func testARepeatedCreateLooksLikeOneOnTheServer() async throws {
        let account = try await seed(0)
        struct New: Encodable { let id: String; let account_id: String; let type = "expense"; let amount = 5; let date = "2026-12-11" }
        let new = New(id: UUID().uuidString, account_id: account)
        try await client.from("transactions").insert(new).execute()
        do {
            try await client.from("transactions").insert(new).execute()
            XCTFail("the same operation twice")
        } catch let error as PostgrestError {
            XCTAssertEqual(error.code, "23505")
        }
    }

    func testWhatItDoesNotKnowItRefuses() async throws {
        do {
            try await client.rpc("create_account_invite").execute()
            XCTFail("answered a question it cannot know")
        } catch {}
        do {
            try await client.from("profiles").select().execute()
            XCTFail("the profile is not here")
        } catch {}
    }

    // MARK: The wall

    func testOnlyWhatIsNotAboutMoneyLeavesThePhone() {
        func allowed(_ path: String, _ method: String = "GET") -> Bool {
            FinanceFirewall.allows(URL(string: "https://example.supabase.co" + path)!, method: method)
        }
        for table in LocalFinanceSchema.all.map(\.name) {
            XCTAssertFalse(allowed("/rest/v1/\(table)"), table)
            XCTAssertFalse(allowed("/rest/v1/\(table)", "POST"), table)
        }
        for path in ["/rest/v1/rpc/get_budget_metrics", "/rest/v1/rpc/create_account_invite", "/functions/v1/assistant-query",
                     "/functions/v1/analyze-receipt", "/storage/v1/object/account-covers/a/b.jpg",
                     "/storage/v1/object/journal-photos/avatars/b.jpg", "/graphql/v1", "/rest/v1/", "/"] {
            XCTAssertFalse(allowed(path, "POST"), path)
        }
        XCTAssertFalse(allowed("/rest/v1/fx_rates", "POST"))
        for path in ["/auth/v1/token", "/rest/v1/profiles", "/rest/v1/achievements", "/rest/v1/fx_rates",
                     "/storage/v1/object/avatars/u/a.jpg", "/storage/v1/object/public/avatars/u/a.jpg", "/functions/v1/delete-account"] {
            XCTAssertTrue(allowed(path), path)
        }
    }

    /// The first lock: a query about money goes through
    /// `SupabaseManager.finances`, which knows where the money is.
    func testNoQueryAboutMoneyNamesTheServer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AkifiIOS")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100)
        let tables = LocalFinanceSchema.all.map(\.name).joined(separator: "|")
        let direct = try NSRegularExpression(pattern: "\\bclient\\s*\\.from\\(\"(\(tables))\"\\)")
        let any = try NSRegularExpression(pattern: "\\.from\\(\"(\(tables))\"\\)")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            if any.firstMatch(in: text, range: range) != nil {
                XCTAssertTrue(text.contains("SupabaseManager.shared.finances") || text.contains("client: PostgrestClient"), file.lastPathComponent)
                XCTAssertFalse(text.contains("let supabase = SupabaseManager.shared.client") && !Self.mixed.contains(file.lastPathComponent), file.lastPathComponent)
            }
            XCTAssertFalse(text.contains("SupabaseManager.shared.client\n") && direct.firstMatch(in: text, range: range) != nil, file.lastPathComponent)
        }
    }

    /// Ask the server for an invite (the person is told first) and the
    /// finances for the rest.
    private static let mixed: Set<String> = ["ShareBudgetView.swift", "ShareAccountView.swift"]
}
