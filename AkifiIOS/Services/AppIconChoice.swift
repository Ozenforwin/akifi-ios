import Foundation

/// The app icons to pick from in Settings → «Значок приложения»
/// (2026-12-06: the New Year icon). Each is an app icon set in
/// Assets.xcassets; `project.yml` makes one of them the primary icon
/// (`ASSETCATALOG_COMPILER_APPICON_NAME` — the New Year one for the
/// holidays) and lists the others as alternates. Which is primary is read
/// from the built Info.plist, so swapping them back in January is a
/// `project.yml` change only.
enum AppIconChoice: String, CaseIterable, Identifiable, Sendable {
    case standard
    case newYear

    var id: String { rawValue }

    /// The icon set's name.
    var assetName: String {
        switch self {
        case .standard: "AppIcon"
        case .newYear: "AppIcon-NewYear"
        }
    }

    /// This build's primary icon (`CFBundlePrimaryIcon.CFBundleIconName`).
    static var primaryAssetName: String {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return primary?["CFBundleIconName"] as? String ?? AppIconChoice.standard.assetName
    }

    /// What `UIApplication.setAlternateIconName` takes; nil is the primary icon.
    func alternateIconName(primary: String = Self.primaryAssetName) -> String? {
        assetName == primary ? nil : assetName
    }

    /// The icon in use: nil is the primary one; an unknown name (an icon a
    /// later build dropped) reads as the primary one too.
    init(alternateIconName: String?, primary: String = Self.primaryAssetName) {
        let primaryChoice = Self.allCases.first { $0.assetName == primary } ?? .standard
        self = Self.allCases.first { $0.assetName == alternateIconName } ?? primaryChoice
    }

    var title: String {
        switch self {
        case .standard: String(localized: "settings.appIcon.standard")
        case .newYear: String(localized: "settings.appIcon.newYear")
        }
    }

    /// An image set with the icon's picture (an app icon set can't be
    /// loaded as an image).
    var previewAsset: String {
        switch self {
        case .standard: "AppIconPreview-Standard"
        case .newYear: "AppIconPreview-NewYear"
        }
    }
}
