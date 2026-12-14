import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// Copies of the finances kept on this iPhone. The phone's own iCloud
/// backup takes the file by itself; these are for a person who wants one
/// they can see — by hand, or kept fresh in a folder they picked (usually
/// in their iCloud Drive).
@MainActor
@Observable
final class FinanceCopies {
    static let shared = FinanceCopies()

    /// When the folder last got a copy.
    private(set) var lastCopy: Date?
    /// The folder the copy is kept in; nil = none.
    private(set) var folderName: String?
    /// The folder is on this very iPhone: lost together with it.
    private(set) var folderIsHere = false
    /// The folder can't be reached any more (deleted, access taken away).
    private(set) var folderIsLost = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var userId: String?
    @ObservationIgnored private var isCopying = false

    /// Not at every glance at the phone.
    static let interval: TimeInterval = 4 * 3600

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ name: String) -> String { "financeStorage.copy.\(name).\(userId ?? "")" }

    /// The signed-in person's own folder and dates.
    func load() {
        userId = FinanceStorage.shared.userId
        lastCopy = defaults.object(forKey: key("date")) as? Date
        folderName = defaults.string(forKey: key("folder"))
        folderIsHere = defaults.bool(forKey: key("here"))
        folderIsLost = false
    }

    // MARK: A copy

    /// Everything in one file.
    static func make() async throws -> Data {
        guard let database = FinanceStorage.shared.database, let userId = FinanceStorage.shared.userId else {
            throw FinanceStorageError.onDevice
        }
        let state = try await database.snapshot()
        return await Task.detached(priority: .userInitiated) {
            let store = LocalFinanceFiles(userId: userId)
            var files: [String: Data] = [:]
            for path in store.list() { files[path] = try? store.read(path) }
            return LocalFinanceBackup.make(state: state, files: files, userId: userId, now: Date())
        }.value
    }

    /// «Akifi 2026-12» — a new file each month: a copy of something gone
    /// wrong never replaces the only good one.
    nonisolated static func fileName(_ date: Date) -> String {
        "Akifi \(AppDateFormatters.isoDate.string(from: date).prefix(7))"
    }

    /// Puts what the copy holds in place of what is here.
    static func restore(_ contents: LocalFinanceBackup.Contents) async throws {
        guard let database = FinanceStorage.shared.database, let userId = FinanceStorage.shared.userId else {
            throw FinanceStorageError.onDevice
        }
        try await database.replace(with: contents.state)
        await Task.detached(priority: .userInitiated) {
            let store = LocalFinanceFiles(userId: userId)
            store.removeAll()
            for (path, data) in contents.files { try? store.write(data, to: path) }
        }.value
    }

    /// Reads a file the person picked.
    static func read(_ url: URL) async throws -> LocalFinanceBackup.Contents {
        guard let userId = FinanceStorage.shared.userId else { throw FinanceStorageError.onDevice }
        return try await Task.detached(priority: .userInitiated) {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            return try LocalFinanceBackup.read(Data(contentsOf: url), for: userId)
        }.value
    }

    // MARK: The folder

    func keep(in folder: URL) async {
        load()
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? folder.bookmarkData(options: .minimalBookmark) else {
            folderIsLost = true
            return
        }
        defaults.set(bookmark, forKey: key("bookmark"))
        let name = (try? folder.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
        defaults.set(name ?? folder.lastPathComponent, forKey: key("folder"))
        defaults.set(Self.isOnThisPhone(folder), forKey: key("here"))
        defaults.removeObject(forKey: key("hash"))
        load()
        await copy()
    }

    /// «На iPhone» in «Файлы», as opposed to iCloud Drive and other clouds.
    nonisolated static func isOnThisPhone(_ folder: URL) -> Bool {
        folder.pathComponents.contains("File Provider Storage")
    }

    func stopKeeping() {
        for name in ["bookmark", "folder", "here", "hash", "date"] { defaults.removeObject(forKey: key(name)) }
        load()
    }

    /// When the app goes to the background.
    func copyIfDue(now: Date = Date()) async {
        guard FinanceStorage.shared.isOnDevice else { return }
        if userId != FinanceStorage.shared.userId || userId == nil { load() }
        guard folderName != nil, now.timeIntervalSince(lastCopy ?? .distantPast) >= Self.interval else { return }
        await copy(now: now)
    }

    func copyInBackground() {
        guard FinanceStorage.shared.isOnDevice else { return }
        let time = UIApplication.shared.beginBackgroundTask()
        Task {
            await copyIfDue()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    private func copy(now: Date = Date()) async {
        guard !isCopying, let bookmark = defaults.data(forKey: key("bookmark")) else { return }
        isCopying = true
        defer { isCopying = false }
        do {
            guard let database = FinanceStorage.shared.database else { return }
            // An empty phone (a fresh start, a failed restore) has nothing
            // worth keeping — least of all over a copy that does.
            let state = try await database.snapshot()
            guard !state["accounts"].isEmpty else { return }
            let hash = await Task.detached(priority: .utility) {
                Self.hash(of: state)
            }.value
            if hash != defaults.string(forKey: key("hash")) || !Calendar.current.isDate(lastCopy ?? .distantPast, equalTo: now, toGranularity: .month) {
                let data = try await Self.make()
                try await Task.detached(priority: .utility) {
                    try Self.write(data, bookmark: bookmark, name: Self.fileName(now) + ".json")
                }.value
                defaults.set(hash, forKey: key("hash"))
            }
            defaults.set(now, forKey: key("date"))
            load()
        } catch {
            AppLogger.data.error("Finance copy failed: \(String(describing: error), privacy: .private)")
            folderIsLost = true
        }
    }

    nonisolated private static func hash(of state: LocalFinanceState) -> String {
        let bytes = LocalFinanceBackup.make(state: state, files: [:], userId: "", now: .distantPast)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func write(_ data: Data, bookmark: Data, name: String) throws {
        var isStale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        var refused: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forReplacing, error: &refused) { url in
            do { try data.write(to: url, options: .atomic) } catch { failure = error }
        }
        if let error = refused ?? failure { throw error }
    }
}

/// A copy on its way to «Файлы».
struct FinanceCopyDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
