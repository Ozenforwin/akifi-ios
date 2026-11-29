import Foundation

/// «Настройки AI». Saves only what the user changes: loading the server's
/// values never writes them back, nothing is editable until they arrived
/// (defaults must not overwrite settings we failed to read), and saves run
/// one after another so the last tap wins. Also the AI-consent row: shows
/// whether the user agreed (R8) and lets them withdraw it.
@Observable @MainActor
final class AISettingsViewModel {
    enum LoadState: Equatable, Sendable {
        case loading, loaded, failed
    }

    private(set) var settings = AIUserSettings.default
    private(set) var loadState: LoadState = .loading
    /// Bumped after each successful save — the view shows «Сохранено».
    private(set) var savedCount = 0
    private(set) var saveError: String?

    /// The server's values arrived at least once this screen.
    private(set) var hasServerValues = false

    /// Edits are allowed only on top of the server's values.
    var isEditable: Bool { loadState == .loaded }
    /// The controls as placeholders: loading with no server values yet —
    /// the defaults would read as the user's settings. A reload keeps the
    /// values on screen; a failure shows its own message.
    var showsSkeleton: Bool {
        AkifiLoadState.showsSkeleton(hasLoaded: loadState != .loading, hasData: hasServerValues)
    }
    var quietHoursEnabled: Bool { settings.quietHoursStart != nil }

    // MARK: - Seams

    @ObservationIgnored var fetch: @Sendable () async throws -> AIUserSettings?
    @ObservationIgnored var upsert: @Sendable (AIUserSettings) async throws -> Void
    /// Local side effects of a saved digest choice (weekly digest cache).
    @ObservationIgnored var afterSave: @MainActor (AIUserSettings) async -> Void

    @ObservationIgnored private var lastSaved = AIUserSettings.default
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var queuedSaves = 0

    init(
        fetch: (@Sendable () async throws -> AIUserSettings?)? = nil,
        upsert: (@Sendable (AIUserSettings) async throws -> Void)? = nil,
        afterSave: (@MainActor (AIUserSettings) async -> Void)? = nil
    ) {
        let repo = AiRepository()
        self.fetch = fetch ?? { try await repo.fetchSettings() }
        self.upsert = upsert ?? { try await repo.upsertSettings($0) }
        self.afterSave = afterSave ?? Self.applyDigestChoice
    }

    // MARK: - Load

    func load() async {
        loadState = .loading
        do {
            // No row yet: the defaults are what the server would use.
            let loaded = try await fetch() ?? .default
            settings = loaded
            lastSaved = loaded
            hasServerValues = true
            loadState = .loaded
        } catch {
            loadState = .failed
        }
    }

    // MARK: - User changes

    func setTone(_ tone: AITone) {
        update { $0.tone = tone }
    }

    func setDigest(_ isOn: Bool) {
        update { $0.digestOptIn = isOn }
    }

    func setQuietHours(_ isOn: Bool) {
        update {
            if isOn {
                $0.quietHoursStart = $0.quietHoursStart ?? 23
                $0.quietHoursEnd = $0.quietHoursEnd ?? 8
            } else {
                $0.quietHoursStart = nil
                $0.quietHoursEnd = nil
            }
        }
    }

    func setQuietHoursStart(_ hour: Int) {
        update { $0.quietHoursStart = hour }
    }

    func setQuietHoursEnd(_ hour: Int) {
        update { $0.quietHoursEnd = hour }
    }

    /// Waits for every queued save (tests).
    func waitForSaves() async {
        await saveChain?.value
    }

    private func update(_ change: (inout AIUserSettings) -> Void) {
        guard isEditable else { return }
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        enqueueSave(next)
    }

    private func enqueueSave(_ snapshot: AIUserSettings) {
        queuedSaves += 1
        let previous = saveChain
        saveChain = Task { [weak self] in
            await previous?.value
            await self?.performSave(snapshot)
        }
    }

    private func performSave(_ snapshot: AIUserSettings) async {
        defer { queuedSaves -= 1 }
        do {
            try await upsert(snapshot)
            lastSaved = snapshot
            saveError = nil
            await afterSave(snapshot)
            savedCount += 1
        } catch {
            saveError = String(localized: "ai.settings.saveFailed")
            // Nothing newer on its way: show what the server really has.
            if queuedSaves == 1 { settings = lastSaved }
        }
    }

    /// N2: toggle OFF = no digest at all; ON with a push channel = the
    /// server's Monday digest only. Either way the local Sunday one goes now
    /// (an opted-in user the server can't reach gets it back at the next
    /// launch).
    private static func applyDigestChoice(_ settings: AIUserSettings) async {
        guard let userId = try? await SupabaseManager.shared.currentUserId() else { return }
        NotificationPreferencesCache.storeDigestOptIn(settings.digestOptIn, userId: userId)
        if !settings.digestOptIn || NotificationManager.serverDeliversSubscriptionReminders(userId: userId) {
            NotificationManager.cancelWeeklyDigest()
        }
    }

    // MARK: - AI consent (R8)

    @ObservationIgnored var consentStore = AIConsentStore()
    @ObservationIgnored var currentUserId: @MainActor () -> String? = {
        SupabaseManager.shared.client.auth.currentUser?.id.uuidString.lowercased()
    }
    private(set) var hasConsent = false
    private(set) var consentDate: Date?

    func refreshConsent() {
        let userId = currentUserId()
        hasConsent = consentStore.hasConsented(userId: userId)
        consentDate = userId.flatMap { consentStore.consentDate(userId: $0) }
    }

    /// The assistant asks again before the next question.
    func revokeConsent() {
        guard let userId = currentUserId() else { return }
        consentStore.revokeConsent(userId: userId)
        refreshConsent()
    }
}
