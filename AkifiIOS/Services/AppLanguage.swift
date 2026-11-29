import Foundation
import Observation

// The app's language, switched without a restart (1.6.1, Vladimir: «почему
// язык только через перезагрузку меняется»).
//
// iOS picks an app's language once, at launch: every `String(localized:)`
// and `Text("key")` reads the main bundle's strings for that language. So:
//   1. `String(localized:)` — how every string in the app is read — is the
//      app's own initializer below, which reads the chosen language's
//      `.lproj` (public API only; the system's lookup can't be redirected
//      without private methods). `Bundle.main` also becomes a
//      `LanguageBundle` for the older `NSLocalizedString` path;
//   2. the display date formatters (`AppDateFormatters.display`) follow
//      `AppLanguage.locale`;
//   3. the root view is rebuilt (`.id(AppLanguageState.code)`), so every
//      screen asks for its strings again.
// `AppleLanguages` is still written, so the next launch — and everything
// the system renders for the app — starts in the same language.
//
// Not covered: widgets and the Shortcuts actions are drawn by other
// processes in the SYSTEM language, as before.

enum AppLanguage {
    static let storageKey = "appLanguage"
    static let system = "system"
    static let supported = ["ru", "en", "es"]

    /// The `.lproj` the strings come from; nil = what the app launched in.
    nonisolated(unsafe) private(set) static var overrideBundle: Bundle?
    /// The language in effect («ru», «en», «es»).
    nonisolated(unsafe) private(set) static var code: String = launchCode

    /// The language iOS started the app in.
    static let launchCode: String = Bundle.main.preferredLocalizations.first.flatMap(base) ?? "ru"

    /// «en-GB» → «en», only when supported.
    static func base(_ identifier: String) -> String? {
        let code = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() }
        return code.flatMap { supported.contains($0) ? $0 : nil }
    }

    /// The language a setting means: itself, or — «system» — the first of
    /// the phone's preferred languages the app has, else Russian (the
    /// source language).
    static func resolvedCode(setting: String?, preferred: [String]) -> String {
        if let setting, let code = base(setting) { return code }
        return preferred.lazy.compactMap(base).first ?? "ru"
    }

    /// Dates and month names in the app's language, the rest (region,
    /// calendar, 24-hour clock) as the phone has it.
    static var locale: Locale {
        var components = Locale.Components(locale: .autoupdatingCurrent)
        components.languageComponents = Locale.Language.Components(identifier: code)
        return Locale(components: components)
    }

    /// Installs the switchable bundle and applies the saved setting. Once,
    /// before any string is read.
    static func bootstrap(defaults: UserDefaults = .standard) {
        object_setClass(Bundle.main, LanguageBundle.self)
        apply(setting: defaults.string(forKey: storageKey), defaults: defaults, persist: false)
    }

    /// Switches the language now. `persist` also records it for the next
    /// launch (`AppleLanguages`).
    static func apply(setting: String?, defaults: UserDefaults = .standard, persist: Bool = true) {
        let isSystem = setting == nil || setting == system || base(setting ?? "") == nil
        if persist {
            if isSystem {
                defaults.removeObject(forKey: "AppleLanguages")
            } else if let setting {
                defaults.set([setting], forKey: "AppleLanguages")
            }
        }
        // With the override gone, `AppleLanguages` reads the phone's list.
        let preferred = isSystem
            ? (persist ? (defaults.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages) : [launchCode])
            : []
        let newCode = resolvedCode(setting: isSystem ? nil : setting, preferred: preferred)
        code = newCode
        overrideBundle = newCode == launchCode ? nil : bundle(for: newCode)
        AppDateFormatters.languageDidChange()
    }

    static func bundle(for code: String) -> Bundle? {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }
}

/// `Bundle.main` after `AppLanguage.bootstrap()`: strings from the chosen
/// language's `.lproj`, everything else untouched.
final class LanguageBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let bundle = AppLanguage.overrideBundle {
            return bundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// What the root view watches: a new `code` rebuilds every screen.
@Observable @MainActor
final class AppLanguageState {
    static let shared = AppLanguageState()
    private(set) var code = AppLanguage.code

    /// The user picked `setting` («system», «ru», «en», «es»).
    func select(_ setting: String) {
        AppLanguage.apply(setting: setting)
        code = AppLanguage.code
    }
}

extension String {
    /// Every `String(localized: "key")` in the app resolves here (a
    /// one-argument initializer wins over Foundation's, whose other
    /// parameters are defaulted): the same lookup, in the language the user
    /// chose — strings and plural forms from that language's `.lproj`.
    init(localized key: String.LocalizationValue) {
        self.init(
            localized: key,
            table: nil,
            bundle: AppLanguage.overrideBundle ?? .main,
            locale: AppLanguage.locale,
            comment: nil
        )
    }
}
