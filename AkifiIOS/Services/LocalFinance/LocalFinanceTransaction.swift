import Foundation

/// Everything in the on-device tables: table → primary key → row.
struct LocalFinanceState: Sendable, Equatable {
    var tables: [String: [String: LocalRow]] = [:]

    subscript(table: String) -> [String: LocalRow] { tables[table] ?? [:] }

    var isEmpty: Bool { tables.values.allSatisfy(\.isEmpty) }
    var counts: [String: Int] { tables.mapValues(\.count).filter { $0.value > 0 } }
}

/// One change set against the tables: either all of it happens or none.
/// Rows get their types, defaults and the server's rules
/// (`LocalFinanceRules`) on the way in, so the phone holds exactly what
/// Postgres would have held — and can hand it over later unchanged.
struct LocalFinanceTransaction {
    private(set) var state: LocalFinanceState
    /// What to write to disk, in order. nil = deleted.
    private(set) var journal: [(table: String, key: String, row: LocalRow?)] = []

    /// `auth.uid()`.
    let userId: String
    let now: Date
    /// The user's calendar day — what the server calls `current_date`.
    let today: String
    /// The user's base currency — the server reads it from the profile.
    let baseCurrency: String

    init(state: LocalFinanceState, userId: String, now: Date = Date(), today: String? = nil, baseCurrency: String = "RUB") {
        self.state = state
        self.userId = userId
        self.now = now
        self.today = today ?? AppDateFormatters.isoDate.string(from: now)
        self.baseCurrency = baseCurrency.uppercased()
    }

    var nowText: String { LocalTimestamp.string(now) }

    // MARK: Read

    func rows(_ table: String) -> [LocalRow] { Array(state[table].values) }

    func row(_ table: String, id: String) -> LocalRow? { state[table][id.lowercased()] }

    func rows(_ table: String, where column: String, is value: String?) -> [LocalRow] {
        guard let value else { return [] }
        return state[table].values.filter { $0[column]?.text == value }
    }

    // MARK: Write

    @discardableResult
    mutating func insert(_ table: String, _ values: LocalRow) throws -> LocalRow {
        let schema = try Self.schema(table)
        var row = try Self.coerce(values, schema)
        for column in schema.columns where row[column.name] == nil {
            row[column.name] = try Self.coerce(fallback(column), column)
        }
        try LocalFinanceRules.beforeInsert(table, &row, in: &self)
        try validate(row, schema)
        let key = schema.key(of: row)
        guard state[table][key] == nil, !collides(row, key: key, schema) else {
            throw LocalFinanceError.duplicate(table)
        }
        put(table, key, row)
        try LocalFinanceRules.afterInsert(table, row, in: &self)
        return state[table][key] ?? row
    }

    /// `on conflict`: the row that already holds these values is updated —
    /// or left alone with `ignore`.
    @discardableResult
    mutating func upsert(_ table: String, _ values: LocalRow, on columns: [String]?, ignore: Bool) throws -> LocalRow? {
        let schema = try Self.schema(table)
        var probe = try Self.coerce(values, schema)
        for column in schema.columns where probe[column.name] == nil {
            probe[column.name] = fallback(column)
        }
        let target = columns ?? schema.primaryKey
        let existing = state[table].first { _, row in
            target.allSatisfy { row[$0] == probe[$0] && !(row[$0]?.isNull ?? true) }
        }
        guard let existing else { return try insert(table, values) }
        guard !ignore else { return nil }
        return try update(table, key: existing.key, values)
    }

    @discardableResult
    mutating func update(_ table: String, key: String, _ values: LocalRow) throws -> LocalRow {
        let schema = try Self.schema(table)
        guard let old = state[table][key] else { throw LocalFinanceError.missingReference("id", table) }
        var row = old.merging(try Self.coerce(values, schema)) { _, new in new }
        try LocalFinanceRules.beforeUpdate(table, old: old, &row, in: &self)
        guard row != old else { return old }
        try validate(row, schema)
        let newKey = schema.key(of: row)
        guard newKey == key || state[table][newKey] == nil, !collides(row, key: key, schema) else {
            throw LocalFinanceError.duplicate(table)
        }
        if newKey != key { drop(table, key) }
        put(table, newKey, row)
        try LocalFinanceRules.afterUpdate(table, old: old, row, in: &self)
        return state[table][newKey] ?? row
    }

    mutating func delete(_ table: String, key: String) throws {
        guard let old = state[table][key] else { return }
        drop(table, key)
        for (child, reference) in LocalFinanceSchema.references[table] ?? [] {
            let schema = try Self.schema(child)
            for row in rows(child, where: reference.column, is: key) {
                let childKey = schema.key(of: row)
                guard state[child][childKey] != nil else { continue }
                switch reference.onDelete {
                case .cascade:
                    try delete(child, key: childKey)
                case .setNull:
                    var next = state[child][childKey] ?? row
                    next[reference.column] = .null
                    put(child, childKey, next)
                }
            }
        }
        try LocalFinanceRules.afterDelete(table, old, in: &self)
    }

    /// A row as it is, with no rule applied — restoring a copy.
    mutating func restore(_ table: String, _ row: LocalRow) throws {
        let schema = try Self.schema(table)
        let row = try Self.coerce(row, schema)
        put(table, schema.key(of: row), row)
    }

    /// Rows whose parent is not there (a damaged copy) go.
    mutating func dropOrphans() {
        for schema in LocalFinanceSchema.all {
            for (key, row) in state[schema.name] {
                var row = row
                var isOrphan = false
                for reference in schema.foreignKeys {
                    guard let id = row[reference.column]?.text, state[reference.table][id] == nil else { continue }
                    if reference.onDelete == .cascade { isOrphan = true } else { row[reference.column] = .null }
                }
                if isOrphan { drop(schema.name, key) } else if row != state[schema.name][key] { put(schema.name, key, row) }
            }
        }
    }

    mutating func removeAll() {
        for (table, rows) in state.tables {
            for key in rows.keys { drop(table, key) }
        }
    }

    private mutating func put(_ table: String, _ key: String, _ row: LocalRow) {
        state.tables[table, default: [:]][key] = row
        journal.append((table, key, row))
    }

    private mutating func drop(_ table: String, _ key: String) {
        state.tables[table]?[key] = nil
        journal.append((table, key, nil))
    }

    // MARK: Types and constraints

    static func schema(_ table: String) throws -> LocalFinanceSchema.Table {
        guard let schema = LocalFinanceSchema.byName[table] else { throw LocalFinanceError.unsupported(table) }
        return schema
    }

    private func fallback(_ column: LocalFinanceSchema.Column) -> LocalValue {
        switch column.fallback {
        case .newID: .string(UUID().uuidString.lowercased())
        case .currentUser: .string(userId)
        case .now: .string(nowText)
        case .value(let value): value
        case nil: .null
        }
    }

    private static func coerce(_ values: LocalRow, _ schema: LocalFinanceSchema.Table) throws -> LocalRow {
        var row = LocalRow(minimumCapacity: schema.columns.count)
        for (name, value) in values {
            guard let column = schema.columnsByName[name] else {
                // A column newer than this schema: kept as it came.
                row[name] = value
                continue
            }
            row[name] = try coerce(value, column)
        }
        return row
    }

    static func coerce(_ value: LocalValue, _ column: LocalFinanceSchema.Column) throws -> LocalValue {
        if value.isNull { return .null }
        func fail() -> LocalFinanceError { .invalid("invalid input for \"\(column.name)\"") }
        func id(_ value: LocalValue) throws -> LocalValue {
            guard case .string(let text) = value, let uuid = UUID(uuidString: text) else { throw fail() }
            return .string(uuid.uuidString.lowercased())
        }
        switch column.type {
        case .uuid:
            return try id(value)
        case .uuidArray:
            guard let items = value.items else { throw fail() }
            return .array(try items.map(id))
        case .text:
            switch value {
            case .string: return value
            case .number(let literal): return .string(literal)
            case .bool(let flag): return .string(flag ? "true" : "false")
            default: throw fail()
            }
        case .textArray:
            guard let items = value.items else { throw fail() }
            return .array(try items.map { guard let text = $0.text else { throw fail() }; return .string(text) })
        case .numeric:
            guard let number = value.decimal, number.isFinite else { throw fail() }
            return .decimal(number)
        case .int:
            guard var number = value.decimal, number.isFinite else { throw fail() }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &number, 0, .plain)
            return .decimal(rounded)
        case .intArray:
            guard let items = value.items else { throw fail() }
            return .array(try items.map { guard let number = $0.int else { throw fail() }; return .number(String(number)) })
        case .bool:
            switch value {
            case .bool: return value
            case .string("true"): return .bool(true)
            case .string("false"): return .bool(false)
            default: throw fail()
            }
        case .date:
            guard let text = value.text, let day = LocalTimestamp.day(text) else { throw fail() }
            return .string(day)
        case .timestamp:
            guard let text = value.text, let stamp = LocalTimestamp.normalize(text) else { throw fail() }
            return .string(stamp)
        case .json:
            return value
        }
    }

    private func validate(_ row: LocalRow, _ schema: LocalFinanceSchema.Table) throws {
        for column in schema.columns where column.required && (row[column.name] ?? .null).isNull {
            throw LocalFinanceError.notNull(column.name, schema.name)
        }
        for reference in schema.foreignKeys {
            guard let id = row[reference.column]?.text else { continue }
            guard state[reference.table][id] != nil else {
                throw LocalFinanceError.missingReference(reference.column, schema.name)
            }
        }
        try LocalFinanceRules.check(schema.name, row)
    }

    /// Whether a unique constraint already has these values in another row.
    private func collides(_ row: LocalRow, key: String, _ schema: LocalFinanceSchema.Table) -> Bool {
        var constraints = schema.unique
        if schema.name == "categories" {
            // Two partial unique indexes on the server.
            constraints.append(row["scope"]?.text == "account"
                ? ["scope", "account_id", "type", "name"] : ["scope", "user_id", "type", "name"])
        }
        guard !constraints.isEmpty else { return false }
        return state[schema.name].contains { otherKey, other in
            otherKey != key && constraints.contains { columns in
                columns.allSatisfy { !(row[$0] ?? .null).isNull && row[$0] == other[$0] }
            }
        }
    }
}
