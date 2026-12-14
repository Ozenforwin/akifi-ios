import SwiftUI
import UIKit

/// «💳 Тинькофф» as a row of a menu or a picker. Menus draw a text and one
/// image and drop everything else, so a drawn icon has to come as a small
/// ready picture; an emoji stays part of the text.
struct EntityLabel: View {
    let icon: String
    let name: String
    /// The category's or account's colour.
    let hex: String

    @Environment(\.iconSet) private var iconSet
    @Environment(\.colorScheme) private var scheme

    init(_ icon: String, _ name: String, hex: String) {
        self.icon = icon
        self.name = name
        self.hex = hex
    }

    var body: some View {
        if let image = IconMenuImage.image(for: icon, in: iconSet, hex: hex, dark: scheme == .dark) {
            Label {
                Text(verbatim: name)
            } icon: {
                Image(uiImage: image)
            }
        } else {
            Text(verbatim: "\(icon) \(name)")
        }
    }
}

extension EntityLabel {
    init(_ account: Account) {
        self.init(account.icon, account.name, hex: account.color)
    }

    init(_ category: Category) {
        self.init(category.icon, category.name, hex: category.color)
    }
}

extension IconSet {
    /// «💳 Тинькофф» where only a string fits (a chip, a row's value): the
    /// emoji belongs to the emoji set, in the others the name stands alone.
    func title(_ icon: String, _ name: String) -> String {
        self == .emoji ? "\(icon) \(name)" : name
    }
}

/// Icons as fixed-size pictures for menus.
@MainActor
enum IconMenuImage {
    private static let side: CGFloat = 22
    /// A picker's closed row sets the picture right against the name.
    private static let gap: CGFloat = 5
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for icon: String, in set: IconSet, hex: String, dark: Bool) -> UIImage? {
        guard let asset = set.asset(for: icon), let source = UIImage(named: asset) else { return nil }
        let key = "\(asset)|\(hex)|\(dark)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let base = SRGBColor(hex: hex) ?? SRGBColor(r: 0.23, g: 0.51, b: 0.96)
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        let image = UIGraphicsImageRenderer(size: CGSize(width: side + gap, height: side)).image { _ in
            switch set {
            case .emoji, .volume:
                source.draw(in: frame)
            case .line:
                source.withTintColor(IconInk.lineColor(base, dark: dark).uiColor).draw(in: frame)
            case .solid:
                IconInk.solidColor(base).uiColor.setFill()
                UIBezierPath(roundedRect: frame, cornerRadius: side * 0.28).fill()
                source.withTintColor(.white).draw(in: frame.insetBy(dx: side * 0.16, dy: side * 0.16))
            }
        }.withRenderingMode(.alwaysOriginal)
        cache.setObject(image, forKey: key)
        return image
    }
}
