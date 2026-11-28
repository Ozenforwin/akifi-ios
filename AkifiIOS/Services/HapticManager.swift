import SwiftUI
import UIKit

/// The app's haptic vocabulary. One meaning per kind, used the same way on
/// every screen:
/// - `selection`: a value changed (account swiped, segment, chip, category);
/// - `light`: a small toggle or a tap that opens / reveals something;
/// - `medium`: a weighty action (delete, long-press menus, settle up);
/// - `success` / `warning` / `error`: the outcome of a save.
enum HapticKind: Sendable {
    case selection, light, medium, heavy, success, warning, error

    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .selection: .selection
        case .light: .impact(weight: .light)
        case .medium: .impact(weight: .medium)
        case .heavy: .impact(weight: .heavy)
        case .success: .success
        case .warning: .warning
        case .error: .error
        }
    }
}

/// Every haptic goes through here, so Settings → «Вибрация» switches all of
/// them off (before 1.6.1 only the quick-entry sheet checked it).
@MainActor
enum HapticManager {
    /// `@AppStorage` key of Settings → «Вибрация».
    nonisolated static let enabledKey = "hapticEnabled"

    /// On unless the user turned it off (an unset key is «on», like the
    /// toggle's default).
    nonisolated static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func play(_ kind: HapticKind) {
        guard isEnabled() else { return }
        switch kind {
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    static func light() { play(.light) }
    static func medium() { play(.medium) }
    static func heavy() { play(.heavy) }
    static func success() { play(.success) }
    static func warning() { play(.warning) }
    static func error() { play(.error) }
    static func selection() { play(.selection) }
}

extension View {
    /// Plays `kind` whenever `trigger` changes — the declarative twin of
    /// `HapticManager.play`, honouring Settings → «Вибрация».
    func akifiHaptic<T: Equatable>(_ kind: HapticKind, trigger: T) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in
            HapticManager.isEnabled() ? kind.sensoryFeedback : nil
        }
    }
}

extension Binding where Value: Equatable {
    /// The same binding, playing `kind` when the USER changes the value
    /// (a control writes through it) — unlike `akifiHaptic(_:trigger:)`,
    /// silent when code fills the state in (an edit form loading a row).
    func withHaptic(_ kind: HapticKind = .selection) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { newValue, transaction in
                if newValue != wrappedValue {
                    MainActor.assumeIsolated { HapticManager.play(kind) }
                }
                self.transaction(transaction).wrappedValue = newValue
            }
        )
    }
}
