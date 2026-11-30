import Foundation

/// Lets one write per key run at a time. A double tap on «Отметить как
/// рассчитались» used to start two inserts before the first one came back —
/// two settlement rows and an overpaid shared account (UX audit 2026-11-29).
///
/// Value type, no locking: it lives on the main actor next to the state it
/// protects, and `begin` / `end` run there synchronously around the `await`.
struct InFlightGuard: Equatable, Sendable {
    private(set) var active: Set<String> = []

    /// Anything running at all.
    var isBusy: Bool { !active.isEmpty }

    func isActive(_ key: String) -> Bool { active.contains(key) }

    /// Claims `key`. `false` when a write for it is already running — the
    /// caller must not start another one.
    mutating func begin(_ key: String) -> Bool {
        active.insert(key).inserted
    }

    /// Releases `key` (always, success or failure).
    mutating func end(_ key: String) {
        active.remove(key)
    }
}
