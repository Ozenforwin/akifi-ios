import Observation
import XCTest
@testable import AkifiIOS

/// The undo toast (UX audit 2026-11-29): one «Записано / Удалено ·
/// Отменить» for every save and swipe-delete, deletes deferred Mail-style.
@MainActor
final class UndoToastTests: XCTestCase {

    private typealias Schedule = UndoToastSchedule
    private typealias Toast = UndoToastSchedule.Toast

    private func deleted(_ ids: Set<String>) -> Toast {
        Toast(kind: .deleted, text: "Удалено: Кафе 300 ₽", hiddenIds: ids)
    }

    private func saved(undoable: Bool = true) -> Toast {
        Toast(kind: .saved(undoable: undoable), text: "Записано: Кофе 300 ₽")
    }

    // MARK: - Schedule: deferred delete

    func testDeleteHidesAtOnceAndCommitsOnlyWhenTheToastGoes() {
        var schedule = Schedule()
        let toast = deleted(["tx-1"])
        XCTAssertEqual(schedule.show(toast), [], "nothing is sent while the toast is up")
        XCTAssertEqual(schedule.current, toast)
        XCTAssertEqual(schedule.hiddenTransactionIds, ["tx-1"])

        XCTAssertEqual(schedule.expire(toast.id), [.commitDelete(toast.id)])
        XCTAssertNil(schedule.current)
        XCTAssertEqual(schedule.hiddenTransactionIds, ["tx-1"], "hidden until the server answers")

        schedule.didCommit(toast.id)
        XCTAssertEqual(schedule.hiddenTransactionIds, [], "gone — or back when the server said no")
        XCTAssertTrue(schedule.deletes.isEmpty)
    }

    func testUndoOfADeleteSendsNothingAndShowsTheRowAgain() {
        var schedule = Schedule()
        let toast = deleted(["tx-1", "tx-1-pair"])
        _ = schedule.show(toast)
        XCTAssertEqual(schedule.undo(toast.id), [.forget(toast.id)], "no delete, no re-create: the ids stay")
        XCTAssertNil(schedule.current)
        XCTAssertEqual(schedule.hiddenTransactionIds, [])
        XCTAssertEqual(schedule.expire(toast.id), [], "the timer of an undone toast does nothing")
    }

    func testANewToastCommitsTheDeleteItReplaces() {
        var schedule = Schedule()
        let first = deleted(["tx-1"])
        let second = deleted(["tx-2"])
        _ = schedule.show(first)
        XCTAssertEqual(schedule.show(second), [.commitDelete(first.id)], "its undo is gone: send it now")
        XCTAssertEqual(schedule.current, second)
        XCTAssertEqual(schedule.hiddenTransactionIds, ["tx-1", "tx-2"])
        XCTAssertEqual(schedule.undo(first.id), [], "only the toast on screen can be undone")

        schedule.didCommit(first.id)
        XCTAssertEqual(schedule.hiddenTransactionIds, ["tx-2"])
        XCTAssertEqual(schedule.show(saved()), [.commitDelete(second.id)], "a save toast replaces it the same way")
    }

    func testBackgroundSendsEveryWaitingDeleteOnce() {
        var schedule = Schedule()
        let first = deleted(["tx-1"])
        let second = deleted(["tx-2"])
        _ = schedule.show(first)
        _ = schedule.show(second)   // first is being sent
        XCTAssertEqual(schedule.flush(), [.commitDelete(second.id)], "the one already sent isn't sent twice")
        XCTAssertNil(schedule.current, "nothing left to undo")
        XCTAssertEqual(schedule.flush(), [])
        XCTAssertEqual(schedule.expire(second.id), [])
    }

    func testBackgroundKeepsASaveToast() {
        var schedule = Schedule()
        let toast = saved()
        _ = schedule.show(toast)
        XCTAssertEqual(schedule.flush(), [])
        XCTAssertEqual(schedule.current, toast)
    }

    // MARK: - Schedule: saves

    func testUndoOfASaveRevertsItAndATimeoutForgetsIt() {
        var schedule = Schedule()
        let first = saved()
        _ = schedule.show(first)
        XCTAssertEqual(schedule.hiddenTransactionIds, [], "a save hides nothing")
        XCTAssertEqual(schedule.undo(first.id), [.revertSave(first.id)])
        XCTAssertNil(schedule.current)

        let second = saved()
        _ = schedule.show(second)
        XCTAssertEqual(schedule.expire(UUID()), [], "a stale timer changes nothing")
        XCTAssertEqual(schedule.current, second)
        XCTAssertEqual(schedule.expire(second.id), [.forget(second.id)])
    }

    func testAnEditToastHasNothingToUndo() {
        var schedule = Schedule()
        let toast = saved(undoable: false)
        XCTAssertFalse(toast.offersUndo)
        _ = schedule.show(toast)
        XCTAssertEqual(schedule.undo(toast.id), [])
        XCTAssertEqual(schedule.current, toast)
    }

    func testOnlyADeleteHidesRows() {
        let toast = Toast(kind: .saved(undoable: true), text: "x", hiddenIds: ["tx-1"])
        XCTAssertEqual(toast.hiddenIds, [])
    }

    func testLongerWithVoiceOver() {
        XCTAssertEqual(Schedule.duration(voiceOverRunning: false), .seconds(5))
        XCTAssertEqual(Schedule.duration(voiceOverRunning: true), .seconds(12))
    }

    // MARK: - What a delete hides

    func testATransferDeleteHidesBothLegs() {
        let out = QE.tx("leg-out", nil, amount: 500_00, category: nil, raw: "2026-11-27T10:00:00", transferGroupId: "G1")
        let `in` = QE.tx("leg-in", nil, amount: 500_00, category: nil, account: "acc-cash", type: .income, raw: "2026-11-27T10:00:00", transferGroupId: "g1")
        let other = QE.tx("other", "кофе", amount: 300_00, category: "cat-cafe", raw: "2026-11-27T11:00:00")
        let hidden = Schedule.rowsRemoved(byDeleting: out, target: out, in: [out, `in`, other])
        XCTAssertEqual(hidden, ["leg-out", "leg-in"], "group ids compare case-insensitively, like the delete")
    }

    func testAnAutoTransferDeleteHidesTheTriplet() {
        var expense = QE.tx("exp", "ужин", amount: 1_000_00, category: "cat-cafe", raw: "2026-11-27T20:00:00")
        expense.autoTransferGroupId = "A1"
        var legOut = QE.tx("out", nil, amount: 1_000_00, category: nil, account: "acc-cash", raw: "2026-11-27T20:00:00", transferGroupId: "T1")
        legOut.autoTransferGroupId = "A1"
        var legIn = QE.tx("in", nil, amount: 1_000_00, category: nil, type: .income, raw: "2026-11-27T20:00:00", transferGroupId: "T1")
        legIn.autoTransferGroupId = "A1"
        let hidden = Schedule.rowsRemoved(byDeleting: legOut, target: expense, in: [expense, legOut, legIn])
        XCTAssertEqual(hidden, ["exp", "out", "in"])
    }

    func testLabel() {
        XCTAssertEqual(Schedule.label(title: "Кафе", amount: "300 ₽"), "Кафе 300 ₽")
        XCTAssertEqual(Schedule.label(title: "  ", amount: "300 ₽"), "300 ₽")
    }

    // MARK: - Center against a data store (offline: the queue shows what was sent)

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UTT-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func store(_ rows: [Transaction]) -> DataStore {
        let store = DataStore(cache: PersistenceManager(directory: tempDir()))
        store.isConnectedProvider = { false }
        store.allAccounts = [QE.card, QE.cash]
        store.transactions = rows
        store.rebuildCaches()
        return store
    }

    private func center() -> UndoToastCenter {
        let center = UndoToastCenter(observesBackground: false)
        center.runsTimer = false
        return center
    }

    private let coffee = QE.tx("tx-coffee", "кофе", amount: 300_00, category: "cat-cafe", raw: "2026-11-27T09:00:00")

    func testSwipeDeleteWaitsForTheToastThenDeletes() async throws {
        let store = store([coffee])
        let center = center()
        center.delete(coffee, label: "кофе 300 ₽", dataStore: store)
        let toast = try XCTUnwrap(center.current)
        XCTAssertEqual(toast.kind, .deleted)
        XCTAssertTrue(center.hiddenTransactionIds.contains(coffee.id), "the list drops it at once")
        XCTAssertTrue(store.transactions.contains { $0.id == coffee.id }, "not deleted yet")
        XCTAssertFalse(store.offlineQueue.hasPending, "nothing sent yet")

        await center.dismiss(toast.id)?.value
        XCTAssertFalse(store.transactions.contains { $0.id == coffee.id })
        XCTAssertTrue(store.offlineQueue.hasPending, "the delete went out (queued offline)")
        XCTAssertTrue(center.hiddenTransactionIds.isEmpty)
    }

    func testUndoKeepsTheRowAndSendsNothing() async throws {
        let store = store([coffee])
        let center = center()
        center.delete(coffee, label: "кофе 300 ₽", dataStore: store)
        let toast = try XCTUnwrap(center.current)
        await center.undo(toast.id)?.value
        XCTAssertNil(center.current)
        XCTAssertTrue(center.hiddenTransactionIds.isEmpty)
        XCTAssertTrue(store.transactions.contains { $0.id == coffee.id }, "same row, same id")
        XCTAssertFalse(store.offlineQueue.hasPending)
    }

    func testBackgroundFlushSendsTheDelete() async throws {
        let store = store([coffee])
        let center = center()
        center.delete(coffee, label: "кофе 300 ₽", dataStore: store)
        await center.flush()?.value
        XCTAssertNil(center.current)
        XCTAssertFalse(store.transactions.contains { $0.id == coffee.id })
    }

    func testUndoOfASaveDeletesTheNewRowsAndRunsItsExtraStep() async throws {
        let out = QE.tx("leg-out", nil, amount: 500_00, category: nil, raw: "2026-11-27T10:00:00", transferGroupId: "G1")
        let `in` = QE.tx("leg-in", nil, amount: 500_00, category: nil, account: "acc-cash", type: .income, raw: "2026-11-27T10:00:00", transferGroupId: "G1")
        let store = store([out, `in`, coffee])
        let center = center()
        var restored = 0
        center.showSaved(label: "Тинькофф → Кошелёк 500 ₽", transactionIds: [out.id, `in`.id], dataStore: store, onUndo: { restored += 1 })
        let toast = try XCTUnwrap(center.current)
        XCTAssertTrue(toast.offersUndo)
        XCTAssertEqual(toast.text, String(format: String(localized: "quickEntry.toast.saved"), "Тинькофф → Кошелёк 500 ₽"))

        await center.undo(toast.id)?.value
        XCTAssertEqual(restored, 1)
        XCTAssertEqual(store.transactions.map(\.id), [coffee.id], "both legs went with one delete")
    }

    /// Home and «Операции» read the hidden rows: a toast that hides
    /// nothing must not wake them — neither when it shows nor when it goes.
    func testOnlyAChangeOfHiddenRowsWakesTheLists() async throws {
        let store = store([coffee])
        let center = center()
        let woken = WokenFlag()
        withObservationTracking { _ = center.hiddenTransactionIds } onChange: { woken.value = true }
        center.showChangesSaved()
        await center.dismiss(try XCTUnwrap(center.current).id)?.value
        XCTAssertFalse(woken.value, "a save toast, shown and gone")

        center.delete(coffee, label: "кофе 300 ₽", dataStore: store)
        XCTAssertTrue(woken.value, "a delete hides its row")
    }

    func testChangesSavedOffersNoUndo() throws {
        let center = center()
        center.showChangesSaved()
        let toast = try XCTUnwrap(center.current)
        XCTAssertFalse(toast.offersUndo)
        XCTAssertEqual(toast.text, String(localized: "toast.changesSaved"))
    }

    func testTheFrontHostShowsTheToast() throws {
        let center = center()
        center.showChangesSaved()
        XCTAssertNotNil(center.toast(for: nil), "the tab shell, with nothing over it")
        let sheet = UUID()
        center.addHost(sheet)
        XCTAssertNil(center.toast(for: nil), "never twice, never under a sheet")
        XCTAssertNotNil(center.toast(for: sheet))
        center.removeHost(sheet)
        XCTAssertNotNil(center.toast(for: nil))
    }
}

/// Set from an observation callback (`@Sendable`), read after it.
private final class WokenFlag: @unchecked Sendable {
    var value = false
}
