import Foundation

/// Pictures that belong to the finances — card covers, journal photos —
/// for a person whose finances stay on this iPhone. Beside the database,
/// and like it in the phone's own backup.
struct LocalFinanceFiles: Sendable {
    /// `akifi-local://journal-photos/<path>` — a photo's address in a row.
    static let scheme = "akifi-local"

    let root: URL

    init(userId: String, directory: URL = LocalFinanceDatabase.defaultDirectory) {
        root = directory.appendingPathComponent("files-\(userId.lowercased())", isDirectory: true)
    }

    /// nil = the finances are on the server.
    static var current: LocalFinanceFiles? {
        guard FinanceStorage.shared.isOnDevice, let userId = FinanceStorage.shared.userId else { return nil }
        return LocalFinanceFiles(userId: userId)
    }

    private func url(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return root.appendingPathComponent(path)
    }

    func read(_ path: String) throws -> Data { try Data(contentsOf: url(path)) }

    func write(_ data: Data, to path: String) throws {
        let file = try url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove(_ path: String) {
        guard let file = try? url(path) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    func removeAll() { try? FileManager.default.removeItem(at: root) }

    /// Every file, by its path.
    func list(_ folder: String = "") -> [String] {
        let base = folder.isEmpty ? root : root.appendingPathComponent(folder)
        guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let prefix = root.resolvingSymlinksInPath().path + "/"
        return walk.compactMap { item -> String? in
            guard let file = item as? URL, (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            let path = file.resolvingSymlinksInPath().path
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
        }.sorted()
    }

    // MARK: Addresses

    static func address(_ path: String) -> String { "\(scheme)://\(path)" }

    /// `akifi-local://a/b/c.jpg` → `a/b/c.jpg`.
    static func path(of address: String) -> String? {
        let prefix = scheme + "://"
        return address.hasPrefix(prefix) ? String(address.dropFirst(prefix.count)) : nil
    }

    /// The bytes behind a row's address, when it is one of ours.
    static func data(at url: URL) -> Data? {
        guard let path = path(of: url.absoluteString) else { return nil }
        return try? current?.read(path)
    }
}
