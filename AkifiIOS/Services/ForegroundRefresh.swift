import Foundation
import Observation
import UserNotifications

/// When a return to the app reloads what the server wrote meanwhile. Pure,
/// unit-tested.
///
/// The server writes on its own: a subscription's charge on its date
/// (`check-subscriptions`), a partner's spend on a shared account, an
/// auto-transfer. Nothing brought those into a running app: coming back
/// from the background refreshed the session, the notification feed and
/// shared accounts, never the operations. A charge announced by a push
/// stayed missing until a pull or a cold start (2026-12-06: «Подписка:
/// Claude Code», 16 596 ₽ — the push came, the list didn't have it).
enum ForegroundRefresh {
    /// Data older than this is reloaded on return.
    static let staleAfter: TimeInterval = 120

    /// - Parameters:
    ///   - lastLoadAt: the last complete load (`DataStore.lastCompleteLoadAt`);
    ///     nil while the first one hasn't landed — that one is on its way, or
    ///     offline, where a reload can only fail.
    ///   - newestNotificationAt: the newest notification still in
    ///     Notification Center. One newer than the data means the server had
    ///     something to say since — reload however recent the data is.
    static func shouldReload(lastLoadAt: Date?, newestNotificationAt: Date?, now: Date) -> Bool {
        guard let lastLoadAt else { return false }
        if let pushed = newestNotificationAt, pushed > lastLoadAt { return true }
        return now.timeIntervalSince(lastLoadAt) >= staleAfter
    }

    /// The date of the newest notification in Notification Center, if any.
    static func newestDeliveredNotification() async -> Date? {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
                continuation.resume(returning: delivered.map(\.date).max())
            }
        }
    }
}

/// Bumped when a push arrives with the app open or is tapped: the server
/// has just written something (a large expense, a charge), so the app
/// reloads at once instead of waiting for `ForegroundRefresh`'s two minutes.
@Observable @MainActor
final class PushArrivals {
    static let shared = PushArrivals()
    private(set) var count = 0

    func arrived() { count += 1 }
}

/// The number on the app icon. The server puts «1» on it with every push
/// (`notify.ts`); nothing took it off, so it stayed on the icon with the
/// feed long read (device feedback 2026-12-08). Inside the app the bell's
/// dot says what is new — opening the app clears the icon.
enum AppIconBadge {
    static func clear() {
        UNUserNotificationCenter.current().setBadgeCount(0) { error in
            if let error {
                AppLogger.notifications.info("Badge reset failed: \(error.localizedDescription)")
            }
        }
    }
}
