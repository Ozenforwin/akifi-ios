import CoreGraphics
import Foundation
import UIKit

/// How bright a cover is where the card puts its text: the brightest spot
/// (relative luminance, 0…1) of the header band and of the balance band.
/// Measured once per image (`AccountCoverImageProcessor.tone`).
struct AccountCoverTone: Equatable, Sendable {
    var top: Double
    var bottom: Double
    /// The brightest spot anywhere (for an even scrim under text that
    /// isn't laid out like the Home card).
    var overall: Double

    init(top: Double, bottom: Double, overall: Double? = nil) {
        self.top = top
        self.bottom = bottom
        self.overall = max(overall ?? 0, top, bottom)
    }

    /// Not measured yet: assume a white photo (the strongest scrim).
    static let unknown = AccountCoverTone(top: 1, bottom: 1)

    /// The card's text bands, as fractions of the card height: the header
    /// (icon, name, «…») and the balance with this month's flow.
    static let topBand: ClosedRange<Double> = 0...0.38
    static let bottomBand: ClosedRange<Double> = 0.52...1
}

/// A decoded cover with its measured tone.
struct AccountCoverImage: Sendable {
    let image: UIImage
    let tone: AccountCoverTone
}

/// The dark scrim between a cover photo and the card's light text.
///
/// Guarantee: wherever text sits, the photo — however bright — is darkened
/// enough for WCAG AA (4.5 : 1; 7 : 1 with Increase Contrast) for every
/// colour the card uses on a cover (`textLuminances`). Dark photos get only
/// a light vignette (`floor`), bright ones as much as they need. The
/// opacities are a pure function of the measured tone, so the guarantee is
/// unit-tested rather than eyeballed. It holds for «Авто»; an owner who
/// slides lighter trades it for the photo, and the text gets a shadow
/// instead (`textShadow`).
///
/// SwiftUI composites in gamma-encoded sRGB: a pixel of value v under black
/// at opacity a becomes v·(1−a).
struct AccountCoverScrim: Equatable, Sendable {
    /// Black opacity over the header band and over the balance band (the
    /// gap between them eases from one to the other — `stops`).
    let top: Double
    let bottom: Double
    /// The even alternative (`AccountCoverScrimView(uniform:)`).
    let uniform: Double

    static let floor = (top: 0.20, bottom: 0.30)
    static let maxOpacity = 0.92
    static let normalContrast = 4.5
    static let increasedContrast = 7.0
    /// Headroom over the target: the tone is measured on a downscaled copy.
    static let margin = 1.08

    /// Colours drawn on a cover: white text and symbols, income, expense
    /// (`AccountCoverPalette.cover`).
    static let textHexes: [String] = ["#FFFFFF", AccountCoverScrim.incomeHex, AccountCoverScrim.expenseHex]
    /// Lighter income / expense for a dark scrim (#10B981 / #F43F5E would
    /// fail contrast on it); same meaning, same hue.
    static let incomeHex = "#6EE7B7"
    static let expenseHex = "#FDA4AF"

    static var textLuminances: [Double] { textHexes.map(relativeLuminance(hex:)) }

    /// The automatic scrim: the least darkening that keeps every text
    /// colour at the contrast target over the measured tone.
    static func make(for tone: AccountCoverTone, increasedContrast: Bool = false) -> AccountCoverScrim {
        let target = (increasedContrast ? Self.increasedContrast : normalContrast) * margin
        let darkestText = textLuminances.min() ?? 1
        func needed(_ background: Double) -> Double {
            requiredOpacity(backgroundLuminance: background, textLuminance: darkestText, contrast: target)
        }
        return AccountCoverScrim(
            top: min(max(floor.top, needed(tone.top)), maxOpacity),
            bottom: min(max(floor.bottom, needed(tone.bottom)), maxOpacity),
            uniform: min(max(floor.bottom, needed(tone.overall)), maxOpacity)
        )
    }

    // MARK: - Owner's dimming («Затемнение», accounts.cover_dim)

    /// Black opacity at the dark end of the slider.
    static let darkestOpacity = 0.85

    /// The scrim for the owner's `dim` (nil = automatic). The slider spans
    /// the whole range: 0 shows the photo untouched, 100 is
    /// `darkestOpacity`, and at `autoDimPosition` it is exactly the
    /// automatic scrim (each band keeps its own shape on both sides of it).
    /// Below automatic the text keeps a shadow instead (`textShadow`).
    ///
    /// The light end used to stop at a 3 : 1 contrast floor, measured on the
    /// photo's brightest spot: on a bright photo that is ~60 % black, so the
    /// whole slider only moved between ~60 % and 85 % and «светлее» stayed
    /// dark (device feedback 2026-11-28).
    ///
    /// Increase Contrast wins over a light choice: never lighter than the
    /// automatic 7 : 1 scrim then.
    static func make(for tone: AccountCoverTone, increasedContrast: Bool = false, dim: Int?) -> AccountCoverScrim {
        let auto = make(for: tone, increasedContrast: increasedContrast)
        guard let dim else { return auto }
        let value = min(max(dim, 0), 100)
        let position = autoDimPosition(for: tone, increasedContrast: increasedContrast)
        func band(_ automatic: Double) -> Double {
            if value <= position {
                if increasedContrast || position == 0 { return automatic }
                return automatic * Double(value) / Double(position)
            }
            let dark = max(automatic, darkestOpacity)
            let t = Double(value - position) / Double(100 - position)
            return min(automatic + (dark - automatic) * t, maxOpacity)
        }
        return AccountCoverScrim(top: band(auto.top), bottom: band(auto.bottom), uniform: band(auto.uniform))
    }

    /// Where the automatic scrim sits on the slider (0…100) — the slider's
    /// position while the account is on «Авто»: the balance band's opacity
    /// on the 0 … `darkestOpacity` scale (the card is read by that band).
    static func autoDimPosition(for tone: AccountCoverTone, increasedContrast: Bool = false) -> Int {
        let auto = make(for: tone, increasedContrast: increasedContrast)
        return Int((min(max(auto.bottom / darkestOpacity, 0), 1) * 100).rounded())
    }

    /// How strong the text's shadow is (0…1) when the owner went lighter
    /// than the automatic scrim: the share of the needed darkening that is
    /// missing over the text. 0 at automatic and darker.
    static func textShadow(for tone: AccountCoverTone, increasedContrast: Bool = false, dim: Int?, uniform: Bool = false) -> Double {
        guard dim != nil else { return 0 }
        let auto = make(for: tone, increasedContrast: increasedContrast)
        let chosen = make(for: tone, increasedContrast: increasedContrast, dim: dim)
        func missing(_ needed: Double, _ actual: Double) -> Double {
            needed > 0.0001 ? min(max(1 - actual / needed, 0), 1) : 0
        }
        if uniform { return missing(auto.uniform, chosen.uniform) }
        return max(missing(auto.top, chosen.top), missing(auto.bottom, chosen.bottom))
    }

    /// Gradient stops (location, black opacity), top to bottom: flat over
    /// each text band and a smoothstep hand-over between them — monotonic,
    /// so the gap is never lighter than both bands. (A dip to a light
    /// floor between the bands read as a bright stripe across the photo on
    /// device, 2026-11-28; the eased ends leave no visible kink either.)
    var stops: [(location: Double, opacity: Double)] {
        let from = AccountCoverTone.topBand.upperBound
        let to = AccountCoverTone.bottomBand.lowerBound
        var result: [(location: Double, opacity: Double)] = [(0, top)]
        for step in 0...Self.handOverSteps {
            let t = Double(step) / Double(Self.handOverSteps)
            let eased = t * t * (3 - 2 * t)
            result.append((from + (to - from) * t, top + (bottom - top) * eased))
        }
        result.append((1, bottom))
        return result
    }

    /// Stops of the hand-over between the bands (enough that the linear
    /// interpolation between them follows the curve without kinks).
    static let handOverSteps = 8

    // MARK: - Colour math (WCAG 2.x)

    /// Smallest black opacity that brings a background of luminance
    /// `backgroundLuminance` down far enough for `contrast` with text of
    /// `textLuminance`.
    static func requiredOpacity(backgroundLuminance: Double, textLuminance: Double, contrast: Double) -> Double {
        let allowed = (textLuminance + 0.05) / contrast - 0.05
        guard allowed > 0 else { return 1 }
        let background = min(max(backgroundLuminance, 0), 1)
        guard background > allowed else { return 0 }
        // v·(1−a) ≤ encode(allowed), v = encode(background).
        return min(max(1 - encode(allowed) / encode(background), 0), 1)
    }

    /// Luminance of a background of `luminance` under black at `opacity`.
    static func scrimmed(_ luminance: Double, opacity: Double) -> Double {
        decode(encode(min(max(luminance, 0), 1)) * (1 - opacity))
    }

    static func contrastRatio(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func relativeLuminance(hex: String) -> Double {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return 0 }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return relativeLuminance(r: r, g: g, b: b)
    }

    static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        0.2126 * decode(r) + 0.7152 * decode(g) + 0.0722 * decode(b)
    }

    /// sRGB → linear.
    static func decode(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// Linear → sRGB.
    static func encode(_ l: Double) -> Double {
        l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055
    }
}
