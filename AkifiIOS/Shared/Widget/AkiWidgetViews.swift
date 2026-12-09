import SwiftUI
import WidgetKit

// The Аки widgets' views (1.6.1) — shared with the app, whose tests render
// them to PNGs; the extension wraps them in widgets. The design used
// Nunito; the widgets use the system rounded face (no font to ship).
//
// Layout rules, after the overlaps in the mockups (text under the mascot,
// the clock on the caption, Lock Screen text out of its box):
// · small: the text block owns the top, the mascot the bottom-trailing
//   corner, and the bar + footnote only the width left of the mascot;
// · every text has a line limit and may shrink, never grow past its box;
// · the mascot's extras (clock, flame, confetti, the flying coin) stay
//   inside its own square, which is never clipped at the sides.

extension Color {
    /// `#RRGGBB` → colour (the widget extension has no `Color(hex:)`).
    init(akiHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(digits, radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// The colours a view draws with: the mood's palette on a full-colour
/// widget; the system's own in tinted / clear mode (iOS recolours those).
struct AkiInk {
    let ink: Color
    let sub: Color
    let bar: Color
    let track: Color
    let monoMascot: Bool

    init(_ palette: AkiPalette, mode: WidgetRenderingMode) {
        if mode == .fullColor {
            ink = Color(akiHex: palette.ink)
            sub = Color(akiHex: palette.sub)
            bar = Color(akiHex: palette.bar)
            track = (palette.isDark ? Color.white : Color(akiHex: palette.ink)).opacity(palette.trackOpacity)
            monoMascot = false
        } else {
            ink = .primary
            sub = .secondary
            bar = .primary
            track = Color.primary.opacity(0.2)
            monoMascot = true
        }
    }
}

/// The widgets without Аки («Счёт», «Все счета», «Быстрая запись») in the
/// design's pastel set (device, 2026-11-29: «перекрась их, сделай более
/// интересными»). A pastel is light in both appearances, so a full-colour
/// widget reads its content in the light scheme (dark text) — tinted and
/// clear modes keep the system's colours.
enum AkiPlainWidgetStyle {
    static let accounts = "#DCD8F0"
    static let quickAdd = "#FFE9A8"
    /// The account's colour over white, top-leading → bottom-trailing.
    static let accountWash: (start: Double, end: Double) = (0.28, 0.5)
}

extension View {
    /// Light-scheme content on a pastel, full-colour widgets only.
    @ViewBuilder
    func akiPastelContent(_ mode: WidgetRenderingMode) -> some View {
        if mode == .fullColor {
            environment(\.colorScheme, .light)
        } else {
            self
        }
    }

    /// The design's point size, scaled with Dynamic Type like the text
    /// style of about that size (UX audit 2026-11-29: 35 fixed sizes ignored
    /// it). The views cap the size category and every text may shrink back
    /// (`minimumScaleFactor`), so a large setting can't break a layout.
    func akiFont(_ size: CGFloat, _ weight: Font.Weight, design: Font.Design = .rounded) -> some View {
        modifier(AkiScaledFont(size: size, weight: weight, design: design))
    }
}

enum AkiType {
    /// The text style whose default size (Large) is nearest to `size`.
    static func textStyle(for size: CGFloat) -> Font.TextStyle {
        let styles: [(Font.TextStyle, CGFloat)] = [
            (.caption2, 11), (.caption, 12), (.footnote, 13), (.subheadline, 15), (.callout, 16),
            (.body, 17), (.title3, 20), (.title2, 22), (.title, 28), (.largeTitle, 34),
        ]
        return styles.min { abs($0.1 - size) < abs($1.1 - size) }!.0
    }
}

private struct AkiScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: AkiType.textStyle(for: size))
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

/// The widget's background in a mood (the container background).
struct AkiBackground: View {
    let palette: AkiPalette
    var body: some View { Color(akiHex: palette.background) }
}

struct AkiProgressBar: View {
    let progress: Double
    let ink: AkiInk
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track)
                if progress > 0 {
                    Capsule().fill(ink.bar)
                        .frame(width: max(height, geo.size.width * min(max(progress, 0), 1)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Stars and a moon — the night card's sky. Kept to the top-trailing
/// corner, clear of the text.
struct AkiNightSky: View {
    var body: some View {
        Canvas { ctx, size in
            let star = Color.white.opacity(0.75)
            // All above the first line of text.
            for (x, y, r) in [(0.60, 0.09, 1.4), (0.72, 0.04, 1.0), (0.46, 0.05, 0.9), (0.94, 0.05, 0.9)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fill(Path(ellipseIn: CGRect(x: size.width * x, y: size.height * y, width: r * 2, height: r * 2)), with: .color(star))
            }
            // A crescent: a disc with a bite.
            let c = CGPoint(x: size.width * 0.84, y: size.height * 0.13), r: CGFloat = 7
            var moon = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            moon = moon.subtracting(Path(ellipseIn: CGRect(x: c.x - r + 4, y: c.y - r - 3, width: r * 2, height: r * 2)))
            ctx.fill(moon, with: .color(Color(akiHex: "#FFE08A")))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Small

/// A small Аки widget: label, the big number, a caption; the bar and a
/// footnote bottom-leading, Аки bottom-trailing.
struct AkiSmallCardView: View {
    let card: AkiCard
    let renderingMode: WidgetRenderingMode

    /// The mascot's square; a little of its feet runs off the bottom edge.
    static let mascotSize: CGFloat = 82
    static let mascotDrop: CGFloat = 10

    var body: some View {
        let ink = AkiInk(card.palette, mode: renderingMode)
        GeometryReader { geo in
            let footWidth = max(geo.size.width - 14 - Self.mascotSize - 2, 40)
            ZStack(alignment: .topLeading) {
                if card.stars, renderingMode == .fullColor {
                    AkiNightSky()
                }

                AkiMascotView(mood: card.mood, mono: ink.monoMascot)
                    .frame(width: Self.mascotSize, height: Self.mascotSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: -2, y: Self.mascotDrop)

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
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        // The night card's caption stays clear of the moon.
                        .padding(.trailing, card.stars ? 22 : 0)
                }
                .padding(.top, 13)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 5) {
                    if let progress = card.progress {
                        AkiProgressBar(progress: progress, ink: ink)
                    }
                    if !card.foot.isEmpty {
                        Text(card.foot)
                            .akiFont(10, .bold)
                            .monospacedDigit()
                            .foregroundStyle(ink.sub)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                    }
                }
                .frame(width: footWidth, alignment: .leading)
                .padding(.leading, 14)
                .padding(.bottom, 13)
                .frame(maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: card.label))
        .accessibilityValue(Text(verbatim: [card.big, card.caption, card.foot].filter { !$0.isEmpty }.joined(separator: ", ")))
        .widgetURL(URL(string: card.deepLink))
        // No larger than Large: a small card has no room for more (renders:
        // at xLarge the caption already ran into the bar). Smaller sizes scale.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

// MARK: - Medium «Сегодня»

/// Аки on the left, what he says, the day's bar and the quick-entry
/// buttons (design «Medium — „Сегодня“»).
struct AkiTodayMediumView: View {
    let snapshot: SharedSnapshot
    let day: AkiDay
    let renderingMode: WidgetRenderingMode

    var mood: AkiMood { AkiMoodResolver.mood(for: day, on: .limit) }

    var body: some View {
        let mood = mood
        let palette = AkiPalette.palette(mood)
        let ink = AkiInk(palette, mode: renderingMode)
        let meta = AkiCopy.meta(snapshot, day: day)
        HStack(alignment: .bottom, spacing: 6) {
            // The whole square is inside the widget: the alarm clock at its
            // left edge was cut off in the mockup.
            AkiMascotView(mood: mood, mono: ink.monoMascot)
                .frame(width: 124, height: 124)
                .offset(y: 14)
                .padding(.leading, -2)

            VStack(alignment: .leading, spacing: 6) {
                Text(AkiCopy.headline(snapshot, day: day, mood: mood))
                    .akiFont(16, .black)
                    .foregroundStyle(ink.ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)

                if let limit = day.limit, limit > 0, mood != .nudge {
                    AkiProgressBar(progress: Double(day.spent) / Double(limit), ink: ink)
                }
                if !meta.isEmpty, mood != .nudge {
                    Text(meta)
                        .akiFont(10.5, .bold)
                        .monospacedDigit()
                        .foregroundStyle(ink.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if day.normNotSet, mood != .nudge {
                    AkiSetUpLink(palette: palette, renderingMode: renderingMode)
                }

                Spacer(minLength: 0)

                AkiQuickButtons(palette: palette, renderingMode: renderingMode)
            }
            .padding(.vertical, 14)
            .padding(.trailing, 14)
        }
        .clipped()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// «− Расход», «+ Доход» and the microphone — each opens quick entry.
struct AkiQuickButtons: View {
    let palette: AkiPalette
    let renderingMode: WidgetRenderingMode

    var body: some View {
        let full = renderingMode == .fullColor
        let ink: Color = full ? (palette.isDark ? .white : Color(akiHex: "#14213D")) : .primary
        let fill: Color = full ? Color.white.opacity(palette.isDark ? 0.16 : 0.72) : Color.primary.opacity(0.15)
        HStack(spacing: 6) {
            button(String(localized: "aki.quick.expense", defaultValue: "Расход"), symbol: "minus", ink: ink, fill: fill, mode: .expense)
            button(String(localized: "aki.quick.income", defaultValue: "Доход"), symbol: "plus", ink: ink, fill: fill, mode: .income)
            Link(destination: QuickAddWidgetLinks.open(.voice)) {
                Image(systemName: "mic.fill")
                    .akiFont(13, .bold, design: .default)
                    .foregroundStyle(full ? (palette.isDark ? Color(akiHex: "#14213D") : .white) : .primary)
                    .frame(width: 34, height: 34)
                    .background(full ? (palette.isDark ? Color(akiHex: "#FFC94D") : Color(akiHex: "#14213D")) : fill, in: Capsule())
            }
            .accessibilityLabel(Text(LocalizedStringResource("aki.quick.voice", defaultValue: "Голосом")))
        }
        // Three chips share a third of a medium widget: larger text cut
        // «Расход» to «Рас…» in the renders.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func button(_ title: String, symbol: String, ink: Color, fill: Color, mode: QuickEntryLaunchMode) -> some View {
        Link(destination: QuickAddWidgetLinks.open(mode)) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .akiFont(11, .black, design: .default)
                Text(title)
                    .akiFont(12.5, .heavy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(fill, in: Capsule())
        }
    }
}

/// «Настроить» — the norm isn't set: opens Settings → «Виджеты».
struct AkiSetUpLink: View {
    let palette: AkiPalette
    let renderingMode: WidgetRenderingMode

    var body: some View {
        let full = renderingMode == .fullColor
        Link(destination: URL(string: AkiCopy.settingsLink)!) {
            HStack(spacing: 4) {
                Image(systemName: "slider.horizontal.3")
                    .akiFont(11, .bold, design: .default)
                Text(String(localized: "aki.norm.setUp", defaultValue: "Настроить"))
                    .akiFont(12.5, .heavy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(full ? (palette.isDark ? Color(akiHex: "#14213D") : .white) : .primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(full ? (palette.isDark ? Color(akiHex: "#FFC94D") : Color(akiHex: "#14213D")) : Color.primary.opacity(0.15),
                        in: Capsule())
        }
    }
}

/// «Сегодня» without a snapshot: Аки asleep under the night sky.
struct AkiTodayEmptyView: View {
    let renderingMode: WidgetRenderingMode

    var body: some View {
        let card = AkiCopy.emptyCard
        let ink = AkiInk(card.palette, mode: renderingMode)
        ZStack {
            if renderingMode == .fullColor { AkiNightSky() }
            HStack(alignment: .center, spacing: 10) {
                AkiMascotView(mood: .sleepy, mono: ink.monoMascot)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.big)
                        .akiFont(20, .black)
                        .foregroundStyle(ink.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(card.caption)
                        .akiFont(13, .bold)
                        .foregroundStyle(ink.sub)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .accessibilityElement(children: .combine)
        .widgetURL(URL(string: "akifi://home"))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Large «Сегодня»

/// The day in full (design «Large — день и веха»): Аки and his line, the
/// limit, the week, «Повторить» — or the milestone party.
struct AkiTodayLargeView: View {
    let snapshot: SharedSnapshot
    let day: AkiDay
    let date: Date
    let renderingMode: WidgetRenderingMode

    var mood: AkiMood { AkiMoodResolver.mood(for: day, on: .limit) }

    var body: some View {
        let mood = mood
        let palette = AkiPalette.palette(mood)
        let ink = AkiInk(palette, mode: renderingMode)
        let panel: Color = renderingMode == .fullColor
            ? Color.white.opacity(palette.isDark ? 0.12 : 0.72)
            : Color.primary.opacity(0.12)
        VStack(alignment: .leading, spacing: 12) {
            if let milestone = day.streak.milestoneToday {
                party(milestone, ink: ink, panel: panel, palette: palette)
            } else {
                regular(mood: mood, ink: ink, panel: panel)
            }
        }
        .padding(16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Regular day

    @ViewBuilder
    private func regular(mood: AkiMood, ink: AkiInk, panel: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            AkiMascotView(mood: mood, mono: ink.monoMascot)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 8) {
                Text(AkiCopy.headline(snapshot, day: day, mood: mood))
                    .akiFont(14.5, .heavy)
                    .foregroundStyle(ink.ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(renderingMode == .fullColor ? Color.white.opacity(mood == .nudge || mood == .sleepy ? 0.14 : 1) : panel,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                if day.streak.days > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill")
                            .akiFont(10, .bold, design: .default)
                            .foregroundStyle(renderingMode == .fullColor ? Color(akiHex: "#F2711C") : .primary)
                        Text(String(format: String(localized: "aki.streak.inRow", defaultValue: "%@ подряд"), AkiCopy.days(day.streak.days)))
                            .akiFont(11.5, .heavy)
                            .foregroundStyle(renderingMode == .fullColor ? Color(akiHex: "#4F2100") : .primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(renderingMode == .fullColor ? Color(akiHex: "#FFD3A6") : panel, in: Capsule())
                }
            }
        }

        limitPanel(ink: ink, panel: panel)
        weekRow(ink: ink)

        let repeats = Array((snapshot.repeatItems ?? []).prefix(3))
        if !repeats.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "widget.quickAdd.repeat", defaultValue: "Повторить").uppercased())
                    .akiFont(10.5, .heavy)
                    .tracking(0.8)
                    .foregroundStyle(ink.sub)
                HStack(spacing: 6) {
                    ForEach(repeats) { item in
                        Link(destination: QuickAddWidgetLinks.url(for: item)) {
                            VStack(spacing: 0) {
                                Text(item.title)
                                    .akiFont(11.5, .heavy)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(item.amountText)
                                    .akiFont(10.5, .bold)
                                    .monospacedDigit()
                                    .opacity(0.75)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .foregroundStyle(ink.ink)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityLabel(Text(verbatim: "\(item.title), \(item.amountText)"))
                    }
                }
            }
        } else {
            AkiQuickButtons(palette: AkiPalette.palette(mood), renderingMode: renderingMode)
        }
        Spacer(minLength: 0)
    }

    @ViewBuilder
    private func limitPanel(ink: AkiInk, panel: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "aki.limit.label", defaultValue: "На сегодня").uppercased())
                    .akiFont(10.5, .heavy)
                    .tracking(0.8)
                    .foregroundStyle(ink.sub)
                Spacer(minLength: 8)
                if let limit = day.limit {
                    Text(AkiCopy.spentOfNorm(day.spent, limit, snapshot))
                        .akiFont(11, .bold)
                        .monospacedDigit()
                        .foregroundStyle(ink.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            if let limit = day.limit, let remaining = day.remaining {
                Text(AkiCopy.money(remaining, snapshot))
                    .akiFont(26, .black)
                    .monospacedDigit()
                    .foregroundStyle(ink.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                AkiProgressBar(progress: limit > 0 ? Double(day.spent) / Double(limit) : 0, ink: ink)
            } else if let exhausted = day.exhausted {
                // Аки's bubble says whose budget; the panel, like the
                // number on an ordinary day: «Исчерпан» and by how much.
                Text(String(localized: "aki.norm.exhausted.big", defaultValue: "Исчерпан"))
                    .akiFont(26, .black)
                    .foregroundStyle(ink.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                let overspend = AkiCopy.overspend(exhausted, snapshot)
                if !overspend.isEmpty {
                    Text(overspend)
                        .akiFont(12, .bold)
                        .monospacedDigit()
                        .foregroundStyle(ink.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(String(localized: "aki.norm.notSet", defaultValue: "Норма не задана"))
                        .akiFont(15, .heavy)
                        .foregroundStyle(ink.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    AkiSetUpLink(palette: AkiPalette.palette(mood), renderingMode: renderingMode)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func weekRow(ink: AkiInk) -> some View {
        let full = renderingMode == .fullColor
        let orange = full ? Color(akiHex: "#F2711C") : Color.primary
        return HStack(spacing: 0) {
            ForEach(AkiCopy.week(snapshot, on: date)) { item in
                VStack(spacing: 4) {
                    Text(item.label)
                        .akiFont(10.5, .heavy)
                        .foregroundStyle(ink.sub)
                        .lineLimit(1)
                    ZStack {
                        switch item.state {
                        case .done:
                            Circle().fill(orange)
                            Image(systemName: "checkmark")
                                .akiFont(10, .black, design: .default)
                                .foregroundStyle(full ? .white : Color(.systemBackground))
                        case .frozen:
                            // A freeze held the run that day (1.6.5).
                            Circle().fill(full ? Color(akiHex: "#7CC4F2") : Color.primary.opacity(0.5))
                            Image(systemName: "snowflake")
                                .akiFont(10, .black, design: .default)
                                .foregroundStyle(full ? .white : Color(.systemBackground))
                        case .today:
                            Circle().strokeBorder(orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        case .missed, .future:
                            Circle().fill(ink.track)
                        }
                    }
                    .frame(width: 24, height: 24)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Milestone

    @ViewBuilder
    private func party(_ milestone: Int, ink: AkiInk, panel: Color, palette: AkiPalette) -> some View {
        HStack(alignment: .center, spacing: 4) {
            AkiMascotView(mood: .party, mono: ink.monoMascot)
                .frame(width: 128, height: 128)
            VStack(alignment: .leading, spacing: 0) {
                Text(String(localized: "aki.streak.milestone.label", defaultValue: "Новая веха").uppercased())
                    .akiFont(11, .heavy)
                    .tracking(0.8)
                    .foregroundStyle(ink.sub)
                Text(verbatim: "\(milestone)")
                    .akiFont(60, .black)
                    .monospacedDigit()
                    .foregroundStyle(ink.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(String(localized: "aki.streak.milestone.inRow", defaultValue: "дней подряд!"))
                    .akiFont(14, .heavy)
                    .foregroundStyle(ink.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        weekRow(ink: ink)

        let next = day.streak.nextMilestone
        if next > milestone {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(String(format: String(localized: "aki.streak.milestone.nextLong", defaultValue: "Следующая веха — %lld"), next))
                        .akiFont(13, .heavy)
                        .foregroundStyle(ink.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    Text(verbatim: "\(milestone) / \(next)")
                        .akiFont(11, .bold)
                        .monospacedDigit()
                        .foregroundStyle(ink.sub)
                }
                AkiProgressBar(progress: Double(milestone) / Double(next), ink: ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }

        Link(destination: URL(string: AkiCopy.achievementsLink)!) {
            Text(String(localized: "aki.achievements", defaultValue: "Смотреть достижения"))
                .akiFont(14, .heavy)
                .foregroundStyle(renderingMode == .fullColor ? .white : Color(.systemBackground))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(renderingMode == .fullColor ? Color(akiHex: palette.ink) : Color.primary, in: Capsule())
        }
        Spacer(minLength: 0)
    }
}

// MARK: - Lock Screen

/// The Lock Screen set (design «Экран блокировки»), one colour: a ring of
/// the limit round Аки, the rectangular line, the inline text and the
/// streak circle. In the evening without entries the limit gives way to
/// the countdown to midnight.
struct AkiAccessoryView: View {
    enum Kind { case limit, streak }

    let kind: Kind
    let snapshot: SharedSnapshot
    let day: AkiDay
    let family: WidgetFamily

    private var mood: AkiMood { AkiMoodResolver.mood(for: day, on: kind == .streak ? .streak : .limit) }
    private var nudging: Bool { day.streak.atRisk && day.isEvening }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                // Money is redacted while the iPhone is locked (like the
                // «Счёт» widget, unless Settings → «Виджеты» says not to);
                // the evening nudge stays readable.
                Text(AkiCopy.inline(snapshot, day: day))
                    .privacySensitive(AkiCopy.lockScreenRedacts(day: day))
            case .accessoryRectangular:
                rectangular
            default:
                if kind == .streak { streakCircle } else { limitCircle }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var limitCircle: some View {
        let progress: Double = {
            guard !nudging, let limit = day.limit, limit > 0 else { return 0 }
            return min(Double(day.spent) / Double(limit), 1)
        }()
        return ZStack {
            AccessoryWidgetBackground()
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 4).padding(4)
            Circle().trim(from: 0, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(4)
            AkiMascotView(mood: mood, mono: true)
                .padding(13)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: AkiCopy.inline(snapshot, day: day)))
    }

    private var streakCircle: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -1) {
                Image(systemName: nudging ? "exclamationmark.triangle.fill" : "flame.fill")
                    .akiFont(9, .bold, design: .default)
                Text(verbatim: "\(day.streak.days)")
                    .akiFont(20, .black)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                // One short word that fits the circle («под угрозой» ran
                // out of it in the mockup).
                Text(nudging
                     ? String(localized: "aki.lock.burning", defaultValue: "сгорит")
                     : String(localized: "aki.lock.days", defaultValue: "дней"))
                    .akiFont(8.5, .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: String(localized: "aki.meta.streak", defaultValue: "стрик %@"), AkiCopy.days(day.streak.days))))
    }

    /// Three single lines next to Аки — each may shrink, none may wrap out
    /// of the box (the mockup's evening variant overflowed top and bottom).
    private var rectangular: some View {
        let lines: (top: String, main: String, sub: String) = {
            if nudging {
                return (
                    String(format: String(localized: "aki.meta.streak", defaultValue: "стрик %@"), AkiCopy.days(day.streak.days)).capitalizedFirst,
                    AkiCopy.timeLeftLong(minutes: day.minutesLeft),
                    String(localized: "aki.lock.record", defaultValue: "запиши трату")
                )
            }
            if let exhausted = day.exhausted {
                return (
                    String(localized: "aki.lock.exhausted", defaultValue: "Норма исчерпана"),
                    AkiCopy.money(exhausted.overspend, snapshot),
                    String(localized: "aki.lock.overspend", defaultValue: "перерасход")
                )
            }
            if let limit = day.limit, let remaining = day.remaining {
                return (
                    remaining < 0
                        ? String(localized: "aki.lock.over", defaultValue: "Сверх лимита")
                        : String(localized: "aki.lock.left", defaultValue: "Можно ещё"),
                    AkiCopy.money(abs(remaining), snapshot),
                    String(format: String(localized: "aki.lock.ofLimit", defaultValue: "из %@ на день"), AkiCopy.money(limit, snapshot))
                )
            }
            return (
                String(localized: "aki.day.label", defaultValue: "Сегодня"),
                AkiCopy.money(day.expense, snapshot, sign: .minus),
                String(format: String(localized: "aki.meta.streak", defaultValue: "стрик %@"), AkiCopy.days(day.streak.days))
            )
        }()
        return HStack(spacing: 6) {
            AkiMascotView(mood: mood, mono: true)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(lines.top)
                    .akiFont(11, .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // The amounts are redacted while the iPhone is locked (unless
                // Settings → «Виджеты» says not to); the evening countdown
                // is no money and stays.
                Text(lines.main)
                    .akiFont(19, .black)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privacySensitive(day.hidesAmountsWhenLocked && !nudging)
                Text(lines.sub)
                    .akiFont(10.5, .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive(day.hidesAmountsWhenLocked && day.exhausted == nil && AkiCopy.lockScreenShowsMoney(day: day))
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(lines.top) \(lines.main), \(lines.sub)"))
    }
}

private extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
