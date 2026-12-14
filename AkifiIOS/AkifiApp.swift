import SwiftUI
import Supabase
import FirebaseCore
import FirebaseMessaging

@main
struct AkifiApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var appViewModel = AppViewModel()

    init() {
        // The app's own language, before any string is read (`AppLanguage`).
        AppLanguage.bootstrap()
        // Before the first request: finances kept on this iPhone stay here.
        FinanceFirewall.install()
        #if DEBUG
        // `-AkifiOnDevice`: a person who keeps their finances on this
        // iPhone, without signing in — the whole app, for real.
        if ProcessInfo.processInfo.arguments.contains("-AkifiOnDevice") {
            SupabaseManager.debugUserId = "99999999-9999-4999-8999-999999999999"
            FinanceStorage.shared.activate(userId: SupabaseManager.debugUserId)
            FinanceStorage.shared.choose(.device)
        }
        #endif
        // No global UINavigationBarAppearance (1.6): system bars adopt
        // Liquid Glass on iOS 26 and the standard look before.

        // Dismiss keyboard on scroll/tap in all scrollable views
        UIScrollView.appearance().keyboardDismissMode = .interactiveWithAccessory
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if UIHarness.isEnabled {
                UIHarnessRoot()
                    .onAppear { installTapToDismissKeyboard() }
            } else {
                appContent
            }
            #else
            appContent
            #endif
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                // The bell's dot carries what is new; the icon's number goes.
                AppIconBadge.clear()
                // App returned to foreground — refresh auth token proactively
                // so subsequent requests don't hit 401 with a stale access
                // token; then drain writes queued while the session was stale
                // (the queue never replays without a valid session).
                Task {
                    await appViewModel.authManager.refreshSessionIfNeeded()
                    guard appViewModel.authManager.isAuthenticated else { return }
                    await appViewModel.dataStore.syncPendingOperations()
                    // Left on the server by a move that didn't finish.
                    await FinanceMover.takeBackIfNeeded()
                    // What the server wrote while we were away (a charge, a
                    // partner's spend) — not only on a pull or cold start.
                    await appViewModel.dataStore.reloadIfStale(
                        newestNotificationAt: await ForegroundRefresh.newestDeliveredNotification()
                    )
                    // «День без трат» marks from another device.
                    await NoSpendDaysStore.shared.refresh(userId: appViewModel.dataStore.profile?.id)
                    // The pushes that came meanwhile — the bell's dot.
                    await NotificationFeedStore.shared.refresh()
                }
            case .background:
                // Debounced widget snapshot and background cache writes must
                // land before the process may be suspended.
                appViewModel.dataStore.flushPendingWrites()
                // Finances kept on this iPhone: the person's own copy.
                FinanceCopies.shared.copyInBackground()
            default:
                break
            }
        }
    }

    private var appContent: some View {
        ContentView()
            .environment(appViewModel)
            .modifier(IconSetRoot())
            // A push with the app open, or a tapped one: the server has
            // just written what it announces.
            .onChange(of: PushArrivals.shared.count) { _, _ in
                Task {
                    guard appViewModel.authManager.isAuthenticated else { return }
                    await appViewModel.dataStore.loadAll()
                    await NotificationFeedStore.shared.refresh()
                }
            }
            // A new language rebuilds every screen: strings are read when a
            // view is built, and nothing else tells them to be read again.
            .id(AppLanguageState.shared.code)
            .environment(\.locale, AppLanguage.locale)
            // Аки on the empty states wears the Santa hat in the season,
            // like on the widgets.
            .akiSeason(Date())
            .preferredColorScheme(appViewModel.themeManager.selectedScheme)
            .onAppear { installTapToDismissKeyboard() }
    }

    private func installTapToDismissKeyboard() {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = windowScene.windows.first else { return }
        let tap = UITapGestureRecognizer(target: window, action: #selector(UIView.endEditing))
        // Never on a control, never delaying its touch-up, off while quick
        // entry is up (see `KeyboardTapDismiss`).
        KeyboardTapDismiss.shared.configure(tap)
        window.addGestureRecognizer(tap)
    }
}
