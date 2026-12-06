import SwiftUI
import WidgetKit

// The «Новый год» widget's views (2026-12-06) — shared with the app, whose
// tests render them; the extension wraps them in `NewYearWidget`. A winter
// night, snow, and Аки in a Santa hat standing in a snowdrift.

/// The night sky with snow and a drift along the bottom. `driftWidth`: the
/// share of the width the drift covers from the leading edge — the medium
/// widget keeps it under Аки, clear of the white-on-glass buttons.
struct AkiWinterBackground: View {
    var driftWidth: CGFloat = 1

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(akiHex: "#1B2562"), Color(akiHex: AkiPalette.newYear.background), Color(akiHex: "#3A4EA6")],
                           startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in
                // (x, y, radius, opacity) in fractions of the box: small and
                // faint where the text runs, a few bigger flakes elsewhere.
                let flakes: [(CGFloat, CGFloat, CGFloat, Double)] = [
                    (0.08, 0.10, 1.4, 0.55), (0.30, 0.05, 1.0, 0.45), (0.55, 0.12, 1.6, 0.6), (0.78, 0.07, 2.2, 0.8),
                    (0.93, 0.20, 1.5, 0.65), (0.66, 0.30, 1.1, 0.5), (0.86, 0.42, 2.0, 0.75), (0.44, 0.40, 1.0, 0.4),
                    (0.12, 0.55, 1.3, 0.45), (0.95, 0.62, 1.2, 0.55), (0.60, 0.58, 1.6, 0.55), (0.30, 0.72, 1.1, 0.4),
                    (0.04, 0.80, 1.8, 0.6), (0.72, 0.76, 1.0, 0.45), (0.50, 0.86, 1.4, 0.5), (0.20, 0.30, 0.9, 0.4),
                ]
                for (x, y, r, o) in flakes {
                    let c = CGPoint(x: size.width * x, y: size.height * y)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(o)))
                }

                let w = size.width * driftWidth, h = size.height
                var drift = Path()
                drift.move(to: CGPoint(x: -2, y: h * 0.90))
                drift.addCurve(to: CGPoint(x: w * 0.52, y: h * 0.86), control1: CGPoint(x: w * 0.18, y: h * 0.84), control2: CGPoint(x: w * 0.34, y: h * 0.83))
                if driftWidth < 1 {
                    // Slopes down into the bottom edge instead of ending in a wall.
                    drift.addCurve(to: CGPoint(x: w * 1.15, y: h + 2), control1: CGPoint(x: w * 0.80, y: h * 0.88), control2: CGPoint(x: w * 1.0, y: h * 0.93))
                } else {
                    drift.addCurve(to: CGPoint(x: w + 2, y: h * 0.84), control1: CGPoint(x: w * 0.70, y: h * 0.89), control2: CGPoint(x: w * 0.88, y: h * 0.80))
                    drift.addLine(to: CGPoint(x: w + 2, y: h + 2))
                }
                drift.addLine(to: CGPoint(x: -2, y: h + 2))
                drift.closeSubpath()
                ctx.fill(drift, with: .linearGradient(Gradient(colors: [.white, Color(akiHex: "#CFE0F7")]),
                                                      startPoint: CGPoint(x: 0, y: h * 0.82), endPoint: CGPoint(x: 0, y: h)))
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Аки wears the Santa hat on the entry's date in the season.
    func akiSeason(_ date: Date) -> some View {
        environment(\.akiHat, AkiSeason.wearsHat(on: date))
    }
}

// MARK: - Small

/// Label, the count, a caption; Аки bottom-trailing in the drift.
struct AkiNewYearSmallView: View {
    let card: AkiNewYearCard
    let renderingMode: WidgetRenderingMode

    var body: some View {
        let ink = AkiInk(AkiPalette.newYear, mode: renderingMode)
        ZStack(alignment: .topLeading) {
            AkiMascotView(mood: card.mood, mono: ink.monoMascot, hat: true)
                .frame(width: AkiSmallCardView.mascotSize, height: AkiSmallCardView.mascotSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: -2, y: AkiSmallCardView.mascotDrop - 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(card.label.uppercased())
                    .akiFont(10.5, .heavy)
                    .tracking(0.8)
                    .foregroundStyle(ink.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(card.big)
                    .akiFont(27, .black)
                    .monospacedDigit()
                    .foregroundStyle(ink.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(card.caption)
                    .akiFont(11.5, .bold)
                    .foregroundStyle(ink.sub)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    // Clear of Аки's hat.
                    .padding(.trailing, 6)
            }
            .padding(.top, 13)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: card.label))
        .accessibilityValue(Text(verbatim: "\(card.big), \(card.caption)"))
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

// MARK: - Medium

/// Аки in the drift on the left; the count, a caption and quick entry —
/// the holiday shopping goes straight in.
struct AkiNewYearMediumView: View {
    let card: AkiNewYearCard
    let renderingMode: WidgetRenderingMode

    static let driftWidth: CGFloat = 0.42

    var body: some View {
        let ink = AkiInk(AkiPalette.newYear, mode: renderingMode)
        HStack(alignment: .bottom, spacing: 6) {
            AkiMascotView(mood: card.mood, mono: ink.monoMascot, hat: true)
                .frame(width: 124, height: 124)
                .offset(y: 12)
                .padding(.leading, -2)

            VStack(alignment: .leading, spacing: 3) {
                Text(card.label.uppercased())
                    .akiFont(10.5, .heavy)
                    .tracking(0.8)
                    .foregroundStyle(ink.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(card.big)
                    .akiFont(26, .black)
                    .monospacedDigit()
                    .foregroundStyle(ink.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(card.caption)
                    .akiFont(12, .bold)
                    .foregroundStyle(ink.sub)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                AkiQuickButtons(palette: AkiPalette.newYear, renderingMode: renderingMode)
            }
            .padding(.vertical, 14)
            .padding(.trailing, 14)
        }
        .clipped()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Lock Screen

/// One colour: the count in a circle, Аки with the line, the inline text.
struct AkiNewYearAccessoryView: View {
    let card: AkiNewYearCard
    let family: WidgetFamily

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(card.inline, systemImage: "snowflake")
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    AkiMascotView(mood: card.mood, mono: true, hat: true)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(card.label)
                            .akiFont(11, .bold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(card.big)
                            .akiFont(19, .black)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        // The countdown's captions don't fit a line here.
                        if !card.isCountdown {
                            Text(card.caption)
                                .akiFont(10.5, .bold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    Spacer(minLength: 0)
                }
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    if case .countdown(let days) = card.phase {
                        VStack(spacing: -1) {
                            Image(systemName: "snowflake")
                                .akiFont(9, .bold, design: .default)
                            Text(verbatim: "\(days)")
                                .akiFont(20, .black)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                            Text(String(localized: "aki.ny.daysShort", defaultValue: "дн."))
                                .akiFont(8.5, .bold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        .padding(.horizontal, 8)
                    } else {
                        AkiMascotView(mood: card.mood, mono: true, hat: true)
                            .padding(9)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: card.inline))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
