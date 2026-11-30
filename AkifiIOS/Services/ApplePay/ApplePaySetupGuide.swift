import Foundation

/// Which «Команды» the Apple Pay setup steps describe. iOS 27 folded
/// automations into regular shortcuts: no «Автоматизация» tab, the Wallet
/// trigger is the first action of a shortcut, and a shared shortcut keeps
/// its trigger (off until the recipient turns it on). Picked by the system
/// version, so nobody is asked which iOS they have. Pure, unit-tested.
enum ApplePaySetupGuide: Equatable, Sendable {
    /// iOS 18–26: «Автоматизация» tab → «Транзакция» → a new shortcut.
    case automationTab
    /// iOS 27+: a shortcut whose first action is the Wallet trigger.
    case triggerInShortcut

    struct Group: Equatable, Sendable {
        let titleKey: String
        /// The number of its first step («4» for the second group).
        let first: Int
        let stepKeys: [String]
    }

    static func forSystem(majorVersion: Int) -> ApplePaySetupGuide {
        majorVersion >= 27 ? .triggerInShortcut : .automationTab
    }

    static var current: ApplePaySetupGuide {
        forSystem(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    var groups: [Group] {
        switch self {
        case .automationTab:
            [Group(titleKey: "payments.setup.group.create", first: 1,
                   stepKeys: ["payments.setup.step1", "payments.setup.step2", "payments.setup.step3"]),
             Group(titleKey: "payments.setup.group.fill", first: 4,
                   stepKeys: ["payments.setup.step4", "payments.setup.step5", "payments.setup.step6"])]
        case .triggerInShortcut:
            [Group(titleKey: "payments.setup27.group.create", first: 1,
                   stepKeys: ["payments.setup27.step1", "payments.setup27.step2", "payments.setup27.step3"]),
             Group(titleKey: "payments.setup.group.fill", first: 4,
                   stepKeys: ["payments.setup27.step4", "payments.setup27.step5", "payments.setup27.step6"])]
        }
    }

    var stepCount: Int { groups.reduce(0) { $0 + $1.stepKeys.count } }

    /// The ready shortcut — the Wallet trigger with «Записать оплату» wired
    /// to it — shared from a real iPhone («Поделиться» → «Скопировать ссылку
    /// iCloud»). nil until it is built and checked with a real payment.
    static let readyShortcutURL: URL? = nil

    /// One tap instead of the steps: only iOS 27 shares a trigger along
    /// with the shortcut.
    func offersReadyShortcut(url: URL? = ApplePaySetupGuide.readyShortcutURL) -> Bool {
        self == .triggerInShortcut && url != nil
    }
}
