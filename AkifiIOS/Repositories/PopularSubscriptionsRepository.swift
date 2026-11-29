import Foundation
import Supabase

/// A service many people track (`popular_subscription_services`): its most
/// common spelling and how many different users added it.
struct PopularSubscriptionService: Codable, Equatable, Sendable {
    let name: String
    let users: Int
}

/// The «Популярные» chips' real-usage part. The server returns a name
/// only once at least five different users added it (a fixed floor in SQL,
/// migration 20261129200000) — no one's personal subscription can surface.
final class PopularSubscriptionsRepository: Sendable {
    private let supabase = SupabaseManager.shared.client

    private struct Params: Encodable, Sendable {
        let p_limit: Int
    }

    func fetch(limit: Int = 20) async throws -> [PopularSubscriptionService] {
        // bounded-fetch: the RPC clamps its result to at most 30 rows (LIMIT least(greatest(p_limit,1),30)).
        try await supabase
            .rpc("popular_subscription_services", params: Params(p_limit: limit))
            .execute()
            .value
    }
}

/// The popular names, kept for a day on this device (aggregate data, not
/// the user's own — it survives sign-out).
@MainActor @Observable
final class PopularSubscriptionsStore {
    static let shared = PopularSubscriptionsStore()

    private(set) var names: [String] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable () async throws -> [PopularSubscriptionService]
    @ObservationIgnored private var isRefreshing = false

    static let namesKey = "subscriptions.popular.names"
    static let fetchedAtKey = "subscriptions.popular.fetchedAt"
    /// Popularity moves slowly: once a day is plenty.
    static let maxAge: TimeInterval = 24 * 60 * 60

    init(
        defaults: UserDefaults = .standard,
        fetch: @escaping @Sendable () async throws -> [PopularSubscriptionService] = { try await PopularSubscriptionsRepository().fetch() }
    ) {
        self.defaults = defaults
        self.fetch = fetch
        names = defaults.stringArray(forKey: Self.namesKey) ?? []
    }

    /// Asks the server when the copy is older than a day. A failure keeps
    /// the last copy (or none — the form still has its own list).
    func refreshIfStale(now: Date = Date()) async {
        let fetchedAt = defaults.object(forKey: Self.fetchedAtKey) as? Date
        if let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.maxAge { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let services = try await fetch()
            names = services.map(\.name)
            defaults.set(names, forKey: Self.namesKey)
            defaults.set(now, forKey: Self.fetchedAtKey)
        } catch {
            AppLogger.data.debug("Popular subscriptions not loaded: \(error.localizedDescription, privacy: .public)")
        }
    }
}
