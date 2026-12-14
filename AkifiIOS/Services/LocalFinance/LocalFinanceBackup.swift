import Foundation

/// The whole of a person's finances in one file they keep themselves —
/// the way onto a new iPhone when the finances are only on this one.
enum LocalFinanceBackup {
    private static let format = "akifi-finances"
    private static let version = 1

    enum Failure: LocalizedError, Equatable {
        /// Not a copy made by Akifi, or a damaged one.
        case unreadable
        /// Made by a newer Akifi.
        case newer

        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "financeStorage.restore.unreadable")
            case .newer: String(localized: "financeStorage.restore.newer")
            }
        }
    }

    struct Summary: Equatable, Sendable {
        var accounts: Int
        var transactions: Int
        var created: Date?
    }

    static func make(state: LocalFinanceState, files: [String: Data], userId: String, now: Date) -> Data {
        var tables: [String: LocalValue] = [:]
        for (name, rows) in state.tables where !rows.isEmpty {
            tables[name] = .array(rows.keys.sorted().compactMap { rows[$0] }.map(LocalValue.object))
        }
        return LocalValue.object([
            "format": .string(format), "version": .number(String(version)),
            "user": .string(userId), "created": .string(LocalTimestamp.string(now)),
            "tables": .object(tables),
            "files": .object(files.mapValues { .string($0.base64EncodedString()) })
        ]).json
    }

    struct Contents: Sendable {
        var summary: Summary
        var state: LocalFinanceState
        var files: [String: Data]
    }

    /// Reads a copy for `userId`. Rows made under another account (the
    /// person signed up again) become theirs; members and settlements of
    /// other people have no place on this phone and are left out.
    static func read(_ data: Data, for userId: String) throws -> Contents {
        guard case .object(let root) = try? LocalValue.parse(data), root["format"]?.text == format,
              case .object(let tables) = root["tables"] else { throw Failure.unreadable }
        guard (root["version"]?.int ?? 0) <= version else { throw Failure.newer }
        let author = root["user"]?.text

        var tx = LocalFinanceTransaction(state: LocalFinanceState(), userId: userId)
        do {
            for name in LocalFinanceSchema.order {
                for item in tables[name]?.items ?? [] {
                    guard case .object(var row) = item else { throw Failure.unreadable }
                    if let owner = row["user_id"]?.text {
                        guard owner == author || owner == userId else { continue }
                        row["user_id"] = .string(userId)
                    }
                    try tx.restore(name, row)
                }
            }
            tx.dropOrphans()
        } catch {
            throw Failure.unreadable
        }
        var files: [String: Data] = [:]
        if case .object(let stored) = root["files"] {
            for (path, value) in stored {
                files[path] = value.text.flatMap { Data(base64Encoded: $0) }
            }
        }
        let summary = Summary(
            accounts: tx.state["accounts"].count, transactions: tx.state["transactions"].count,
            created: root["created"]?.text.flatMap(LocalTimestamp.micros).map { Date(timeIntervalSince1970: Double($0) / 1_000_000) }
        )
        return Contents(summary: summary, state: tx.state, files: files)
    }
}

extension LocalFinanceDatabase {
    /// Puts a copy in place of everything that is here.
    func replace(with state: LocalFinanceState) throws {
        try perform { tx in
            tx.removeAll()
            for table in LocalFinanceSchema.order {
                for row in state[table].values { try tx.restore(table, row) }
            }
        }
    }
}
