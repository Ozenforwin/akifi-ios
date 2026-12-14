import SwiftUI

/// Where the rows of the reorder list sit — pure, unit-tested.
struct AccountReorderMetrics: Equatable {
    var rowHeight: CGFloat
    var spacing: CGFloat = 8

    /// From the top of one row to the top of the next.
    var stride: CGFloat { rowHeight + spacing }

    func height(count: Int) -> CGFloat {
        count > 0 ? stride * CGFloat(count) - spacing : 0
    }

    func centerY(of index: Int) -> CGFloat { stride * CGFloat(index) + rowHeight / 2 }

    /// The row under a finger at `y`; nil above the first and below the last.
    func row(atY y: CGFloat, count: Int) -> Int? {
        guard y >= 0, y < height(count: count) else { return nil }
        return min(Int(y / stride), count - 1)
    }

    /// The place a row dropped with its centre at `y` takes.
    func place(forCenterY y: CGFloat, count: Int) -> Int {
        guard count > 0, stride > 0 else { return 0 }
        return min(max(Int((y / stride).rounded(.down)), 0), count - 1)
    }

    /// A held row stays with the list: a quarter of it may hang over
    /// either end.
    func clampedCenter(_ y: CGFloat, count: Int) -> CGFloat {
        let margin = rowHeight / 4
        return min(max(y, margin), max(height(count: count) - margin, margin))
    }
}

/// Home's «move the accounts» mode (Vladimir, 2026-12-11: «зажать на счетах
/// и тогда их можно перетягивать, как у Apple виджеты»). Holding an account
/// card opens the mode with that account already in hand: the cards become
/// a list that jiggles, and the same finger drags on without lifting.
///
/// The order is the list's own until `finish()` — nothing is saved while
/// the fingers are still at it.
@Observable @MainActor
final class AccountReorderModel {
    /// The account under the finger.
    struct Held: Equatable {
        let id: String
        /// Centre of its row, from the top of the list.
        var centerY: CGFloat
        /// Finger to row centre, kept while dragging (a row is picked up
        /// where it was touched).
        var grab: CGFloat
        /// Where the finger came down — the other rows move only once it
        /// has left there (`slop`): the hold that opens the mode must not
        /// reorder anything by itself.
        let startY: CGFloat
        var hasMoved = false
    }

    private(set) var isEditing = false
    private(set) var order: [String] = []
    private(set) var held: Held?
    @ObservationIgnored private var initialOrder: [String] = []

    /// How far the finger travels before a held row counts as dragged.
    static let slop: CGFloat = 10

    // MARK: Mode

    /// Opens the mode. `heldId` at `fingerY`: the card that was held, in
    /// hand from the start; nil (the «…» menu, VoiceOver) = nothing held.
    func begin(ids: [String], holding heldId: String? = nil, fingerY: CGFloat = 0) {
        guard !isEditing, ids.count > 1 else { return }
        order = ids
        initialOrder = ids
        held = heldId.flatMap { ids.contains($0) ? Held(id: $0, centerY: fingerY, grab: 0, startY: fingerY) : nil }
        isEditing = true
    }

    /// Closes the mode. Returns the new order, nil when nothing moved.
    func finish() -> [String]? {
        guard isEditing else { return nil }
        held = nil
        isEditing = false
        return order == initialOrder ? nil : order
    }

    /// The accounts changed while the mode is open (a load brought a new
    /// one, one is gone): the arranged ones keep their places.
    func sync(with ids: [String]) {
        guard isEditing else { return }
        func matched(_ list: [String]) -> [String] {
            list.filter(ids.contains) + ids.filter { !list.contains($0) }
        }
        order = matched(order)
        initialOrder = matched(initialOrder)
        if let held, !order.contains(held.id) { self.held = nil }
    }

    // MARK: Dragging

    /// A finger on the list. Returns whether it picked a row up.
    @discardableResult
    func pickUp(atY y: CGFloat, metrics: AccountReorderMetrics) -> Bool {
        guard isEditing, let index = metrics.row(atY: y, count: order.count) else { return false }
        let center = metrics.centerY(of: index)
        held = Held(id: order[index], centerY: center, grab: center - y, startY: y)
        return true
    }

    /// The finger moved. Returns the order it makes when a row has to give
    /// way — the caller animates `order` into it (`arrange`), while the held
    /// row itself follows the finger with no animation.
    func drag(toY y: CGFloat, metrics: AccountReorderMetrics) -> [String]? {
        guard var held else { return nil }
        if abs(y - held.startY) > Self.slop { held.hasMoved = true }
        held.centerY = metrics.clampedCenter(y + held.grab, count: order.count)
        self.held = held
        guard held.hasMoved, let from = order.firstIndex(of: held.id) else { return nil }
        let to = metrics.place(forCenterY: held.centerY, count: order.count)
        return to == from ? nil : AccountOrder.moved(order, from: from, to: to)
    }

    func arrange(_ newOrder: [String]) { order = newOrder }

    /// The finger left: the row settles into its place.
    func drop() { held = nil }

    // MARK: VoiceOver

    /// Moves an account one place up (−1) or down (+1).
    func move(_ id: String, by step: Int) {
        guard let from = order.firstIndex(of: id) else { return }
        let to = from + step
        guard order.indices.contains(to) else { return }
        order = AccountOrder.moved(order, from: from, to: to)
    }
}
