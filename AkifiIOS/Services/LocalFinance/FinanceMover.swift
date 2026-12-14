import Foundation
import Observation
import Supabase

/// Runs `FinanceMove` for a screen: from this iPhone to the server.
@MainActor
@Observable
final class FinanceMover {
    enum State: Equatable {
        case idle
        case moving(Double)
        case failed(String)
    }

    private(set) var state = State.idle

    var isMoving: Bool { if case .moving = state { true } else { false } }

    /// A move, or taking one back, is on its way: one at a time.
    private static var isRunning = false

    /// true — the finances are on the server now.
    func move(_ app: AppViewModel) async -> Bool {
        guard let database = FinanceStorage.shared.database, let userId = FinanceStorage.shared.userId else {
            return !FinanceStorage.shared.isOnDevice
        }
        guard !Self.isRunning else { return false }
        Self.isRunning = true
        defer { Self.isRunning = false }
        state = .moving(0)
        var started: FinanceMove?
        do {
            let move = try await FinanceMove.live()
            guard move.userId == userId else { throw FinanceMove.Failure.noSession }
            started = move
            // Something may be written meanwhile (Siri, a shortcut).
            var moved = -1
            while moved != (await database.revision) {
                moved = await database.revision
                try await move.run(state: try await database.snapshot(), files: LocalFinanceFiles(userId: userId)) { [weak self] done in
                    Task { @MainActor in self?.advance(done) }
                }
            }
            FinanceStorage.shared.choose(.server)
            move.ledger.clear()
            FinanceStorage.remember(.server)
            LocalFinanceDatabase.setAside(userId: userId)
            await app.dataStore.loadAll()
            state = .idle
            return true
        } catch {
            try? await started?.undo()
            state = .failed(FormErrorMessage.text(for: error))
            return false
        }
    }

    /// A move that failed without a network couldn't take back what it had
    /// sent: whenever the app opens.
    static func takeBackIfNeeded() async {
        guard !isRunning, FinanceStorage.shared.isOnDevice, let userId = FinanceStorage.shared.userId,
              FileManager.default.fileExists(atPath: FinanceMove.ledgerURL(userId).path) else { return }
        isRunning = true
        defer { isRunning = false }
        guard let move = try? await FinanceMove.live(), move.userId == userId else { return }
        try? await move.undo()
    }

    private func advance(_ done: Double) {
        if case .moving(let shown) = state, done > shown { state = .moving(done) }
    }
}

extension FinanceStorage {
    private static let metadataKey = "finance_storage"

    /// With the account, not with the money: on their next iPhone the app
    /// must know not to send anything before it asks.
    static func remember(_ mode: FinanceStorageMode) {
        Task {
            _ = try? await SupabaseManager.shared.client.auth.update(
                user: UserAttributes(data: [metadataKey: .string(mode.rawValue)])
            )
        }
    }

    /// A phone where this person hasn't been asked yet.
    func adopt(_ user: User) {
        let id = user.id.uuidString.lowercased()
        guard id == userId, choice(of: id) == nil,
              user.userMetadata[Self.metadataKey]?.stringValue == FinanceStorageMode.device.rawValue else { return }
        choose(.device)
    }
}
