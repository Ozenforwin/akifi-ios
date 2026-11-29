import XCTest
@testable import AkifiIOS

/// Skeleton loading states (device feedback 2026-11-29), Settings and the
/// Beta money screens: a screen that loads its values shows placeholders
/// until the first answer — never its defaults as if they were the user's —
/// and nothing can be written over values it hasn't read yet.

// MARK: - Notifications

@MainActor
final class NotificationSettingsSkeletonTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "SkeletonNotif-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    private final class Writes: @unchecked Sendable {
        var events: [String] = []
    }

    private func model(fetchFails: Bool = false, writes: Writes = Writes()) -> NotificationSettingsViewModel {
        let server: NotificationSettings = {
            var row = NotificationSettings.defaults
            row.enabled = false
            return row
        }()
        return NotificationSettingsViewModel(
            remote: .init(
                userId: { "u1" },
                fetch: {
                    if fetchFails { throw URLError(.notConnectedToInternet) }
                    return server
                },
                save: { writes.events.append("save:\($0.enabled)") },
                createIfMissing: { writes.events.append("create:\($0.enabled)") }
            ),
            defaults: defaults,
            debounce: .milliseconds(10)
        )
    }

    func test_beforeTheFirstAnswer_switchesArePlaceholders_thenTheServerValues() async {
        let m = model()
        XCTAssertTrue(m.showsSkeleton, "`.defaults` must not read as the user's settings")

        await m.load()

        XCTAssertFalse(m.showsSkeleton)
        XCTAssertFalse(m.settings.enabled, "the server's row, not the default «on»")
    }

    func test_offlineWithoutCache_isTheErrorState_notAnEndlessSkeleton() async {
        let m = model(fetchFails: true)
        await m.load()

        XCTAssertFalse(m.showsSkeleton)
        XCTAssertTrue(m.showsLoadError)
    }

    func test_offlineWithACachedCopy_showsIt_notASkeleton() async {
        var cached = NotificationSettings.defaults
        cached.weeklyPace = false
        NotificationPreferencesCache.store(cached, userId: "u1", defaults: defaults)
        let m = model(fetchFails: true)

        await m.load()

        XCTAssertFalse(m.showsSkeleton)
        XCTAssertFalse(m.settings.weeklyPace)
    }

    func test_aChangeBeforeTheFirstAnswer_isNotWritten() async {
        let writes = Writes()
        let m = model(writes: writes)

        m.update { $0.enabled = true }
        await m.flush()

        XCTAssertEqual(writes.events, [], "a tap on a placeholder wrote the defaults over the server row")
        XCTAssertEqual(m.settings, .defaults)
    }
}

// MARK: - AI settings

@MainActor
final class AISettingsSkeletonTests: XCTestCase {

    @MainActor private final class Probe {
        weak var model: AISettingsViewModel?
        var failNext = false
        var seenDuringFetch: [Bool] = []

        func fetch() throws -> AIUserSettings? {
            if let model { seenDuringFetch.append(model.showsSkeleton) }
            if failNext {
                failNext = false
                throw URLError(.notConnectedToInternet)
            }
            return AIUserSettings(tone: .strict, digestOptIn: false, quietHoursStart: nil, quietHoursEnd: nil, timezone: "UTC")
        }
    }

    private func model(_ probe: Probe) -> AISettingsViewModel {
        let m = AISettingsViewModel(
            fetch: { try await probe.fetch() },
            upsert: { _ in },
            afterSave: { _ in }
        )
        probe.model = m
        return m
    }

    func test_firstLoad_isASkeleton_aReloadKeepsTheValues() async {
        let probe = Probe()
        let m = model(probe)
        XCTAssertTrue(m.showsSkeleton)

        await m.load()
        XCTAssertFalse(m.showsSkeleton)

        await m.load()
        XCTAssertEqual(probe.seenDuringFetch, [true, false],
                       "a reload over the server's values keeps them on screen")
        XCTAssertFalse(m.showsSkeleton)
    }

    func test_failedLoad_showsTheError_aRetryIsASkeletonAgain() async {
        let probe = Probe()
        probe.failNext = true
        let m = model(probe)

        await m.load()
        XCTAssertEqual(m.loadState, .failed)
        XCTAssertFalse(m.showsSkeleton, "the error message, not an endless skeleton")

        await m.load()
        XCTAssertEqual(probe.seenDuringFetch, [true, true], "nothing real on screen during the retry")
        XCTAssertFalse(m.showsSkeleton)
        XCTAssertEqual(m.settings.tone, .strict)
    }
}

// MARK: - Payment defaults

@MainActor
final class PaymentDefaultsSkeletonTests: XCTestCase {

    func test_hasLoaded_flipsAfterTheFirstAnswer() async {
        let m = PaymentDefaultsViewModel(fetchRows: {
            [UserAccountDefault(userId: "u1", accountId: "shared", defaultSourceId: "card")]
        })
        XCTAssertFalse(m.hasLoaded)

        await m.load()

        XCTAssertTrue(m.hasLoaded)
        XCTAssertEqual(m.defaults, ["shared": "card"])
    }

    func test_aFailedLoad_alsoEndsTheSkeleton() async {
        let m = PaymentDefaultsViewModel(fetchRows: { throw URLError(.notConnectedToInternet) })

        await m.load()

        XCTAssertTrue(m.hasLoaded)
        XCTAssertNotNil(m.errorMessage)
    }

    func test_aPickBeforeTheStoredChoicesAreKnown_isIgnored() async {
        let m = PaymentDefaultsViewModel(fetchRows: { [] })

        await m.setDefault(accountId: "shared", sourceId: "card")

        XCTAssertEqual(m.defaults, [:])
        XCTAssertNil(m.errorMessage)
    }
}

// MARK: - Skill tree

final class SkillTreeAwaitingGoalsTests: XCTestCase {

    private func input(accounts: [Account] = [], goals: [SavingsGoal] = []) -> SkillTreeEngine.Input {
        SkillTreeEngine.Input(
            transactions: [], accounts: accounts, categories: [],
            budgets: [], subscriptions: [], goals: goals,
            currentStreak: 0, hasExportedReport: false
        )
    }

    private let account = Account(id: "a1", userId: "u1", name: "Main", icon: "💳",
                                  color: "#60A5FA", initialBalance: 0, isPrimary: true, currency: "RUB")

    func test_whileGoalsLoad_onlyTheNodesTheyCouldUnlockWait() {
        let awaiting = SkillTreeEngine.nodesAwaitingGoals(input(accounts: [account]))

        XCTAssertEqual(awaiting, [.firstGoal, .savingsMilestone])
        XCTAssertFalse(awaiting.contains(.firstAccount), "known from memory: shown as it is")
    }

    func test_goalNodesBlockedByAnotherPrerequisite_dontWait() {
        // «Первая цель» needs an account first: no goal can change it.
        XCTAssertEqual(SkillTreeEngine.nodesAwaitingGoals(input()), [])
    }

    func test_aNodeAlreadyUnlocked_doesntWait() {
        let goal = SavingsGoal(id: "g1", userId: "u1", name: "Отпуск", icon: "🏖", color: "#4ADE80",
                               targetAmount: 100_00, currentAmount: 10_00)
        let awaiting = SkillTreeEngine.nodesAwaitingGoals(input(accounts: [account], goals: [goal]))

        XCTAssertEqual(awaiting, [.savingsMilestone])
    }
}
