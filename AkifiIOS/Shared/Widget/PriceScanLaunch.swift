import AppIntents
import Foundation

// Compiled into the app AND the widget extension (project.yml): the
// Control Center button lives in the extension, the intent must also exist
// in the app so the system can run it there and open the app.

/// `akifi://price-scan` — opens «Пересчёт цен» (the camera that shows tag
/// prices in the user's currency). Producers: the Control Center button,
/// the Home-screen quick action. The signed-in UI presents it
/// (`PriceScanInbox`).
enum PriceScanLaunch {
    static let host = "price-scan"
    static let url = URL(string: "akifi://\(host)")!
    /// `UIApplicationShortcutItemType` of the Home-screen quick action.
    static let shortcutType = "ru.akifi.app.priceScan"

    static func isLaunchURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == QuickEntryLaunchURL.scheme && url.host?.lowercased() == host
    }
}

/// Control Center / Lock Screen / Action button: opens the price camera.
struct OpenPriceScanIntent: AppIntent {
    static let title: LocalizedStringResource = "priceScan.intent.open.title"
    static let description = IntentDescription("priceScan.intent.open.description")
    static let openAppWhenRun = true

    init() {}

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(PriceScanLaunch.url))
    }
}
