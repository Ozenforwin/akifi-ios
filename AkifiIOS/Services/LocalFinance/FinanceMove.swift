import Foundation
import Supabase

/// Moves a person's finances from this iPhone to the server — only when
/// they asked for it (a shared account, a second device, the assistant).
///
/// All or nothing. The phone stays the place the app reads from until the
/// server has been seen to hold every row, and the file here is put aside,
/// not deleted. A run cut short takes back what it had already sent
/// (`undo`): nothing of a person who stayed on their iPhone is left on the
/// server, and the next run can't meet its own old rows — an operation
/// corrected or deleted in between would come back as it was.
struct FinanceMove: Sendable {
    enum Failure: LocalizedError, Equatable {
        case noSession
        case refused(table: String, status: Int)
        case incomplete(table: String, missing: Int)

        var errorDescription: String? {
            switch self {
            case .noSession: String(localized: "financeStorage.move.error.session")
            case .refused, .incomplete: String(localized: "financeStorage.move.error.unfinished")
            }
        }
    }

    /// One request to the server's database. Seam for tests.
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    /// Stores a picture: bucket, path, bytes → its address in a row.
    typealias Upload = @Sendable (_ bucket: String, _ path: String, _ data: Data) async throws -> String

    let userId: String
    let send: Send
    let upload: Upload
    /// «bucket/path» — best effort.
    let remove: @Sendable (String) async -> Void
    /// What has been sent, until it is certain to stay there.
    let ledger: Ledger
    /// Rows per request.
    var chunk = 300

    /// 0…1.
    func run(
        state: LocalFinanceState, files: LocalFinanceFiles,
        progress: @Sendable @escaping (Double) -> Void = { _ in }
    ) async throws {
        try await undo()
        var state = state
        try await adoptServerCategories(&state)
        try await writeLedger(state)
        try await uploadJournalPhotos(&state, files)
        let batches = Self.batches(state)
        let total = Double(batches.reduce(0) { $0 + $1.rows.count } * 2 + 1)
        var done = 0.0
        for batch in batches {
            for start in stride(from: 0, to: batch.rows.count, by: chunk) {
                let part = Array(batch.rows[start..<min(start + chunk, batch.rows.count)])
                try await insert(part, into: batch.table)
                done += Double(part.count)
                progress(done / total)
            }
        }
        try await uploadCovers(state, files)
        try await restoreMemberships(state)
        await sendNoSpendDays(state)
        for batch in batches {
            try await verify(batch)
            done += Double(batch.rows.count)
            progress(done / total)
        }
        progress(1)
    }

    // MARK: Taking it back

    /// The rows a run is about to create on the server, kept on the phone.
    struct Ledger: Sendable {
        struct Entry: Codable, Equatable {
            /// Table → ids.
            var rows: [String: [String]]
            /// «bucket/path».
            var files: [String]
        }

        let url: URL

        func read() -> Entry? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) } }
        func write(_ entry: Entry) throws { try JSONEncoder().encode(entry).write(to: url, options: .atomic) }
        func clear() { try? FileManager.default.removeItem(at: url) }
    }

    /// Only what isn't there yet: a row the server already had — an old
    /// copy brought back, a second phone — is never ours to remove.
    private func writeLedger(_ state: LocalFinanceState) async throws {
        var entry = Ledger.Entry(rows: [:], files: [])
        for (table, batches) in Dictionary(grouping: Self.batches(state), by: \.table) {
            guard LocalFinanceSchema.byName[table]?.primaryKey == ["id"] else { continue }
            let there = Set(try await rows(table, select: "id").compactMap { $0["id"]?.text })
            entry.rows[table] = batches.flatMap(\.rows).compactMap { $0["id"]?.text }.filter { !there.contains($0) }
        }
        let notes = Set(entry.rows["financial_notes"] ?? [])
        for (id, row) in state["financial_notes"] where notes.contains(id) {
            entry.files += (row["photo_urls"]?.items ?? []).compactMap { $0.text.flatMap(LocalFinanceFiles.path(of:)) }
        }
        let accounts = Set(entry.rows["accounts"] ?? [])
        for (id, row) in state["accounts"] where accounts.contains(id) {
            if let path = row["cover_path"]?.text { entry.files.append("\(AccountCoverPath.bucket)/\(path)") }
        }
        try ledger.write(entry)
    }

    /// Removes from the server what a run cut short had sent. Children
    /// before parents.
    func undo() async throws {
        guard let entry = ledger.read() else { return }
        for table in LocalFinanceSchema.order.reversed() {
            let ids = entry.rows[table] ?? []
            for start in stride(from: 0, to: ids.count, by: 100) {
                let part = ids[start..<min(start + 100, ids.count)].joined(separator: ",")
                _ = try await perform(request("DELETE", table, query: "id=in.(\(part))", prefer: "return=minimal"), table: table)
            }
        }
        for path in entry.files { await remove(path) }
        ledger.clear()
    }

    // MARK: What goes

    struct Batch: Equatable {
        let table: String
        let rows: [LocalRow]
    }

    /// Written by the server itself when the account or budget arrives.
    private static let serverMade: Set<String> = ["account_members", "budget_members", "receipt_scans"]
    /// The server takes these days through a function of their own.
    private static let separate: Set<String> = ["no_spend_days"]

    /// Parents before children. Money accounts before debts — the first
    /// account becomes the primary one, and a debt can't be.
    static func batches(_ state: LocalFinanceState) -> [Batch] {
        LocalFinanceSchema.order.flatMap { table -> [Batch] in
            guard !serverMade.contains(table), !separate.contains(table) else { return [] }
            let rows = state[table].keys.sorted().compactMap { state[table][$0] }.map { uploadable($0, table) }
            guard !rows.isEmpty else { return [] }
            guard table == "accounts" else { return [Batch(table: table, rows: rows)] }
            let isDebt: (LocalRow) -> Bool = { $0["account_type"]?.text == "debt" }
            return [rows.filter { !isDebt($0) }, rows.filter(isDebt)].filter { !$0.isEmpty }.map { Batch(table: table, rows: $0) }
        }
    }

    private static func uploadable(_ row: LocalRow, _ table: String) -> LocalRow {
        var row = row
        // The server checks that the picture exists: it follows.
        if table == "accounts" { row["cover_path"] = .null }
        if table == "transactions" { row["personal_debt_user_id"] = .null }
        return row
    }

    // MARK: Categories that are already there

    /// A person who came through Telegram has «Еда» on the server: a
    /// second one with the same name is refused, so the rows here point
    /// at that one instead.
    private func adoptServerCategories(_ state: inout LocalFinanceState) async throws {
        guard !state["categories"].isEmpty else { return }
        let existing = try await rows("categories", select: "id,name,type,scope,user_id")
        var replace: [String: String] = [:]
        for (key, row) in state["categories"] where row["scope"]?.text != "account" {
            let twin = existing.first {
                $0["user_id"]?.text == userId && $0["scope"]?.text != "account"
                    && $0["name"] == row["name"] && $0["type"] == row["type"]
            }
            if let id = twin?["id"]?.text, id != key { replace[key] = id }
        }
        guard !replace.isEmpty else { return }
        func renamed(_ value: LocalValue) -> LocalValue {
            switch value {
            case .string(let id): .string(replace[id] ?? id)
            case .array(let ids): .array(ids.map(renamed))
            default: value
            }
        }
        for key in replace.keys { state.tables["categories"]?[key] = nil }
        for (table, column) in [("transactions", "category_id"), ("subscriptions", "category_id"),
                                ("savings_challenges", "category_id"), ("budgets", "category_ids")] {
            for (key, row) in state[table] {
                guard let value = row[column] else { continue }
                state.tables[table]?[key]?[column] = renamed(value)
            }
        }
    }

    // MARK: Pictures

    private func uploadJournalPhotos(_ state: inout LocalFinanceState, _ files: LocalFinanceFiles) async throws {
        for (key, row) in state["financial_notes"] {
            let addresses = (row["photo_urls"]?.items ?? []).compactMap(\.text)
            guard addresses.contains(where: { LocalFinanceFiles.path(of: $0) != nil }) else { continue }
            var moved: [LocalValue] = []
            for address in addresses {
                guard let path = LocalFinanceFiles.path(of: address) else { moved.append(.string(address)); continue }
                guard let data = try? files.read(path), let slash = path.firstIndex(of: "/") else { continue }
                let url = try await upload(String(path[..<slash]), String(path[path.index(after: slash)...]), data)
                moved.append(.string(url))
            }
            state.tables["financial_notes"]?[key]?["photo_urls"] = .array(moved)
        }
    }

    private func uploadCovers(_ state: LocalFinanceState, _ files: LocalFinanceFiles) async throws {
        for (id, row) in state["accounts"] {
            guard let path = row["cover_path"]?.text,
                  let data = try? files.read("\(AccountCoverPath.bucket)/\(path)") else { continue }
            _ = try await upload(AccountCoverPath.bucket, path, data)
            try await patch("accounts", "id=eq.\(id)", ["cover_path": .string(path)])
        }
    }

    // MARK: Order and the primary account

    private func restoreMemberships(_ state: LocalFinanceState) async throws {
        let members = state["account_members"].values
        let ordered = members.filter { $0["sort_order"]?.int != nil }
            .sorted { ($0["sort_order"]?.int ?? 0) < ($1["sort_order"]?.int ?? 0) }
            .compactMap { $0["account_id"] }
        if !ordered.isEmpty { try await call("set_my_account_order", ["p_account_ids": .array(ordered)]) }
        if let primary = members.first(where: { $0["is_primary"]?.flag == true })?["account_id"] {
            try await call("set_my_primary_account", ["p_account_id": primary])
        }
    }

    /// «Дней без трат» older than a few days can't simply be inserted (so
    /// that a streak isn't made up), and they aren't worth stopping for.
    private func sendNoSpendDays(_ state: LocalFinanceState) async {
        let days = state["no_spend_days"].values.compactMap { $0["day"] }
        guard !days.isEmpty else { return }
        try? await call("import_no_spend_days", ["p_days": .array(days)])
    }

    // MARK: Requests

    private func request(_ method: String, _ path: String, query: String = "", prefer: String? = nil, body: LocalValue? = nil) -> URLRequest {
        var components = URLComponents(string: "\(AppConstants.supabaseURL)/rest/v1/\(path)")!
        components.percentEncodedQuery = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The server's trigger reads it: no push for an operation that is
        // only moving house.
        request.setValue("1", forHTTPHeaderField: "x-akifi-import")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        request.httpBody = body?.json
        return request
    }

    private func perform(_ request: URLRequest, table: String) async throws -> Data {
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? LocalValue.parse(data)).flatMap { value -> String? in
                if case .object(let fields) = value { return fields["code"]?.text }
                return nil
            }
            AppLogger.data.error("Finance move: \(table, privacy: .public) answered \(status) \(code ?? "", privacy: .public)")
            throw Failure.refused(table: table, status: status)
        }
        return data
    }

    private func insert(_ rows: [LocalRow], into table: String) async throws {
        // Every row with the same keys — a bulk insert takes its columns
        // from all of them and fills the gaps with null.
        let keys = Set(rows.flatMap(\.keys))
        let body = LocalValue.array(rows.map { row in
            .object(Dictionary(uniqueKeysWithValues: keys.map { ($0, row[$0] ?? .null) }))
        })
        let primaryKey = (LocalFinanceSchema.byName[table]?.primaryKey ?? ["id"]).joined(separator: ",")
        _ = try await perform(request(
            "POST", table, query: "on_conflict=\(primaryKey)",
            prefer: "resolution=ignore-duplicates,return=minimal", body: body
        ), table: table)
    }

    private func patch(_ table: String, _ query: String, _ values: LocalRow) async throws {
        _ = try await perform(request("PATCH", table, query: query, prefer: "return=minimal", body: .object(values)), table: table)
    }

    private func call(_ function: String, _ arguments: LocalRow) async throws {
        _ = try await perform(request("POST", "rpc/\(function)", body: .object(arguments)), table: function)
    }

    /// Complete (ADR-003): until a page comes back empty.
    private func rows(_ table: String, select: String) async throws -> [LocalRow] {
        let order = LocalFinanceSchema.byName[table]?.primaryKey.joined(separator: ",") ?? "id"
        var all: [LocalRow] = []
        while true {
            let data = try await perform(request(
                "GET", table, query: "select=\(select)&order=\(order)&offset=\(all.count)&limit=1000"
            ), table: table)
            guard case .array(let page) = try LocalValue.parse(data) else { return all }
            if page.isEmpty { return all }
            all += page.compactMap { if case .object(let row) = $0 { row } else { nil } }
        }
    }

    private func verify(_ batch: Batch) async throws {
        guard let schema = LocalFinanceSchema.byName[batch.table] else { return }
        let there = Set(try await rows(batch.table, select: schema.primaryKey.joined(separator: ",")).map(schema.key(of:)))
        let missing = batch.rows.filter { !there.contains(schema.key(of: $0)) }.count
        if missing > 0 { throw Failure.incomplete(table: batch.table, missing: missing) }
    }
}

extension FinanceMove {
    static func ledgerURL(_ userId: String) -> URL {
        LocalFinanceDatabase.url(userId: userId).appendingPathExtension("sent")
    }

    /// The real thing: the signed-in session, past the wall — this is the
    /// one place that may carry finances to the server.
    static func live() async throws -> FinanceMove {
        guard let session = await SupabaseManager.shared.validSession() else { throw Failure.noSession }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        let network = URLSession(configuration: configuration)
        let token = session.accessToken
        let send: Send = { request in
            var request = request
            request.setValue(AppConstants.supabaseAnonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await network.data(for: request)
        }
        let upload: Upload = { bucket, path, data in
            var request = URLRequest(url: URL(string: "\(AppConstants.supabaseURL)/storage/v1/object/\(bucket)/\(path)")!)
            request.httpMethod = "POST"
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
            let (_, response) = try await send(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // 400/409: a run that was cut short has already stored it.
            guard (200..<300).contains(status) || status == 409 || status == 400 else {
                throw Failure.refused(table: bucket, status: status)
            }
            return "\(AppConstants.supabaseURL)/storage/v1/object/public/\(bucket)/\(path)"
        }
        let remove: @Sendable (String) async -> Void = { path in
            var request = URLRequest(url: URL(string: "\(AppConstants.supabaseURL)/storage/v1/object/\(path)")!)
            request.httpMethod = "DELETE"
            _ = try? await send(request)
        }
        let userId = session.user.id.uuidString.lowercased()
        return FinanceMove(
            userId: userId, send: send, upload: upload, remove: remove,
            ledger: Ledger(url: ledgerURL(userId))
        )
    }
}
