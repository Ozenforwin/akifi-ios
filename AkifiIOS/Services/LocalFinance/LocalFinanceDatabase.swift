import Foundation
import SQLite3

/// The user's finances on this iPhone: one SQLite file per person, the
/// whole of it in memory while the app runs. A change reaches the disk
/// before the caller hears that it happened.
///
/// Unlike `PersistenceManager`'s cache the file is NOT excluded from the
/// iPhone's backup: here it is the only copy there is.
actor LocalFinanceDatabase {
    let userId: String
    private let url: URL
    private var handle: SQLiteHandle?
    private var state = LocalFinanceState()
    /// Bumped by every change — the automatic copy knows there is news.
    private(set) var revision = 0

    init(userId: String, directory: URL = LocalFinanceDatabase.defaultDirectory) {
        self.userId = userId
        url = Self.url(userId: userId, directory: directory)
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Finances", isDirectory: true)
    }

    static func url(userId: String, directory: URL = defaultDirectory) -> URL {
        directory.appendingPathComponent("\(userId.lowercased()).sqlite")
    }

    static func exists(userId: String, directory: URL = defaultDirectory) -> Bool {
        FileManager.default.fileExists(atPath: url(userId: userId, directory: directory).path)
    }

    /// For good: the account was deleted.
    static func remove(userId: String, directory: URL = defaultDirectory) {
        let file = url(userId: userId, directory: directory)
        for suffix in ["", "-journal", "-wal", "-shm", ".moved", ".sent"] {
            try? FileManager.default.removeItem(atPath: file.path + suffix)
        }
    }

    /// Moved to the server: out of use, not yet gone.
    static func setAside(userId: String, directory: URL = defaultDirectory) {
        let file = url(userId: userId, directory: directory)
        let aside = file.appendingPathExtension("moved")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: file, to: aside)
    }

    // MARK: Use

    func snapshot() throws -> LocalFinanceState {
        try open()
        return state
    }

    /// Runs `body` as one change: everything it did is saved, or — when it
    /// throws, or the disk refuses — nothing is.
    func perform<T: Sendable>(
        now: Date = Date(), baseCurrency: String = "RUB",
        _ body: @Sendable (inout LocalFinanceTransaction) throws -> T
    ) throws -> T {
        let handle = try open()
        var tx = LocalFinanceTransaction(state: state, userId: userId, now: now, baseCurrency: baseCurrency)
        let result = try body(&tx)
        if !tx.journal.isEmpty {
            try handle.write(tx.journal)
            state = tx.state
            revision += 1
        }
        return result
    }

    @discardableResult
    private func open() throws -> SQLiteHandle {
        if let handle { return handle }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let opened = try SQLiteHandle(url: url)
        state = try opened.load()
        handle = opened
        return opened
    }
}

/// The file itself: `rows(tbl, key, json)`. Used only from inside the actor.
private final class SQLiteHandle {
    private var db: OpaquePointer?

    struct Failure: Error { let message: String }

    init(url: URL) throws {
        // Readable while the phone is locked: a Siri entry or an Apple Pay
        // automation may come before the first look at the screen.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
            | SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else {
            let failure = failure()
            sqlite3_close(db)
            db = nil
            throw failure
        }
        // One file on disk between changes — what a phone backup copies is
        // always whole (a WAL would leave the last changes beside it).
        try run("pragma journal_mode = truncate")
        try run("pragma synchronous = full")
        try run("create table if not exists rows (tbl text not null, key text not null, json blob not null, primary key (tbl, key)) without rowid")
        try run("pragma user_version = 1")
    }

    deinit { sqlite3_close(db) }

    func load() throws -> LocalFinanceState {
        var state = LocalFinanceState()
        let statement = try prepare("select tbl, key, json from rows")
        defer { sqlite3_finalize(statement) }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return state }
            guard step == SQLITE_ROW, let table = sqlite3_column_text(statement, 0),
                  let key = sqlite3_column_text(statement, 1), let bytes = sqlite3_column_blob(statement, 2)
            else { throw failure() }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2)))
            guard case .object(let row) = try LocalValue.parse(data) else { throw Failure(message: "damaged row") }
            state.tables[String(cString: table), default: [:]][String(cString: key)] = row
        }
    }

    func write(_ journal: [(table: String, key: String, row: LocalRow?)]) throws {
        try run("begin immediate")
        do {
            let put = try prepare("insert into rows (tbl, key, json) values (?, ?, ?) on conflict (tbl, key) do update set json = excluded.json")
            defer { sqlite3_finalize(put) }
            let drop = try prepare("delete from rows where tbl = ? and key = ?")
            defer { sqlite3_finalize(drop) }
            for change in journal {
                let statement = change.row == nil ? drop : put
                sqlite3_reset(statement)
                bind(change.table, 1, statement)
                bind(change.key, 2, statement)
                if let row = change.row {
                    let data = LocalValue.object(row).json
                    _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), Self.transient) }
                }
                guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
            }
            try run("commit")
        } catch {
            try? run("rollback")
            throw error
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ text: String, _ index: Int32, _ statement: OpaquePointer?) {
        sqlite3_bind_text(statement, index, text, -1, Self.transient)
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        return statement
    }

    private func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func failure() -> Failure {
        Failure(message: db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "cannot open")
    }
}
