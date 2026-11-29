import Foundation
import Observation

/// Where a request to open «Пересчёт цен» waits for the signed-in UI.
///
/// Producers: `AppViewModel.open(_:)` (`akifi://price-scan` — the Control
/// Center button) and the Home-screen quick action. Consumer: `MainTabView`
/// presents the camera once no other sheet is up. A request older than
/// `maxAge` is dropped — the camera must not pop up minutes after a tap.
@Observable @MainActor
final class PriceScanInbox {
    static let shared = PriceScanInbox()

    static let maxAge: TimeInterval = 120

    /// When the waiting request came in.
    private(set) var pending: Date?

    func request(now: Date = Date()) {
        pending = now
    }

    /// Takes `akifi://price-scan`; false for any other URL.
    @discardableResult
    func open(_ url: URL, now: Date = Date()) -> Bool {
        guard PriceScanLaunch.isLaunchURL(url) else { return false }
        request(now: now)
        return true
    }

    /// The Home-screen quick action; false for another type.
    @discardableResult
    func handleShortcutItem(type: String, now: Date = Date()) -> Bool {
        guard type == PriceScanLaunch.shortcutType else { return false }
        request(now: now)
        return true
    }

    /// Whether a fresh request was waiting; removes it either way.
    func consume(now: Date = Date()) -> Bool {
        guard let pending else { return false }
        self.pending = nil
        return now.timeIntervalSince(pending) <= Self.maxAge
    }

    /// Sign-out: nothing opens later for the next user.
    func reset() {
        pending = nil
    }
}
