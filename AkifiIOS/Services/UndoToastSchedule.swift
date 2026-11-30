import Foundation

/// The rules of the undo toast, pure — `UndoToastCenter` performs what they
/// decide against the data store; the tests drive them with plain ids.
///
/// One toast at a time: «Записано · Отменить» after something was created,
/// «Удалено · Отменить» after a delete, «Сохранено» after an edit (nothing
/// to take back).
///
/// A delete is deferred, as in Mail: its rows are hidden at once and the
/// server delete goes out only when the toast is gone — its timer ran out,
/// another toast replaced it, or the app went to the background. «Отменить»
/// on a delete only shows the rows again: nothing was sent, nothing is
/// re-created, every id stays. «Отменить» on a create deletes the created
/// rows through the normal delete path.
struct UndoToastSchedule: Equatable, Sendable {

    enum Kind: Equatable, Sendable {
        /// Rows were written. `undoable`: «Отменить» deletes the new rows
        /// (false for an edit — there is nothing to go back to).
        case saved(undoable: Bool)
        /// Rows the user deleted; the delete is sent when the toast goes.
        case deleted
    }

    struct Toast: Identifiable, Equatable, Sendable {
        let id: UUID
        let kind: Kind
        /// «Записано: Кофе 300 ₽» / «Удалено: Кафе 300 ₽».
        let text: String
        /// Rows a deferred delete hides from the lists (empty otherwise).
        let hiddenIds: Set<String>

        init(id: UUID = UUID(), kind: Kind, text: String, hiddenIds: Set<String> = []) {
            self.id = id
            self.kind = kind
            self.text = text
            self.hiddenIds = kind == .deleted ? hiddenIds : []
        }

        var offersUndo: Bool {
            switch kind {
            case .saved(let undoable): undoable
            case .deleted: true
            }
        }
    }

    /// What the center has to do.
    enum Effect: Equatable, Sendable {
        /// Send the deferred delete of toast `id`, then call `didCommit(id)`.
        case commitDelete(UUID)
        /// «Отменить» on a create: delete what toast `id` wrote.
        case revertSave(UUID)
        /// Toast `id` is over and nothing is left to do for it.
        case forget(UUID)
    }

    /// The toast on screen.
    private(set) var current: Toast?
    /// Deferred deletes, oldest first — waiting for their toast to go, or
    /// sent (`sending`) and waiting for the answer. Their rows stay hidden
    /// until the answer: then they are gone, or back when the server said no.
    private(set) var deletes: [Toast] = []
    private(set) var sending: Set<UUID> = []

    /// Rows no list may show right now.
    var hiddenTransactionIds: Set<String> {
        deletes.reduce(into: Set<String>()) { $0.formUnion($1.hiddenIds) }
    }

    /// How long a toast stays: longer with VoiceOver, so there is time to
    /// reach «Отменить».
    static func duration(voiceOverRunning: Bool) -> Duration {
        voiceOverRunning ? .seconds(12) : .seconds(5)
    }

    // MARK: - Events

    /// A new toast. The one it replaces can no longer be undone: a delete
    /// is sent now.
    mutating func show(_ toast: Toast) -> [Effect] {
        let effects = close(current)
        current = toast
        if toast.kind == .deleted { deletes.append(toast) }
        return effects
    }

    /// The timer of toast `id` ran out (or the user swiped it away). A stale
    /// id — the toast was already replaced or undone — changes nothing.
    mutating func expire(_ id: UUID) -> [Effect] {
        guard let toast = current, toast.id == id else { return [] }
        current = nil
        return close(toast)
    }

    /// «Отменить» on toast `id`.
    mutating func undo(_ id: UUID) -> [Effect] {
        guard let toast = current, toast.id == id, toast.offersUndo else { return [] }
        current = nil
        switch toast.kind {
        case .deleted:
            deletes.removeAll { $0.id == id }
            return [.forget(id)]
        case .saved:
            return [.revertSave(id)]
        }
    }

    /// The app is leaving the screen: every waiting delete is sent now (the
    /// process may not come back), and a delete toast closes — there is
    /// nothing left to undo. A create toast stays.
    mutating func flush() -> [Effect] {
        if let toast = current, toast.kind == .deleted { current = nil }
        var effects: [Effect] = []
        for toast in deletes where !sending.contains(toast.id) {
            sending.insert(toast.id)
            effects.append(.commitDelete(toast.id))
        }
        return effects
    }

    /// The delete of toast `id` came back, done or refused: its rows are no
    /// longer hidden.
    mutating func didCommit(_ id: UUID) {
        deletes.removeAll { $0.id == id }
        sending.remove(id)
    }

    private mutating func close(_ toast: Toast?) -> [Effect] {
        guard let toast else { return [] }
        switch toast.kind {
        case .saved:
            return [.forget(toast.id)]
        case .deleted:
            guard deletes.contains(where: { $0.id == toast.id }), !sending.contains(toast.id) else { return [] }
            sending.insert(toast.id)
            return [.commitDelete(toast.id)]
        }
    }
}
