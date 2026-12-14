import Foundation

/// The order accounts are listed in — pure, unit-tested.
///
/// Each member of an account arranges their own list
/// (`account_members.sort_order`); the cards on Home, the widgets and every
/// account picker follow it because they all read `DataStore.accounts`.
enum AccountOrder {
    /// The server's answer: placed accounts by their position, then the
    /// ones the user never placed — primary first, then by creation date
    /// (the only order there was before accounts could be moved).
    static func sorted(_ accounts: [Account], positions: [String: Int]) -> [Account] {
        accounts.sorted { a, b in
            switch (positions[a.id], positions[b.id]) {
            case let (pa?, pb?) where pa != pb: return pa < pb
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if a.isPrimary != b.isPrimary { return a.isPrimary }
            return (a.createdAt ?? "") < (b.createdAt ?? "")
        }
    }

    /// `accounts` in the order of `ids`; the ones not listed keep their
    /// relative order after them.
    static func apply(_ ids: [String], to accounts: [Account]) -> [Account] {
        let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = accounts.filter { place[$0.id] != nil }.sorted { place[$0.id]! < place[$1.id]! }
        return listed + accounts.filter { place[$0.id] == nil }
    }

    /// `ids` with the one at `from` moved to `to` (both clamped).
    static func moved(_ ids: [String], from: Int, to: Int) -> [String] {
        guard ids.indices.contains(from) else { return ids }
        var result = ids
        let id = result.remove(at: from)
        result.insert(id, at: min(max(to, 0), result.count))
        return result
    }
}
