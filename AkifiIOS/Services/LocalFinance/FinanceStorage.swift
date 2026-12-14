import Foundation
import os
import Supabase

/// Where a person keeps their finances. Sign-in, profile and settings are
/// on the server either way (ADR-004).
enum FinanceStorageMode: String, Sendable {
    case server
    /// Only on this iPhone: no financial row, file or question about one
    /// ever reaches our server.
    case device
}

/// The signed-in person's choice. Read from any thread — every request
/// asks it which way to go.
final class FinanceStorage: Sendable {
    static let shared = FinanceStorage()

    private struct State {
        var userId: String?
        var mode = FinanceStorageMode.server
        var database: LocalFinanceDatabase?
    }

    private let state: OSAllocatedUnfairLock<State>
    private let defaults: @Sendable () -> UserDefaults
    private let directory: URL

    private static let activeUserKey = "financeStorage.activeUser"
    private static func modeKey(_ userId: String) -> String { "financeStorage.mode.\(userId)" }

    init(
        defaults: @escaping @Sendable () -> UserDefaults = { .standard },
        directory: URL = LocalFinanceDatabase.defaultDirectory
    ) {
        self.defaults = defaults
        self.directory = directory
        state = OSAllocatedUnfairLock(initialState: State())
        // The last person signed in here: a widget intent or a Siri phrase
        // may ask before the session has been checked.
        activate(userId: defaults().string(forKey: Self.activeUserKey))
    }

    var userId: String? { state.withLock { $0.userId } }
    var mode: FinanceStorageMode { state.withLock { $0.mode } }
    var isOnDevice: Bool { mode == .device }
    /// The finances on this phone; nil when they are on the server.
    var database: LocalFinanceDatabase? { state.withLock { $0.mode == .device ? $0.database : nil } }

    /// What this person chose on this phone; nil = never asked.
    func choice(of userId: String) -> FinanceStorageMode? {
        defaults().string(forKey: Self.modeKey(userId.lowercased())).flatMap(FinanceStorageMode.init(rawValue:))
    }

    /// Somebody signed in (or nobody is).
    func activate(userId: String?) {
        let id = userId?.lowercased()
        let chosen = id.flatMap { choice(of: $0) } ?? .server
        state.withLock { state in
            if state.userId != id || state.mode != chosen {
                state = State(userId: id, mode: chosen)
            }
            if chosen == .device, state.database == nil, let id {
                state.database = LocalFinanceDatabase(userId: id, directory: directory)
            }
        }
        if defaults().string(forKey: Self.activeUserKey) != id { defaults().set(id, forKey: Self.activeUserKey) }
    }

    /// The signed-in person's choice. Moving what they already have is
    /// `FinanceMove`'s job — this only says where the next request goes.
    func choose(_ mode: FinanceStorageMode) {
        guard let id = userId else { return }
        defaults().set(mode.rawValue, forKey: Self.modeKey(id))
        activate(userId: id)
    }

    /// The account is being deleted: the finances on the phone go too.
    func forget(userId: String) {
        let id = userId.lowercased()
        defaults().removeObject(forKey: Self.modeKey(id))
        if self.userId == id {
            state.withLock { $0 = State() }
            defaults().removeObject(forKey: Self.activeUserKey)
        }
        LocalFinanceFiles(userId: id, directory: directory).removeAll()
        LocalFinanceDatabase.remove(userId: id, directory: directory)
    }
}

// MARK: - The finances' client

extension SupabaseManager {
    /// Every query about money goes through here: the server's database, or
    /// the one on this phone — the person's choice. Ask for it anew each
    /// time, the choice can change.
    var finances: PostgrestClient {
        guard let database = FinanceStorage.shared.database else { return client.schema("public") }
        return Self.onDevice(database)
    }

    static func onDevice(_ database: LocalFinanceDatabase) -> PostgrestClient {
        let store = LocalPostgREST(database: database, baseCurrency: {
            UserDefaults.standard.string(forKey: "data_currency")?.uppercased() ?? "RUB"
        })
        return PostgrestClient(url: LocalPostgREST.url, fetch: store.handle, retryEnabled: false)
    }
}

// MARK: - The wall

/// The second lock. With the finances on the phone, any request to our
/// server that is not on the list of things that stay there stops here —
/// also the one somebody forgets to route through `finances`.
final class FinanceFirewall: URLProtocol, @unchecked Sendable {
    /// Tables and functions that hold nothing about anybody's money.
    static let allowedTables: Set<String> = [
        "profiles", "notification_settings", "feature_flags", "user_subscriptions",
        "achievements", "user_achievements", "ai_user_settings"
    ]
    static let allowedRPCs: Set<String> = ["popular_subscription_services"]
    static let allowedFunctions: Set<String> = ["delete-account", "fx-historical", "ios-migrate-auth"]
    static let allowedReads: Set<String> = ["fx_rates", "notification_log"]
    static let allowedBuckets: Set<String> = ["avatars"]

    private static let host = URL(string: AppConstants.supabaseURL)?.host

    /// `URLSession.shared` — what the SDK and the app's own requests use —
    /// asks registered classes first.
    static func install() { URLProtocol.registerClass(FinanceFirewall.self) }

    static func allows(_ url: URL, method: String) -> Bool {
        let path = url.path.split(separator: "/").map(String.init)
        guard path.count >= 3, path[1] == "v1" else { return path.first == "auth" }
        switch path[0] {
        case "auth":
            return true
        case "rest" where path[2] == "rpc":
            return path.count == 4 && allowedRPCs.contains(path[3])
        case "rest":
            return allowedTables.contains(path[2])
                || (["GET", "HEAD"].contains(method) && allowedReads.contains(path[2]))
        case "functions":
            return allowedFunctions.contains(path[2])
        case "storage":
            // object/<bucket>/… or object/{public,sign,…}/<bucket>/…
            let named = path.dropFirst(3).first { !["public", "sign", "authenticated", "info", "list", "upload"].contains($0) }
            return named.map(allowedBuckets.contains) ?? false
        default:
            return false
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard FinanceStorage.shared.isOnDevice, let url = request.url, url.host == host else { return false }
        return !allows(url, method: request.httpMethod ?? "GET")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // The path without its query: that is where the ids are.
        AppLogger.data.error("Finances are on this iPhone — blocked \(self.request.url?.path ?? "", privacy: .public)")
        client?.urlProtocol(self, didFailWithError: FinanceStorageError.onDevice)
    }

    override func stopLoading() {}
}

enum FinanceStorageError: LocalizedError {
    /// The feature needs the finances on the server.
    case onDevice

    var errorDescription: String? { String(localized: "financeStorage.error.onDevice") }
}
