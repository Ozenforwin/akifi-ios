import SwiftUI

/// What a screen inside a tab asks the signed-in shell (`MainTabView`)
/// for: another tab, a screen over the current one, the assistant, a
/// quick entry. Set by `MainTabView`; does nothing elsewhere (previews,
/// the screenshot harness).
///
/// Closures: a new value on every pass of `MainTabView`'s body, and every
/// view reading it runs its body again with it. Read it in the smallest
/// view that calls it — a button, not a whole tab: Home read it and ran
/// again at the start of every scroll (2026-12-01).
struct ShellActions {
    var selectTab: @MainActor (AppTab) -> Void = { _ in }
    var openScreen: @MainActor (AppScreen) -> Void = { _ in }
    var openAssistant: @MainActor () -> Void = {}
    var quickEntry: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    @Entry var shell = ShellActions()
}
