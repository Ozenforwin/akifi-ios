import Foundation
import Observation

/// «Уведомления»: the pushes of the last weeks (from the server) and what
/// the user has already seen (on this device, per user).
@Observable @MainActor
final class NotificationFeedStore {
    static let shared = NotificationFeedStore()

    private(set) var rows: [NotificationLogRow] = []
    /// A refresh of this session came back (or failed).
    private(set) var hasLoaded = false
    /// The last refresh failed (offline): the history may be old.
    private(set) var loadFailed = false
    private(set) var seen = NotificationFeedSeen()

    @ObservationIgnored private var userId: String?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var historyCache: (rows: [NotificationLogRow], day: Date, items: [NotificationFeedItem])?

    /// Network seam (tests replace it).
    struct Remote: Sendable {
        var fetch: @Sendable (_ since: Date) async throws -> [NotificationLogRow]
        var currentUserId: @Sendable () async throws -> String

        static let live = Remote(
            fetch: { try await NotificationLogRepository().fetch(since: $0) },
            currentUserId: { try await SupabaseManager.shared.currentUserId() }
        )
    }

    @ObservationIgnored var remote: Remote = .live
    @ObservationIgnored var defaults: UserDefaults = .standard

    private static func seenKey(_ userId: String) -> String { "notificationFeed.seen.\(userId)" }

    /// Reads the history again. Another user signed in: their own seen
    /// state, and nothing of the previous user's on screen meanwhile.
    func refresh(now: Date = Date()) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let user = try? await remote.currentUserId() else { return }
        if user != userId {
            userId = user
            rows = []
            hasLoaded = false
            seen = loadSeen(user)
        }
        let since = AppDateFormatters.localCalendar.date(byAdding: .day, value: -NotificationFeed.historyDays, to: now) ?? now
        do {
            let fetched = try await remote.fetch(since)
            guard user == userId else { return }
            if fetched != rows { rows = fetched }
            loadFailed = false
        } catch {
            loadFailed = true
        }
        hasLoaded = true
    }

    /// The history as the feed's rows (`NotificationFeed.historyItems`),
    /// built once per fetched set and day: parsing the pushes' HTML is the
    /// costly part, and the bell asks for it on every render of Home's top
    /// bar. Reads `rows`, so a view calling it follows them.
    func historyItems(now: Date = Date(), calendar: Calendar = AppDateFormatters.localCalendar) -> [NotificationFeedItem] {
        let day = calendar.startOfDay(for: now)
        if let cache = historyCache, cache.day == day, cache.rows == rows {
            return cache.items
        }
        let items = NotificationFeed.historyItems(rows, now: now, calendar: calendar)
        historyCache = (rows, day, items)
        return items
    }

    /// The feed is on screen: everything in it is seen.
    func markSeen(actionIds: Set<String>, now: Date = Date()) {
        let next = NotificationFeedSeen(lastSeen: now, actionIds: actionIds)
        guard next != seen else { return }
        seen = next
        guard let userId, let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: Self.seenKey(userId))
    }

    /// Sign-out: nothing of this user stays in memory.
    func reset() {
        userId = nil
        rows = []
        hasLoaded = false
        loadFailed = false
        seen = NotificationFeedSeen()
        historyCache = nil
    }

    #if DEBUG
    /// The screenshot harness: fixture rows and seen state, no network.
    func useFixture(_ rows: [NotificationLogRow], seen: NotificationFeedSeen) {
        remote = Remote(fetch: { _ in rows }, currentUserId: { "harness" })
        defaults = UserDefaults(suiteName: "UIHarnessNotifications") ?? .standard
        userId = "harness"
        self.rows = rows
        self.seen = seen
        hasLoaded = true
        loadFailed = false
    }
    #endif

    private func loadSeen(_ userId: String) -> NotificationFeedSeen {
        guard let data = defaults.data(forKey: Self.seenKey(userId)),
              let decoded = try? JSONDecoder().decode(NotificationFeedSeen.self, from: data) else {
            return NotificationFeedSeen()
        }
        return decoded
    }
}
