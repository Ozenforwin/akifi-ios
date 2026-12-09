import Foundation
import Observation

/// The «день без трат» marks (1.6.5): a marked day counts in the streak like
/// a day with an entry (`StreakHistory`). Shown at once — the mark is kept
/// on the phone and sent to the server; a mark sent without network goes
/// again on the next `refresh`. Kept per user; forgotten on sign-out.
@Observable @MainActor
final class NoSpendDaysStore {
    static let shared = NoSpendDaysStore()

    /// The marked days, «yyyy-MM-dd» — the server's plus those not sent yet.
    private(set) var days: Set<String> = []

    @ObservationIgnored private var userId: String?
    @ObservationIgnored private var unsent: Set<String> = []
    @ObservationIgnored var remote = Remote.live
    @ObservationIgnored let defaults: UserDefaults
    /// Called after the marks change — the widget snapshot is rewritten.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    struct Remote: Sendable {
        var fetchAll: @Sendable () async throws -> [String]
        var add: @Sendable (String) async throws -> Void
        var remove: @Sendable (String) async throws -> Void

        static var live: Remote {
            let repository = NoSpendDayRepository()
            return Remote(
                fetchAll: { try await repository.fetchAll() },
                add: { try await repository.add($0) },
                remove: { try await repository.remove($0) }
            )
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Shows this user's marks kept on the phone, then the server's.
    func refresh(userId: String?) async {
        guard let userId = userId?.lowercased() else { return }
        if self.userId != userId { restore(userId: userId) }
        await sendUnsent()
        guard let fetched = try? await remote.fetchAll(), self.userId == userId else { return }
        update(Set(fetched).union(unsent))
    }

    /// Marks `day` «без трат».
    func mark(_ day: String, userId: String?) async {
        guard let userId = userId?.lowercased() else { return }
        if self.userId != userId { restore(userId: userId) }
        unsent.insert(day)
        update(days.union([day]))
        await sendUnsent()
    }

    /// Takes a mark back (a mistaken tap).
    func unmark(_ day: String) async {
        guard days.contains(day) else { return }
        unsent.remove(day)
        update(days.subtracting([day]))
        do {
            try await remote.remove(day)
        } catch {
            AppLogger.data.warning("no_spend_days remove failed: \(error.localizedDescription)")
        }
    }

    func reset() {
        userId = nil
        unsent = []
        days = []
    }

    // MARK: - Private

    private func sendUnsent() async {
        for day in unsent.sorted() {
            do {
                try await remote.add(day)
                unsent.remove(day)
            } catch {
                AppLogger.data.info("no_spend_days add deferred: \(error.localizedDescription)")
                break
            }
        }
        persist()
    }

    private func update(_ new: Set<String>) {
        guard new != days else { persist(); return }
        days = new
        persist()
        onChange?()
    }

    private func key(_ userId: String) -> String { "noSpendDays.\(userId)" }

    private func restore(userId: String) {
        self.userId = userId
        let stored = defaults.dictionary(forKey: key(userId))
        days = Set(stored?["days"] as? [String] ?? [])
        unsent = Set(stored?["unsent"] as? [String] ?? [])
    }

    private func persist() {
        guard let userId else { return }
        defaults.set(["days": days.sorted(), "unsent": unsent.sorted()], forKey: key(userId))
    }
}
