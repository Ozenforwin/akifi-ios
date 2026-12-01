import Foundation
import Observation
import UIKit

/// The one save / delete feedback of the app: the small glass toast near
/// the top — «Записано: Кофе 300 ₽ · Отменить», «Удалено: Кафе 300 ₽ ·
/// Отменить», «Изменения сохранены». Every way of creating an operation
/// (quick entry, the full form, a transfer, a receipt, Apple Pay) and every
/// swipe-delete goes through here; `UndoToastSchedule` holds the rules.
///
/// The tab shell (`MainTabView`) shows the toast with its other top
/// banners. A sheet that stays open after a save (the Apple Pay inbox)
/// shows it itself (`undoToastHost()`): the newest such screen is in front,
/// so the toast is never hidden under a sheet and never shown twice.
@Observable @MainActor
final class UndoToastCenter {
    static let shared = UndoToastCenter()

    private(set) var schedule = UndoToastSchedule()
    /// Hosts presented over the shell, newest last.
    private(set) var hosts: [UUID] = []

    var current: UndoToastSchedule.Toast? { schedule.current }
    /// Rows a waiting delete hides — every list filters them out. Stored
    /// apart from `schedule` and written only when it changes: Home and
    /// «Операции» read it, and every toast — shown, then gone 5 s later —
    /// changed `schedule` and ran both screens again (2026-12-01).
    private(set) var hiddenTransactionIds: Set<String> = []

    /// What a toast acts on.
    private struct Payload {
        weak var dataStore: DataStore?
        /// The rows to delete: what was created, or the row the user deleted.
        let transactionIds: [String]
        /// Extra work on «Отменить» (analytics, an Apple Pay payment back
        /// into its inbox).
        let onUndo: (@MainActor () -> Void)?
    }

    @ObservationIgnored private var payloads: [UUID: Payload] = [:]
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?

    /// Seams for tests.
    @ObservationIgnored var isVoiceOverRunning: @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }
    @ObservationIgnored var runsTimer = true

    init(observesBackground: Bool = true) {
        guard observesBackground else { return }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushInBackground() }
        }
    }

    // MARK: - Showing

    /// After a create: «Записано: <label>». `transactionIds` are the new
    /// rows «Отменить» deletes (any leg of a transfer deletes the pair).
    func showSaved(
        label: String,
        transactionIds: [String],
        dataStore: DataStore,
        onUndo: (@MainActor () -> Void)? = nil
    ) {
        let text = String(format: String(localized: "quickEntry.toast.saved"), label)
        show(
            UndoToastSchedule.Toast(kind: .saved(undoable: !transactionIds.isEmpty), text: text),
            payload: Payload(dataStore: dataStore, transactionIds: transactionIds, onUndo: onUndo)
        )
    }

    /// After a create with its own wording («Записано: 3 операции»).
    func showSaved(text: String, transactionIds: [String], dataStore: DataStore, onUndo: (@MainActor () -> Void)? = nil) {
        show(
            UndoToastSchedule.Toast(kind: .saved(undoable: !transactionIds.isEmpty), text: text),
            payload: Payload(dataStore: dataStore, transactionIds: transactionIds, onUndo: onUndo)
        )
    }

    /// After an edit: «Изменения сохранены», nothing to undo.
    func showChangesSaved() {
        show(UndoToastSchedule.Toast(kind: .saved(undoable: false), text: String(localized: "toast.changesSaved")), payload: nil)
    }

    /// A swipe-delete: the row (a transfer's pair, an auto-transfer's
    /// triplet) leaves the lists now; the server delete goes when the toast
    /// does. Call it synchronously from the swipe so the list animates the
    /// row away.
    func delete(_ transaction: Transaction, label: String, dataStore: DataStore) {
        let hidden = UndoToastSchedule.rowsRemoved(
            byDeleting: transaction,
            target: dataStore.deletionTarget(for: transaction),
            in: dataStore.transactions
        )
        let text = String(format: String(localized: "toast.deleted"), label)
        show(
            UndoToastSchedule.Toast(kind: .deleted, text: text, hiddenIds: hidden),
            payload: Payload(dataStore: dataStore, transactionIds: [transaction.id], onUndo: nil)
        )
    }

    private func show(_ toast: UndoToastSchedule.Toast, payload: Payload?) {
        if let payload { payloads[toast.id] = payload }
        perform(schedule.show(toast))
        startTimer(for: toast.id)
    }

    // MARK: - Leaving

    /// «Отменить». Returns the work it started (tests await it).
    @discardableResult
    func undo(_ id: UUID) -> Task<Void, Never>? {
        timer?.cancel()
        return perform(schedule.undo(id))
    }

    /// The toast's time is up (or it was swiped away).
    @discardableResult
    func dismiss(_ id: UUID) -> Task<Void, Never>? {
        perform(schedule.expire(id))
    }

    /// The app went to the background: waiting deletes are sent now.
    @discardableResult
    func flush() -> Task<Void, Never>? {
        perform(schedule.flush())
    }

    /// `flush()` with time granted to finish the requests after the app
    /// left the screen.
    private func flushInBackground() {
        guard !schedule.deletes.isEmpty else { return }
        let backgroundTask = BackgroundTask()
        backgroundTask.begin()
        let work = flush()
        Task { @MainActor in
            await work?.value
            backgroundTask.end()
        }
    }

    /// One `beginBackgroundTask` … `endBackgroundTask` pair.
    @MainActor
    private final class BackgroundTask {
        private var id = UIBackgroundTaskIdentifier.invalid

        func begin() {
            id = UIApplication.shared.beginBackgroundTask(withName: "akifi.undoToast.flush") { [weak self] in
                self?.end()
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    // MARK: - Hosts

    /// A screen over the shell that shows the toast itself appeared.
    func addHost(_ id: UUID) {
        hosts.removeAll { $0 == id }
        hosts.append(id)
    }

    func removeHost(_ id: UUID) {
        hosts.removeAll { $0 == id }
    }

    /// The toast `host` should show — nil unless it is in front. `nil` host
    /// = the tab shell, in front while no other host is.
    func toast(for host: UUID?) -> UndoToastSchedule.Toast? {
        guard let current = schedule.current else { return nil }
        return hosts.last == host ? current : nil
    }

    // MARK: - Effects

    private func startTimer(for id: UUID) {
        timer?.cancel()
        guard runsTimer else { return }
        let duration = UndoToastSchedule.duration(voiceOverRunning: isVoiceOverRunning())
        timer = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            self?.dismiss(id)
        }
    }

    /// Runs `effects`; the returned task finishes when their deletes did.
    @discardableResult
    private func syncHiddenTransactionIds() {
        let hidden = schedule.hiddenTransactionIds
        if hidden != hiddenTransactionIds { hiddenTransactionIds = hidden }
    }

    private func perform(_ effects: [UndoToastSchedule.Effect]) -> Task<Void, Never>? {
        // `schedule` has just changed (the caller's argument).
        syncHiddenTransactionIds()
        var work: [Task<Void, Never>] = []
        for effect in effects {
            switch effect {
            case .forget(let id):
                payloads[id] = nil
            case .revertSave(let id):
                guard let payload = payloads.removeValue(forKey: id) else { continue }
                payload.onUndo?()
                work.append(Task { @MainActor in
                    await Self.delete(payload.transactionIds, in: payload.dataStore)
                })
            case .commitDelete(let id):
                let payload = payloads.removeValue(forKey: id)
                work.append(Task { @MainActor [weak self] in
                    if let payload {
                        await Self.delete(payload.transactionIds, in: payload.dataStore)
                    }
                    self?.schedule.didCommit(id)
                    self?.syncHiddenTransactionIds()
                })
            }
        }
        guard !work.isEmpty else { return nil }
        return Task { @MainActor in
            for task in work { await task.value }
        }
    }

    /// Deletes the live rows through the normal path (online, or the
    /// offline queue — a queued create is cancelled there). A row already
    /// gone is skipped: a transfer's second leg went with the first.
    private static func delete(_ ids: [String], in dataStore: DataStore?) async {
        guard let dataStore else { return }
        for id in ids {
            guard let row = dataStore.transactions.first(where: { $0.id == id }) else { continue }
            await dataStore.deleteTransaction(row)
        }
    }
}

// MARK: - Labels

extension UndoToastSchedule {
    /// Every row a delete of `transaction` takes away — what the lists hide
    /// while it waits. Mirrors `DataStore.deleteTransactionThrowing`: a
    /// manual transfer goes as its pair, an auto-transfer as its triplet
    /// (`target` = `DataStore.deletionTarget(for:)`).
    static func rowsRemoved(byDeleting transaction: Transaction, target: Transaction, in transactions: [Transaction]) -> Set<String> {
        var ids: Set<String> = [transaction.id, target.id]
        if let group = target.manualTransferGroupId {
            for row in transactions where row.isManualTransferLeg(ofGroup: group) { ids.insert(row.id) }
        }
        if let group = target.autoTransferGroupId {
            for row in transactions where row.autoTransferGroupId == group { ids.insert(row.id) }
        }
        return ids
    }

    /// «Кафе 300 ₽»: what the row is called and its amount as shown.
    static func label(title: String, amount: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? amount : "\(title) \(amount)"
    }
}
