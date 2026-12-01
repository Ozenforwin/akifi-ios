import SwiftUI

/// What a screen inside a tab asks the signed-in shell (`MainTabView`)
/// for: another tab, a screen over the current one, the assistant, a
/// quick entry. Set by `MainTabView`; does nothing elsewhere (previews,
/// the screenshot harness).
struct ShellActions {
    var selectTab: @MainActor (AppTab) -> Void = { _ in }
    var openScreen: @MainActor (AppScreen) -> Void = { _ in }
    var openAssistant: @MainActor () -> Void = {}
    var quickEntry: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    @Entry var shell = ShellActions()
}
