import SwiftUI
import UserNotifications

/// What iOS allows, as the screen shows it (UX audit 2026-11-29: the
/// switches said «on» while iOS delivered nothing).
enum NotificationPermission: Equatable {
    /// Alerts can arrive (authorized, provisional, ephemeral).
    case allowed
    /// Turned off in the iOS Settings: in-app switches can't help.
    case denied
    /// Never asked: one tap asks.
    case notAsked

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .denied: self = .denied
        case .notDetermined: self = .notAsked
        default: self = .allowed
        }
    }
}

/// The screen's state (N5): the server row first, written back only when the
/// user changes something, debounced, and kept per user — never per device.
@Observable @MainActor
final class NotificationSettingsViewModel {
    private(set) var settings: NotificationSettings = .defaults
    /// The server answered (with a row or with "none yet").
    private(set) var isLoaded = false
    /// Something to show before the server answers: this user's last known
    /// settings on this device.
    private(set) var hasLocalValue = false
    /// The last load got no answer (offline, no session). With nothing
    /// cached the screen offers «Повторить» instead of a spinner forever.
    private(set) var loadFailed = false

    /// Nothing to show and nothing coming: the error state.
    var showsLoadError: Bool { loadFailed && !isLoaded && !hasLocalValue }

    /// The switches as placeholders: no server answer, nothing cached, no
    /// failure yet — `.defaults` would read as the user's settings.
    var showsSkeleton: Bool {
        AkifiLoadState.showsSkeleton(hasLoaded: isLoaded || loadFailed, hasData: hasLocalValue)
    }

    /// The budget-warning slider moves freely (no `step:`, liquid-glass.md
    /// §9); the value lands on the nearest 5 within 50…100.
    nonisolated static func snappedWarningPercent(_ value: Double) -> Int {
        let snapped = Int((value / 5).rounded()) * 5
        return min(max(snapped, 50), 100)
    }

    struct Remote {
        var userId: @MainActor () async -> String?
        var fetch: @MainActor () async throws -> NotificationSettings?
        var save: @MainActor (NotificationSettings) async throws -> Void
        var createIfMissing: @MainActor (NotificationSettings) async throws -> Void

        static var live: Remote {
            Remote(
                userId: { try? await SupabaseManager.shared.currentUserId() },
                fetch: { try await NotificationRepository().fetchSettings() },
                save: { try await NotificationRepository().saveSettings($0) },
                createIfMissing: { try await NotificationRepository().createSettingsIfMissing($0) }
            )
        }
    }

    @ObservationIgnored private let remote: Remote
    @ObservationIgnored private let defaults: UserDefaults
    /// Slider drags and quick toggles collapse into one write of the final
    /// value (80 → 50 used to send six unordered upserts).
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var userId: String?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?

    init(remote: Remote = .live, defaults: UserDefaults = .standard, debounce: Duration = .milliseconds(600)) {
        self.remote = remote
        self.defaults = defaults
        self.debounce = debounce
    }

    /// Opening the screen reads; it never writes the device's idea of the
    /// settings over the server's.
    func load() async {
        loadFailed = false
        guard let uid = await remote.userId() else {
            loadFailed = true
            return
        }
        userId = uid
        if !isLoaded, let cached = NotificationPreferencesCache.settings(userId: uid, defaults: defaults) {
            settings = cached
            hasLocalValue = true
        }
        do {
            if let row = try await remote.fetch() {
                // A change the user made while the fetch ran wins.
                if pendingSave == nil { settings = row }
            } else if pendingSave == nil {
                // No row yet: the server sends nothing to users without
                // one, so store the defaults the screen shows — insert-only.
                settings = .defaults
                try? await remote.createIfMissing(.defaults)
            }
            isLoaded = true
            NotificationPreferencesCache.store(settings, userId: uid, defaults: defaults)
        } catch {
            // Offline: show the last known value, write nothing.
            loadFailed = true
            AppLogger.notifications.info("Notification settings fetch failed: \(error.localizedDescription)")
        }
    }

    /// A user change: shown and cached at once, saved after the debounce.
    func update(_ change: (inout NotificationSettings) -> Void) {
        // Nothing to change yet: a write now would put `.defaults` over
        // the server's row.
        guard isLoaded || hasLocalValue else { return }
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        if let userId { NotificationPreferencesCache.store(next, userId: userId, defaults: defaults) }
        if !next.enabled { NotificationManager.cancelWeeklyDigest() }
        scheduleSave()
    }

    /// Waits for the pending write (tests, leaving the screen).
    func flush() async {
        if let pendingSave {
            pendingSave.cancel()
            self.pendingSave = nil
            enqueueSave()
        }
        await saveChain?.value
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let debounce = self.debounce
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let self else { return }
            self.pendingSave = nil
            self.enqueueSave()
        }
    }

    /// Writes run one after another, each with the value current when it
    /// starts — never out of order.
    private func enqueueSave() {
        let previous = saveChain
        saveChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await self.remote.save(self.settings)
            } catch {
                AppLogger.notifications.info("Notification settings save failed: \(error.localizedDescription)")
            }
        }
    }

    func binding<T>(_ keyPath: WritableKeyPath<NotificationSettings, T>) -> Binding<T> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in self.update { $0[keyPath: keyPath] = value } }
        )
    }
}

struct NotificationSettingsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var model = NotificationSettingsViewModel()
    /// nil until iOS has answered.
    @State private var permission: NotificationPermission?
    @AppStorage("subscriptionsAutoMatchEnabled") private var subscriptionsAutoMatch = true

    /// «Крупные траты» thresholds, in the base currency (the server compares
    /// each expense converted into `profiles.default_currency`); 0 = «Авто».
    static let thresholdValues = [0, 5_000, 10_000, 20_000]

    static func thresholdLabel(_ value: Int, formatAmount: (Int) -> String) -> String {
        value == 0 ? String(localized: "notifications.threshold.auto") : formatAmount(value)
    }

    var body: some View {
        let settings = model.settings
        let hasValues = model.isLoaded || model.hasLocalValue
        let skeleton = model.showsSkeleton
        Form {
            switch permission {
            case .denied: systemOffSection
            case .notAsked: askSection
            case .allowed, nil: EmptyView()
            }

            if model.showsLoadError {
                loadErrorSection
            }

            // The in-app switches: inactive while iOS blocks every alert or
            // while there is nothing loaded to change; placeholders until
            // the first answer (not the defaults as if they were the user's;
            // the headers stay).
            Group {
                Section {
                    Toggle(String(localized: "notifications.enabled"), isOn: model.binding(\.enabled))
                        .akifiSkeleton(skeleton)
                } footer: {
                    Text(String(localized: "notifications.enabledFooter"))
                }

                if settings.enabled {
                    Section(String(localized: "notifications.budgets")) {
                        Toggle(String(localized: "notifications.budgetWarnings"), isOn: model.binding(\.budgetWarnings))
                            .akifiSkeleton(skeleton)
                        if settings.budgetWarnings {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(localized: "notifications.thresholdLabel") + " \(settings.budgetWarningPercent)%")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                Slider(
                                    value: Binding(
                                        get: { Double(model.settings.budgetWarningPercent) },
                                        set: { value in
                                            let percent = NotificationSettingsViewModel.snappedWarningPercent(value)
                                            model.update { $0.budgetWarningPercent = percent }
                                        }
                                    ),
                                    in: 50...100
                                )
                                .tint(Color.warning)
                                .accessibilityValue(Text(verbatim: "\(settings.budgetWarningPercent)%"))
                            }
                            .akifiSkeleton(skeleton)
                        }
                        Toggle(String(localized: "notifications.weeklyPace"), isOn: model.binding(\.weeklyPace))
                            .akifiSkeleton(skeleton)
                    }

                    Section(String(localized: "notifications.expenses")) {
                        Toggle(String(localized: "notifications.largeExpenses"), isOn: model.binding(\.largeExpenses))
                            .akifiSkeleton(skeleton)
                        if settings.largeExpenses {
                            Picker(String(localized: "notifications.largeThreshold"), selection: model.binding(\.largeExpenseThreshold).withHaptic()) {
                                ForEach(Self.thresholdValues, id: \.self) { value in
                                    Text(Self.thresholdLabel(value, formatAmount: formatThreshold)).tag(value)
                                }
                            }
                            .pickerStyle(.segmented)
                            .akifiSkeleton(skeleton)

                            if settings.largeExpenseThreshold == 0 {
                                Text(String(localized: "notifications.autoThresholdDesc"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Toggle(String(localized: "notifications.inactivity"), isOn: model.binding(\.inactivity))
                            .akifiSkeleton(skeleton)
                    }

                    Section(String(localized: "notifications.savings")) {
                        Toggle(String(localized: "notifications.savingsMilestones"), isOn: model.binding(\.savingsMilestones))
                            .akifiSkeleton(skeleton)
                    }
                }
            }
            .disabled(permission == .denied || !hasValues)

            // Not a notification: a device switch that is always there.
            Section {
                Toggle(String(localized: "subscriptions.autoMatch.setting"), isOn: $subscriptionsAutoMatch)
            } header: {
                Text(String(localized: "subscriptions.title"))
            } footer: {
                Text(String(localized: "subscriptions.autoMatch.settingFooter"))
            }
        }
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "settings.notifications"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await refreshPermission()
            await model.load()
        }
        // Back from the iOS Settings: the switch there may have changed.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshPermission() } }
        }
        .onDisappear {
            let model = self.model
            Task { await model.flush() }
        }
    }

    // MARK: - System permission

    private var systemOffSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(String(localized: "notifications.system.off.title"))
                        .font(.headline)
                } icon: {
                    Image(systemName: "bell.slash.fill")
                        .foregroundStyle(Color.warning)
                }
                Text(String(localized: "notifications.system.off.body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            Button(String(localized: "notifications.system.openSettings")) {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            }
        }
    }

    private var askSection: some View {
        Section {
            Button(String(localized: "notifications.system.ask.button")) {
                Task {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
                    await refreshPermission()
                }
            }
        } footer: {
            Text(String(localized: "notifications.system.ask.footer"))
        }
    }

    private var loadErrorSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(String(localized: "notifications.loadError.title"))
                        .font(.headline)
                } icon: {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                }
                Text(String(localized: "notifications.loadError.body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            Button(String(localized: "sync.error.retry")) {
                Task { await model.load() }
            }
        }
    }

    private func refreshPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        permission = NotificationPermission(settings.authorizationStatus)
    }

    private func formatThreshold(_ value: Int) -> String {
        appViewModel.currencyManager.formatInCurrency(
            Decimal(value),
            currency: appViewModel.currencyManager.dataCurrency,
            wholeUnits: true
        )
    }
}
