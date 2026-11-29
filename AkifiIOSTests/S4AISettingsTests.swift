import XCTest
@testable import AkifiIOS

/// UX audit 2026-11-29, stream S4 — «Настройки AI» saves only the user's
/// own changes (opening the screen used to save and show «Сохранено»; a
/// failed load let defaults overwrite the server), and AI consent can be
/// withdrawn.
@MainActor
final class S4AISettingsTests: XCTestCase {

    @MainActor private final class Server {
        var stored: AIUserSettings?
        var fetchError: Error?
        var upsertError: Error?
        private(set) var upserts: [AIUserSettings] = []
        private(set) var afterSaveCalls = 0

        func fetch() throws -> AIUserSettings? {
            if let fetchError { throw fetchError }
            return stored
        }

        func upsert(_ settings: AIUserSettings) throws {
            if let upsertError { throw upsertError }
            upserts.append(settings)
            stored = settings
        }

        func afterSave() { afterSaveCalls += 1 }
    }

    private func model(_ server: Server) -> AISettingsViewModel {
        AISettingsViewModel(
            fetch: { try await server.fetch() },
            upsert: { try await server.upsert($0) },
            afterSave: { _ in server.afterSave() }
        )
    }

    private var serverSettings: AIUserSettings {
        AIUserSettings(tone: .strict, digestOptIn: true, quietHoursStart: 22, quietHoursEnd: 7, timezone: "Europe/Moscow")
    }

    func test_openingTheScreen_savesNothing() async {
        let server = Server()
        server.stored = serverSettings
        let model = model(server)

        await model.load()
        await model.waitForSaves()

        XCTAssertEqual(model.settings, serverSettings)
        XCTAssertTrue(model.quietHoursEnabled)
        XCTAssertTrue(server.upserts.isEmpty, "loading must not write back")
        XCTAssertEqual(model.savedCount, 0, "no «Сохранено» on open")
    }

    func test_noEditsBeforeTheServerValuesArrive() async {
        let server = Server()
        server.stored = serverSettings
        let model = model(server)

        model.setDigest(false)
        model.setTone(.friendly)
        await model.waitForSaves()

        XCTAssertFalse(model.isEditable)
        XCTAssertTrue(server.upserts.isEmpty)
        XCTAssertEqual(model.settings, .default)
    }

    func test_failedLoad_blocksEdits_untilARetryLoads() async {
        let server = Server()
        server.stored = serverSettings
        server.fetchError = URLError(.notConnectedToInternet)
        let model = model(server)

        await model.load()
        XCTAssertEqual(model.loadState, .failed)
        model.setQuietHours(false)
        await model.waitForSaves()
        XCTAssertTrue(server.upserts.isEmpty, "defaults never overwrite what we couldn't read")

        server.fetchError = nil
        await model.load()
        XCTAssertTrue(model.isEditable)
        XCTAssertEqual(model.settings, serverSettings)
    }

    func test_aUserChange_savesTheWholeSettingsOnce() async {
        let server = Server()
        server.stored = serverSettings
        let model = model(server)
        await model.load()

        model.setDigest(false)
        model.setTone(.strict)   // unchanged: no save
        await model.waitForSaves()

        var expected = serverSettings
        expected.digestOptIn = false
        XCTAssertEqual(server.upserts, [expected])
        XCTAssertEqual(model.savedCount, 1)
        XCTAssertEqual(server.afterSaveCalls, 1)
    }

    func test_quietHoursOff_sendsNoHours_andOnRestoresDefaults() async {
        let server = Server()
        server.stored = serverSettings
        let model = model(server)
        await model.load()

        model.setQuietHours(false)
        model.setQuietHours(true)
        await model.waitForSaves()

        XCTAssertEqual(server.upserts.count, 2)
        XCTAssertNil(server.upserts[0].quietHoursStart)
        XCTAssertNil(server.upserts[0].quietHoursEnd)
        XCTAssertEqual(server.upserts[1].quietHoursStart, 23)
        XCTAssertEqual(server.upserts[1].quietHoursEnd, 8)
    }

    func test_failedSave_showsAnError_andTheServerValueAgain() async {
        let server = Server()
        server.stored = serverSettings
        let model = model(server)
        await model.load()
        server.upsertError = URLError(.timedOut)

        model.setTone(.friendly)
        await model.waitForSaves()

        XCTAssertEqual(model.saveError, String(localized: "ai.settings.saveFailed"))
        XCTAssertEqual(model.settings.tone, .strict)
        XCTAssertEqual(model.savedCount, 0)
    }

    // MARK: - Consent

    func test_consent_canBeWithdrawn() throws {
        let suite = "S4AISettingsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AIConsentStore(defaults: defaults)
        let agreed = Date(timeIntervalSince1970: 1_790_000_000)
        store.recordConsent(userId: "user-a", at: agreed)

        let model = model(Server())
        model.consentStore = store
        model.currentUserId = { "user-a" }
        model.refreshConsent()
        XCTAssertTrue(model.hasConsent)
        XCTAssertEqual(model.consentDate, agreed)

        model.revokeConsent()

        XCTAssertFalse(model.hasConsent)
        XCTAssertNil(model.consentDate)
        XCTAssertFalse(store.hasConsented(userId: "user-a"), "the assistant asks again")
    }

    func test_consentStrings_existInEveryLanguage() throws {
        let app = Bundle(for: AppViewModel.self)
        for lang in ["ru", "en", "es"] {
            let bundle = try XCTUnwrap(Bundle(path: try XCTUnwrap(app.path(forResource: lang, ofType: "lproj"))))
            for key in ["ai.consent.revoke", "ai.consent.revoke.title", "ai.consent.revoke.message",
                        "ai.consent.given", "ai.consent.none", "ai.settings.loadFailed", "ai.settings.saveFailed"] {
                let value = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(value, key, "\(lang): \(key)")
            }
        }
    }
}
