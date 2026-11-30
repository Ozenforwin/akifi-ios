import XCTest
@testable import AkifiIOS

/// Skeleton loading states, stream A (device feedback 2026-11-29: «пока идёт
/// прогрузка, человек видит старые данные»): the data-store tabs on a cold
/// start, the budget / subscription segments, the invite confirmation, the
/// «Долги» store and the Journal feed. A skeleton shows only on the first
/// load with nothing real to show; a refresh keeps what is on screen; a
/// failure ends the skeleton.
@MainActor
final class SkeletonLoadingStreamATests: XCTestCase {
    private let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("SkeletonA-\(UUID().uuidString)")

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - Data-store tabs (Операции, Аналитика, Отчёты)

    func test_firstLoad_nothingInMemory_isASkeleton() {
        XCTAssertTrue(DataStoreFirstLoad.showsSkeleton(isInitialLoadComplete: false, hasAccounts: false, hasTransactions: false))
    }

    func test_firstLoad_cachedDataWins() {
        XCTAssertFalse(DataStoreFirstLoad.showsSkeleton(isInitialLoadComplete: false, hasAccounts: true, hasTransactions: false))
        XCTAssertFalse(DataStoreFirstLoad.showsSkeleton(isInitialLoadComplete: false, hasAccounts: false, hasTransactions: true))
    }

    func test_firstLoad_done_emptyIsTheRealEmptyState() {
        XCTAssertFalse(DataStoreFirstLoad.showsSkeleton(isInitialLoadComplete: true, hasAccounts: false, hasTransactions: false))
    }

    func test_firstLoad_sameRuleAsHome() {
        for complete in [false, true] {
            for accounts in [false, true] {
                for transactions in [false, true] {
                    XCTAssertEqual(
                        DataStoreFirstLoad.showsSkeleton(isInitialLoadComplete: complete, hasAccounts: accounts, hasTransactions: transactions),
                        HomeFirstRun.showsSkeleton(HomeFirstRun.Input(
                            hasAccounts: accounts, hasTransactions: transactions, isFirstLoadRunning: !complete
                        ))
                    )
                }
            }
        }
    }

    func test_appViewModel_skeletonUntilDataOrTheFirstLoad() {
        let app = AppViewModel(dataStore: DataStore(cache: PersistenceManager(directory: tempDir)))
        XCTAssertTrue(app.showsFirstLoadSkeleton, "cold start, nothing in memory")
        XCTAssertTrue(app.isWaitingForFirstAnswer)

        app.dataStore.allAccounts = [Account(id: "acc", userId: "u", name: "Карта", icon: "💳", color: "#60A5FA", initialBalance: 0)]
        app.dataStore.rebuildCaches()
        XCTAssertFalse(app.showsFirstLoadSkeleton, "an account in memory is real data")

        app.dataStore.allAccounts = []
        app.dataStore.rebuildCaches()
        app.markInitialLoadCompleteForHarness()
        XCTAssertFalse(app.showsFirstLoadSkeleton, "loaded and empty: the empty state")
        XCTAssertFalse(app.isWaitingForFirstAnswer)
    }

    // MARK: - Budgets / subscriptions segments

    func test_segment_waitsForTheFirstAnswer() {
        XCTAssertTrue(DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: false, isRefreshing: false, serverConfirmed: false),
                      "before loadAll even starts")
        XCTAssertTrue(DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: true, isRefreshing: true, serverConfirmed: false),
                      "the refresh behind the disk cache")
    }

    func test_segment_laterRefreshKeepsTheEmptyState() {
        XCTAssertFalse(DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: true, isRefreshing: true, serverConfirmed: true),
                       "a pull after the server answered once")
    }

    func test_segment_offlineEndsTheWait() {
        XCTAssertFalse(DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: true, isRefreshing: false, serverConfirmed: false))
    }

    func test_budgets_coldStart_isLoadingNotDemoOrEmpty() {
        let waiting = DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: false, isRefreshing: false, serverConfirmed: false)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: false, isLoading: waiting), .loading)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: true, isLoading: waiting), .loading)

        let pulled = DataStoreFirstLoad.isWaitingForFirstAnswer(isInitialLoadComplete: true, isRefreshing: true, serverConfirmed: true)
        XCTAssertEqual(BudgetOverview.content(hasItems: false, hasTransactions: true, isLoading: pulled), .empty)
        XCTAssertEqual(BudgetOverview.content(hasItems: true, hasTransactions: true, isLoading: waiting), .list, "real items always win")
    }

    // MARK: - Invite confirmation

    func test_invite_waitsForThePreviewOfTheCodeOnScreen() {
        let code = "0123456789abcdef"
        XCTAssertTrue(AcceptInviteView.isPreviewPending(isConfirming: true, loadedFor: nil, code: code),
                      "first frame: no preview yet, «Вступить» off")
        XCTAssertFalse(AcceptInviteView.isPreviewPending(isConfirming: true, loadedFor: code, code: code))
        XCTAssertTrue(AcceptInviteView.isPreviewPending(isConfirming: true, loadedFor: "fedcba9876543210", code: code),
                      "a preview of another code doesn't count")
        XCTAssertFalse(AcceptInviteView.isPreviewPending(isConfirming: false, loadedFor: nil, code: code),
                       "typing a code: nothing to wait for")
    }

    func test_invite_skeletonHasEveryLine_andNoWarning() {
        for kind in [AcceptInviteView.InviteKind.account, .budget] {
            let disclosure = InviteDisclosure.make(linkKind: kind, preview: .skeleton(kind: kind))
            XCTAssertNotNil(disclosure.inviterLine)
            XCTAssertNotNil(disclosure.targetLine)
            XCTAssertNotNil(disclosure.roleLine)
            XCTAssertNil(disclosure.warning, "the skeleton doesn't pretend the sender is unknown")
            XCTAssertFalse(disclosure.shares.isEmpty)
        }
    }

    // MARK: - «Долги»

    private func makeDebts(fails: Bool) -> DebtsStore {
        let debts = DebtsStore()
        let empty = DebtsSummary(version: 1, today: nil, debts: [], totals: [])
        debts.remote = DebtsStore.Remote(
            fetchSummary: {
                if fails { throw URLError(.notConnectedToInternet) }
                return empty
            },
            create: { $0.p_account_id },
            updateDetails: { _, _ in },
            rename: { _, _ in },
            setClosed: { _, _ in },
            delete: { _ in },
            currentUserId: { "me" }
        )
        debts.reminders = DebtReminderScheduler(pendingIdentifiers: { [] }, schedule: { _ in }, cancel: { _ in })
        return debts
    }

    func test_debts_hasLoadedAfterTheFirstRefresh_evenOffline() async {
        let store = DataStore(cache: PersistenceManager(directory: tempDir))
        let debts = makeDebts(fails: true)
        XCTAssertFalse(debts.hasLoaded)
        await debts.refresh(dataStore: store)
        XCTAssertTrue(debts.hasLoaded, "a failure ends the skeleton")
        XCTAssertTrue(debts.isOffline)

        debts.reset()
        XCTAssertFalse(debts.hasLoaded, "sign-out: the next user starts over")
    }

    func test_debts_hasLoadedAfterASuccessfulRefresh() async {
        let store = DataStore(cache: PersistenceManager(directory: tempDir))
        let debts = makeDebts(fails: false)
        await debts.refresh(dataStore: store)
        XCTAssertTrue(debts.hasLoaded)
        XCTAssertFalse(debts.isOffline)
        XCTAssertTrue(AkifiLoadState.showsSkeleton(hasLoaded: false, hasData: false))
        XCTAssertFalse(AkifiLoadState.showsSkeleton(hasLoaded: debts.hasLoaded, hasData: false), "loaded and empty: «Нет долгов»")
    }

    func test_debts_skeletonEntries_haveDistinctIds() {
        let ids = DebtsStore.skeletonEntries.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(DebtsStore.skeletonEntries.allSatisfy(\.isOpen))
    }

    // MARK: - Journal

    func test_journal_hasLoadedAfterAFailedFirstLoad() async {
        let journal = JournalViewModel()
        journal.fetchPage = { _, _ in throw URLError(.notConnectedToInternet) }
        journal.fetchAllTags = { [] }
        XCTAssertFalse(journal.hasLoaded)
        await journal.loadInitial()
        XCTAssertTrue(journal.hasLoaded, "a failure ends the skeleton")
        XCTAssertFalse(journal.hasLoadedOnce, "hasLoadedOnce stays success-only")
        XCTAssertNotNil(journal.error)
    }

    func test_journal_hasLoadedAfterASuccessfulLoad_resetStartsOver() async {
        let journal = JournalViewModel()
        journal.fetchPage = { _, _ in [FinancialNote(id: "n1", userId: "u", content: "Кофе")] }
        journal.fetchAllTags = { [] }
        await journal.loadInitial()
        XCTAssertTrue(journal.hasLoaded)
        XCTAssertFalse(AkifiLoadState.showsSkeleton(hasLoaded: journal.hasLoaded, hasData: !journal.notes.isEmpty))

        journal.reset()
        XCTAssertFalse(journal.hasLoaded)
        XCTAssertTrue(AkifiLoadState.showsSkeleton(hasLoaded: journal.hasLoaded, hasData: !journal.notes.isEmpty))
    }

    func test_journal_skeletonNotes_haveDistinctIds() {
        let ids = JournalViewModel.skeletonNotes.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    // MARK: - Subscription payment history

    func test_subscriptionPayments_skeletonRowsBelongToTheSubscription() {
        let sub = DemoData.subscriptions[0]
        let rows = SubscriptionsViewModel.skeletonPayments(for: sub)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.subscriptionId == sub.id })
    }
}
