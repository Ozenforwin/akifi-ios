import SwiftUI

/// Colour of an amount on screen. Green / red say «income» / «expense»; an
/// amount that shows as zero says neither, so it takes the neutral colour
/// (UX audit, 2026-11-29: «0 ₽» in red and green on Home). Decided on the
/// FORMATTED text — the same rule as the sign (`CurrencyManager.signed`):
/// 13 kopecks on a whole-rouble display read «0 ₽» and stay neutral too.
/// Display only; the numbers themselves are untouched.
enum AmountTone {
    /// Whether the formatted amount shows anything but zeros.
    nonisolated static func carriesMeaning(_ formatted: String) -> Bool {
        CurrencyManager.showsNonZero(formatted)
    }

    /// `meaning` (income / expense colour) for a non-zero amount, `neutral`
    /// for one that shows as zero.
    nonisolated static func color(for formatted: String, meaning: Color, neutral: Color = .secondary) -> Color {
        carriesMeaning(formatted) ? meaning : neutral
    }
}
