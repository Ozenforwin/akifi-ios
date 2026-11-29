import Foundation

/// Settings → «Виджеты» (2026-11-29). Per device, in the App Group defaults
/// (the widget extension can read them too). The app applies them when it
/// writes the snapshot — the widgets read the result from there.
struct WidgetSettings: Codable, Equatable, Sendable {
    /// «Норма на день».
    enum NormSource: Codable, Equatable, Sendable {
        /// An overall monthly budget if there is one, else «обычно в день»
        /// (the average daily expense of the last 90 days).
        case auto
        /// One active budget's safe-to-spend per day.
        case budget(id: String)
        /// A monthly amount (minor units ×100) in `currency`, spread over
        /// the days left of the month.
        case custom(amount: Int64, currency: String)
    }

    var norm: NormSource = .auto
    /// Accounts for «Авто»'s average and «Своя сумма»; nil = every account.
    var accountIds: [String]? = nil
    /// The widgets' currency; nil = the base currency.
    var currency: String? = nil
    /// Amounts on the Lock Screen are redacted while the iPhone is locked.
    var hideAmountsOnLockScreen = true

    static let storageKey = "widgetSettings.v1"

    /// The App Group defaults; the standard ones when the group is missing
    /// (a simulator without provisioning) so the setting still sticks.
    static var defaults: UserDefaults {
        UserDefaults(suiteName: SharedSnapshotStore.appGroupID) ?? .standard
    }

    static func load(from defaults: UserDefaults = WidgetSettings.defaults) -> WidgetSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(WidgetSettings.self, from: data) else {
            return WidgetSettings()
        }
        return settings
    }

    func save(to defaults: UserDefaults = WidgetSettings.defaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// The accounts filter as a set (nil = all).
    var accountFilter: Set<String>? { accountIds.map(Set.init) }
}
