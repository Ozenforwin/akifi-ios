import Foundation

/// The Apple Pay setup steps for the «Команды» this iPhone has. Pure,
/// unit-tested.
///
/// Every name below was checked on the real screens (2026-12-06: iOS 26.5
/// and 27.2 in ru/en/es, and an iPhone 12 on iOS 26.6.1 set up by someone
/// seeing it for the first time). The old text sent people to a «+» that
/// the library's first screen doesn't have («даже кнопку + в углу не могла
/// найти») and to a «Транзакция» trigger that iOS calls «Wallet»:
/// - iOS 27 folded automations into shortcuts. The Wallet trigger is the
///   shortcut's first action and travels with a shared shortcut, off until
///   the person turns «Автоматизация» on.
/// - iOS 18–26 has the «Автоматизация» tab. The trigger is «Wallet»
///   («Cartera» in Spanish), near the end of the list, and the automation
///   runs a shortcut. A shortcut shared from iOS 27 shows «Unknown Variable»
///   here, so this system has its own link.
/// - A shared shortcut asks «Allow … to run actions from “Akifi”?» on its
///   first run (both systems). Left to the first payment, that question
///   would stall it, so the steps run it once by hand: allow, then cancel
///   the amount question.
enum ApplePaySetupGuide: Equatable, Sendable {
    /// iOS 18–26: a shortcut, then an automation on the «Автоматизация» tab.
    case automationTab
    /// iOS 27+: a shortcut whose first action is the Wallet trigger.
    case triggerInShortcut

    /// The button a step carries.
    enum Action: Equatable, Sendable {
        /// Opens the ready shortcut's iCloud page in «Команды».
        case addReadyShortcut(URL)
        /// Opens «Команды».
        case openShortcuts
    }

    struct Step: Equatable, Sendable {
        let key: String
        /// The real screen with the button ringed, without the language
        /// suffix («applepay-26-tab»). See `imageName(_:language:)`.
        let image: String?
        let action: Action?

        init(_ key: String, image: String? = nil, action: Action? = nil) {
            self.key = key
            self.image = image
            self.action = action
        }
    }

    struct Group: Equatable, Sendable {
        let titleKey: String
        /// The number of its first step («7» for the second group).
        let first: Int
        let steps: [Step]
    }

    static func forSystem(majorVersion: Int) -> ApplePaySetupGuide {
        majorVersion >= 27 ? .triggerInShortcut : .automationTab
    }

    static var current: ApplePaySetupGuide {
        forSystem(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    // MARK: Ready shortcuts

    /// «Akifi Apple Pay»: the Wallet trigger (any card, «Автоматизация» off)
    /// and «Записать оплату» with the amount, merchant and card, «Показать
    /// при запуске» off. Shared from an iPhone on iOS 27.
    static let readyShortcut27 = URL(string: "https://www.icloud.com/shortcuts/df995e6b2b144453811e1f53bd8f7527")

    /// «Akifi ApplePay» (no space — its name as shared): «Записать оплату»
    /// fed from the shortcut's input, «Показать при запуске» off, for the
    /// automation to run. Shared from an iPhone on iOS 26.6.1; the iOS 27 one
    /// shows «Unknown Variable» there.
    static let readyShortcut26 = URL(string: "https://www.icloud.com/shortcuts/769615abe5a94218a59512c05c9b0280")

    /// The ready shortcut for this system, if there is one.
    var readyShortcutURL: URL? {
        switch self {
        case .automationTab: Self.readyShortcut26
        case .triggerInShortcut: Self.readyShortcut27
        }
    }

    // MARK: Steps

    /// The steps the screen shows: with the ready shortcut when `ready` is
    /// given, else building the shortcut by hand.
    func groups(ready: URL?) -> [Group] {
        switch self {
        case .triggerInShortcut:
            if let ready {
                return Self.numbered([
                    ("payments.setup27.group.ready", [
                        Step("payments.setup27.ready1", image: "applepay-27-add", action: .addReadyShortcut(ready)),
                        Step("payments.setup27.allow"),
                        Step("payments.setup27.ready2", image: "applepay-27-open"),
                        Step("payments.setup27.ready3", image: "applepay-27-on"),
                    ]),
                ])
            }
            return Self.numbered([
                ("payments.setup27.group.create", [
                    Step("payments.setup27.step1", action: .openShortcuts),
                    Step("payments.setup27.step2"),
                    Step("payments.setup27.step3"),
                ]),
                ("payments.setup.group.fill", [
                    Step("payments.setup27.step4"),
                    Step("payments.setup27.step5"),
                    Step("payments.setup27.step6", image: "applepay-27-on"),
                ]),
            ])
        case .automationTab:
            let shortcut: (String, [Step])
            if let ready {
                shortcut = ("payments.setup26.group.add", [
                    Step("payments.setup26.add", image: "applepay-26-add", action: .addReadyShortcut(ready)),
                    Step("payments.setup26.allow"),
                ])
            } else {
                shortcut = ("payments.setup26.group.build", [
                    Step("payments.setup26.build1", image: "applepay-26-all", action: .openShortcuts),
                    Step("payments.setup26.build2", image: "applepay-26-plus"),
                    Step("payments.setup26.build3"),
                    Step("payments.setup26.build4"),
                    Step("payments.setup26.build5"),
                    Step("payments.setup26.build6"),
                ])
            }
            return Self.numbered([
                shortcut,
                ("payments.setup26.group.auto", [
                    Step("payments.setup26.auto1", image: "applepay-26-tab"),
                    Step("payments.setup26.auto2", image: "applepay-26-new"),
                    Step("payments.setup26.auto3", image: "applepay-26-wallet"),
                    Step("payments.setup26.auto4"),
                    Step("payments.setup26.auto5"),
                ]),
            ])
        }
    }

    /// The steps with this system's ready shortcut, if it has one.
    var groups: [Group] { groups(ready: readyShortcutURL) }

    /// Building it by hand, offered under the ready shortcut's steps; empty
    /// when the main steps already are the hand-built ones.
    var manualGroups: [Group] { readyShortcutURL == nil ? [] : groups(ready: nil) }

    var stepCount: Int { groups.reduce(0) { $0 + $1.steps.count } }

    // MARK: Pictures

    /// The pictures were captured in these languages.
    static let imageLanguages = ["ru", "en", "es"]

    /// «applepay-26-tab» in `language` («applepay-26-tab-ru»); English for
    /// a language without pictures.
    static func imageName(_ base: String, language: String) -> String {
        "\(base)-\(imageLanguages.contains(language) ? language : "en")"
    }

    private static func numbered(_ groups: [(String, [Step])]) -> [Group] {
        var next = 1
        return groups.map { title, steps in
            defer { next += steps.count }
            return Group(titleKey: title, first: next, steps: steps)
        }
    }
}
