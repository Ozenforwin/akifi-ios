import SwiftUI
import UIKit

/// An sRGB colour, components 0…1 (gamma-encoded, as the compositor blends).
/// Compiled into the app and the widgets.
struct SRGBColor: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    /// `#RRGGBB` (the `#` optional); nil when malformed.
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        r = Double((value >> 16) & 0xFF) / 255
        g = Double((value >> 8) & 0xFF) / 255
        b = Double(value & 0xFF) / 255
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    /// WCAG relative luminance.
    var luminance: Double {
        0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b)
    }

    /// sRGB → linear.
    static func linear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    static func contrastRatio(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func contrast(with other: SRGBColor) -> Double {
        Self.contrastRatio(luminance, other.luminance)
    }

    /// Each channel × `factor` (black over it at `1 − factor`).
    func scaled(_ factor: Double) -> SRGBColor {
        SRGBColor(r: r * factor, g: g * factor, b: b * factor)
    }

    /// `other` over `self` at opacity `t`.
    func mixed(with other: SRGBColor, _ t: Double) -> SRGBColor {
        SRGBColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    /// This colour moved towards `end` just far enough to stand out from
    /// `background` at `contrast` (or all the way, when nothing is enough).
    func readable(on background: SRGBColor, contrast: Double, towards end: SRGBColor) -> SRGBColor {
        for step in 0..<20 {
            let candidate = mixed(with: end, Double(step) / 20)
            if candidate.contrast(with: background) >= contrast { return candidate }
        }
        return end
    }
}
