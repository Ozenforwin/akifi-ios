import Foundation

/// The part of PostgREST the app speaks, answered from the on-device
/// tables: the repositories ask exactly what they ask the server.
///
/// What it does not know it refuses (`LocalFinanceError.unsupported`) —
/// nothing is ever passed on to the network.
struct LocalPostgREST: Sendable {
    let database: LocalFinanceDatabase
    var now: @Sendable () -> Date = { Date() }
    var baseCurrency: @Sendable () -> String = { "RUB" }

    /// Not a real host — should a request ever slip past `handle`, there is
    /// nowhere for it to arrive.
    static let url = URL(string: "https://on-this-iphone.invalid/rest/v1")!

    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
    }

    @Sendable
    func handle(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let reply: Reply
        do {
            reply = try await answer(request)
        } catch let error as LocalFinanceError {
            AppLogger.data.warning("On-device store: \(error.code, privacy: .public) \(error.message, privacy: .private)")
            reply = Reply(status: error.status, body: error.body)
        } catch {
            AppLogger.data.error("On-device store failed: \(String(describing: error), privacy: .private)")
            reply = Reply(status: 500, body: LocalFinanceError(status: 500, code: "AKIFI_DISK", message: "the data could not be saved").body)
        }
        var headers = reply.headers
        headers["Content-Type"] = "application/json"
        let response = HTTPURLResponse(
            url: request.url ?? Self.url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers
        )!
        return (request.httpMethod == "HEAD" ? Data() : reply.body, response)
    }

    func answer(_ request: URLRequest) async throws -> Reply {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw LocalFinanceError.unsupported("request")
        }
        let path = components.path.split(separator: "/").map(String.init)
        guard path.count >= 3, path[0] == "rest", path[1] == "v1" else { throw LocalFinanceError.unsupported(components.path) }
        let body = request.httpBody ?? Data()
        if path[2] == "rpc" {
            guard path.count == 4 else { throw LocalFinanceError.unsupported("rpc") }
            let arguments: LocalValue = body.isEmpty ? .object([:]) : try LocalValue.parse(body)
            guard case .object(let values) = arguments else { throw LocalFinanceError.unsupported("rpc arguments") }
            let result = try await perform { try LocalFinanceFunctions.call(path[3], values, in: &$0) }
            return Reply(status: result == nil ? 204 : 200, body: result?.json ?? Data())
        }

        let query = try Query(table: path[2], items: components.queryItems ?? [])
        let prefer = (request.value(forHTTPHeaderField: "Prefer") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let wantsRows = prefer.contains("return=representation")
        let wantsOne = request.value(forHTTPHeaderField: "Accept")?.contains("vnd.pgrst.object") == true

        switch request.httpMethod ?? "GET" {
        case "GET", "HEAD":
            let matched = query.filter(Array(try await database.snapshot()[query.table].values))
            let page = query.page(matched)
            var headers: [String: String] = [:]
            let total = prefer.contains("count=exact") ? String(matched.count) : "*"
            headers["Content-Range"] = page.isEmpty
                ? "*/\(total)" : "\(query.offset)-\(query.offset + page.count - 1)/\(total)"
            return try Self.reply(page, query, one: wantsOne, status: 200, headers: headers)

        case "POST":
            let rows: [LocalRow]
            switch try LocalValue.parse(body) {
            case .object(let row): rows = [row]
            case .array(let values):
                rows = try values.map { guard case .object(let row) = $0 else { throw LocalFinanceError.unsupported("body") }; return row }
            default: throw LocalFinanceError.unsupported("body")
            }
            let merges = prefer.contains("resolution=merge-duplicates")
            let ignores = prefer.contains("resolution=ignore-duplicates")
            let saved = try await perform { tx in
                try rows.compactMap { row -> LocalRow? in
                    guard merges || ignores else { return try tx.insert(query.table, row) }
                    return try tx.upsert(query.table, row, on: query.conflictColumns, ignore: ignores)
                }
            }
            return try Self.reply(wantsRows ? saved : nil, query, one: wantsOne, status: 201)

        case "PATCH":
            guard case .object(let patch) = try LocalValue.parse(body) else { throw LocalFinanceError.unsupported("body") }
            let saved = try await perform { tx in
                let schema = try LocalFinanceTransaction.schema(query.table)
                return try query.filter(tx.rows(query.table)).map { try tx.update(query.table, key: schema.key(of: $0), patch) }
            }
            return try Self.reply(wantsRows ? saved : nil, query, one: wantsOne, status: wantsRows ? 200 : 204)

        case "DELETE":
            let gone = try await perform { tx in
                let schema = try LocalFinanceTransaction.schema(query.table)
                let rows = query.filter(tx.rows(query.table))
                for row in rows { try tx.delete(query.table, key: schema.key(of: row)) }
                return rows
            }
            return try Self.reply(wantsRows ? gone : nil, query, one: wantsOne, status: wantsRows ? 200 : 204)

        default:
            throw LocalFinanceError.unsupported(request.httpMethod ?? "")
        }
    }

    private func perform<T: Sendable>(_ body: @Sendable (inout LocalFinanceTransaction) throws -> T) async throws -> T {
        try await database.perform(now: now(), baseCurrency: baseCurrency(), body)
    }

    private static func reply(
        _ rows: [LocalRow]?, _ query: Query, one: Bool, status: Int, headers: [String: String] = [:]
    ) throws -> Reply {
        guard let rows else { return Reply(status: status, headers: headers) }
        let values = rows.map { LocalValue.object(query.project($0)) }
        guard one else { return Reply(status: status, headers: headers, body: LocalValue.array(values).json) }
        guard values.count == 1 else {
            throw LocalFinanceError(status: 406, code: "PGRST116", message: "The result contains \(values.count) rows")
        }
        return Reply(status: status, headers: headers, body: values[0].json)
    }
}

// MARK: - Query

extension LocalPostgREST {
    struct Query: Sendable {
        let table: String
        let schema: LocalFinanceSchema.Table
        var columns: [String]?
        var conditions: [Condition] = []
        var order: [(column: String, ascending: Bool, nullsFirst: Bool)] = []
        var offset = 0
        var limit: Int?
        var conflictColumns: [String]?

        init(table: String, items: [URLQueryItem]) throws {
            self.table = table
            schema = try LocalFinanceTransaction.schema(table)
            for item in items {
                guard let value = item.value else { continue }
                switch item.name {
                case "select":
                    let names = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard !names.contains(where: { $0.contains("(") || $0.contains(":") }) else { throw LocalFinanceError.unsupported("select \(value)") }
                    columns = names.contains("*") ? nil : names
                case "columns":
                    break
                case "order":
                    order += value.split(separator: ",").map { term in
                        let parts = term.split(separator: ".").map(String.init)
                        let ascending = !parts.contains("desc")
                        let nullsFirst = parts.contains("nullsfirst") || (!ascending && !parts.contains("nullslast"))
                        return (parts[0], ascending, nullsFirst)
                    }
                case "offset": offset = Int(value) ?? 0
                case "limit": limit = Int(value)
                case "on_conflict": conflictColumns = value.split(separator: ",").map(String.init)
                case "or", "and":
                    conditions.append(try Condition(tree: value, any: item.name == "or", schema))
                default:
                    conditions.append(try Condition(column: item.name, expression: value, schema))
                }
            }
        }

        func filter(_ rows: [LocalRow]) -> [LocalRow] {
            let matched = conditions.isEmpty ? rows : rows.filter { row in conditions.allSatisfy { $0.matches(row) } }
            return matched
        }

        func page(_ rows: [LocalRow]) -> [LocalRow] {
            // The key last: a total order, so pages never overlap.
            let sorted = rows.map { ($0, schema.key(of: $0)) }.sorted { a, b in
                for term in order {
                    let x = a.0[term.column] ?? .null, y = b.0[term.column] ?? .null
                    if x == y { continue }
                    if x.isNull || y.isNull { return x.isNull == term.nullsFirst }
                    guard let before = Condition.less(x, y) else { continue }
                    return before == term.ascending
                }
                return a.1 < b.1
            }.map(\.0)
            return Array(sorted.dropFirst(offset).prefix(limit ?? Int.max))
        }

        func project(_ row: LocalRow) -> LocalRow {
            guard let columns else { return row }
            var result = LocalRow(minimumCapacity: columns.count)
            for column in columns { result[column] = row[column] ?? .null }
            return result
        }
    }

    /// One filter, or a tree of them (`or=(…)`).
    indirect enum Condition: Sendable {
        case test(column: String, path: [String], op: String, value: String, list: [String])
        case not(Condition)
        case any([Condition])
        case all([Condition])

        init(column: String, expression: String, _ schema: LocalFinanceSchema.Table) throws {
            if expression.hasPrefix("not.") {
                self = .not(try Condition(column: column, expression: String(expression.dropFirst(4)), schema))
                return
            }
            guard let dot = expression.firstIndex(of: ".") else { throw LocalFinanceError.unsupported("\(column)=\(expression)") }
            let op = String(expression[..<dot])
            var value = String(expression[expression.index(after: dot)...])
            guard ["eq", "neq", "gt", "gte", "lt", "lte", "in", "is", "ilike", "like", "cs"].contains(op) else {
                throw LocalFinanceError.unsupported("\(column)=\(op)")
            }
            // `analysis->transaction_ids`
            let path = column.components(separatedBy: "->").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ">")) }
            var list: [String] = []
            if op == "in" {
                guard value.hasPrefix("("), value.hasSuffix(")") else { throw LocalFinanceError.unsupported("in") }
                list = Self.split(String(value.dropFirst().dropLast())).map(Self.unquote)
            }
            // The same form the rows are kept in.
            if let type = schema.columnsByName[path[0]]?.type, path.count == 1, ["eq", "neq", "gt", "gte", "lt", "lte"].contains(op) {
                switch type {
                case .uuid: value = value.lowercased()
                case .timestamp: value = LocalTimestamp.normalize(value) ?? value
                case .date: value = LocalTimestamp.day(value) ?? value
                default: break
                }
            } else if schema.columnsByName[path[0]]?.type == .uuid {
                list = list.map { $0.lowercased() }
            }
            self = .test(column: path[0], path: Array(path.dropFirst()), op: op, value: value, list: list)
        }

        /// `(a.eq.1,and(b.lt.2,c.is.null))`
        init(tree: String, any: Bool, _ schema: LocalFinanceSchema.Table) throws {
            var inner = tree
            if inner.hasPrefix("("), inner.hasSuffix(")") { inner = String(inner.dropFirst().dropLast()) }
            let parts = try Self.split(inner).map { part -> Condition in
                for (name, isAny) in [("or(", true), ("and(", false)] where part.hasPrefix(name) && part.hasSuffix(")") {
                    return try Condition(tree: String(part.dropFirst(name.count - 1)), any: isAny, schema)
                }
                guard let dot = part.firstIndex(of: ".") else { throw LocalFinanceError.unsupported(part) }
                let column = String(part[..<dot])
                let expression = String(part[part.index(after: dot)...])
                guard let second = expression.firstIndex(of: ".") else { throw LocalFinanceError.unsupported(part) }
                let op = expression[...second]
                return try Condition(column: column, expression: op + Self.unquote(String(expression[expression.index(after: second)...])), schema)
            }
            self = any ? .any(parts) : .all(parts)
        }

        /// On the commas that are not inside quotes or brackets.
        private static func split(_ text: String) -> [String] {
            var parts: [String] = []
            var current = ""
            var depth = 0
            var quoted = false
            var escaped = false
            for character in text {
                if escaped { current.append(character); escaped = false; continue }
                switch character {
                case "\\" where quoted: escaped = true
                case "\"": quoted.toggle()
                case "(" where !quoted: depth += 1
                case ")" where !quoted: depth -= 1
                case "," where !quoted && depth == 0:
                    parts.append(current)
                    current = ""
                    continue
                default: break
                }
                current.append(character)
            }
            if !current.isEmpty || !parts.isEmpty { parts.append(current) }
            return parts
        }

        private static func unquote(_ text: String) -> String {
            guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
            var result = ""
            var escaped = false
            for character in text.dropFirst().dropLast() {
                if character == "\\", !escaped { escaped = true; continue }
                result.append(character)
                escaped = false
            }
            return result
        }

        func matches(_ row: LocalRow) -> Bool {
            switch self {
            case .not(let condition): return !condition.matches(row)
            case .any(let conditions): return conditions.contains { $0.matches(row) }
            case .all(let conditions): return conditions.allSatisfy { $0.matches(row) }
            case .test(let column, let path, let op, let value, let list):
                var field = row[column] ?? .null
                for key in path {
                    guard case .object(let fields) = field else { return false }
                    field = fields[key] ?? .null
                }
                return Self.test(field, op, value, list)
            }
        }

        private static func test(_ field: LocalValue, _ op: String, _ value: String, _ list: [String]) -> Bool {
            if op == "is" {
                switch value.lowercased() {
                case "null": return field.isNull
                case "true": return field.flag == true
                case "false": return field.flag == false
                default: return false
                }
            }
            guard let text = field.text else { return false }
            let other: LocalValue = if case .number = field { .number(value) } else { .string(value) }
            func equal() -> Bool {
                if case .number = field, let a = field.decimal, let b = other.decimal { return a == b }
                return text == value
            }
            switch op {
            case "eq": return equal()
            case "neq": return !equal()
            case "lt": return less(field, other) ?? false
            case "gt": return less(other, field) ?? false
            case "lte": return equal() || (less(field, other) ?? false)
            case "gte": return equal() || (less(other, field) ?? false)
            case "in": return list.contains(text)
            case "like": return Self.like(text, value)
            case "ilike": return Self.like(text.lowercased(), value.lowercased())
            case "cs": return contains(field, value)
            default: return false
            }
        }

        static func less(_ a: LocalValue, _ b: LocalValue) -> Bool? {
            switch (a, b) {
            case (.number, _), (_, .number):
                guard let x = a.decimal, let y = b.decimal else { return nil }
                return x < y
            case (.bool(let x), .bool(let y)):
                return !x && y
            default:
                guard let x = a.text, let y = b.text else { return nil }
                return x < y
            }
        }

        /// SQL `LIKE`: `%` (or PostgREST's `*`) any run, `_` any one
        /// character, `\` takes the next one as it is.
        static func like(_ text: String, _ pattern: String) -> Bool {
            enum Token { case any, one, exact(Character) }
            var tokens: [Token] = []
            var escaped = false
            for character in pattern {
                if escaped { tokens.append(.exact(character)); escaped = false; continue }
                switch character {
                case "\\": escaped = true
                case "%", "*": tokens.append(.any)
                case "_": tokens.append(.one)
                default: tokens.append(.exact(character))
                }
            }
            let characters = Array(text)
            var t = 0, p = 0, star = -1, mark = 0
            while t < characters.count {
                if p < tokens.count, case .any = tokens[p] {
                    star = p
                    mark = t
                    p += 1
                    continue
                }
                if p < tokens.count {
                    switch tokens[p] {
                    case .one: t += 1; p += 1; continue
                    case .exact(let wanted) where wanted == characters[t]: t += 1; p += 1; continue
                    default: break
                    }
                }
                guard star >= 0 else { return false }
                p = star + 1
                mark += 1
                t = mark
            }
            while p < tokens.count {
                guard case .any = tokens[p] else { return false }
                p += 1
            }
            return true
        }

        /// Array containment: `cs.["a"]` or `cs.{a,b}`.
        private static func contains(_ field: LocalValue, _ value: String) -> Bool {
            guard let items = field.items else { return false }
            let wanted: [String]
            if value.hasPrefix("{"), value.hasSuffix("}") {
                wanted = split(String(value.dropFirst().dropLast())).map(unquote)
            } else if case .array(let values) = try? LocalValue.parse(Data(value.utf8)) {
                wanted = values.compactMap(\.text)
            } else {
                return false
            }
            let have = Set(items.compactMap(\.text))
            return wanted.allSatisfy(have.contains)
        }
    }
}
