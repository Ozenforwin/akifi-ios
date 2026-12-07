import SwiftUI

/// Draws an `AchievementArt`: the tier's silhouette with a bevelled metal
/// rim, the category's colour on the face, a white glyph (or a series'
/// number) with a soft shadow, a diagonal gloss and, on gold and diamond,
/// a sparkle. A badge not earned yet is the same silhouette and glyph in
/// system greys (Duolingo / Alan style), not a generic lock; a secret one
/// shows «?».
///
/// Static: no animation of its own (grids stay calm). A caller that wants
/// a shine sweep — the detail sheet, the unlock celebration — animates
/// `shinePhase` from −1 to 1.
struct AchievementBadgeArt: View {
    enum Look: Equatable {
        case unlocked
        case locked
        /// A secret badge not earned yet: silhouette and «?».
        case hiddenSecret
    }

    let art: AchievementArt
    var look: Look = .unlocked
    let size: CGFloat
    /// −1…1: a diagonal shine sweeping left to right; nil = none.
    var shinePhase: CGFloat?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var isColored: Bool { look == .unlocked }
    private var isDark: Bool { scheme == .dark }
    private var isHighContrast: Bool { contrast == .increased }

    var body: some View {
        ZStack {
            rim
            face
            content
            if isColored && art.hasSparkle { sparkles }
            if let shinePhase { shine(shinePhase) }
        }
        .frame(width: size, height: size)
        // A soft contact shadow lifts an earned badge off the page; greys
        // stay flat. None in dark mode, where it can't read anyway.
        .shadow(
            color: isColored && !isDark ? art.metal.deep.color.opacity(0.30) : .clear,
            radius: size * 0.04, x: 0, y: size * 0.03
        )
        .accessibilityHidden(true)
    }

    // MARK: - Rim

    private var outer: BadgeOutline { BadgeOutline(silhouette: art.silhouette, part: .outer) }
    private var faceShape: BadgeOutline { BadgeOutline(silhouette: art.silhouette, part: .face) }

    @ViewBuilder
    private var rim: some View {
        if isColored {
            outer
                .fill(AngularGradient(
                    colors: [metal.light, metal.mid, metal.deep, metal.mid,
                             metal.light, metal.mid, metal.deep, metal.mid, metal.light],
                    center: .center,
                    angle: .degrees(-135)
                ))
                // Light from the top-leading corner.
                .overlay(outer.fill(LinearGradient(
                    colors: [.white.opacity(0.35), .clear, .black.opacity(0.18)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )))
        } else {
            outer.fill(LinearGradient(
                colors: [Color(.systemGray4), Color(.systemGray3)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        }

        if art.silhouette == .gem { facets }
        if art.silhouette == .rosette {
            // The bezel: an engraved ring between the scallops and the face.
            Circle()
                .stroke(rimLine, lineWidth: max(0.6, size * 0.01))
                .frame(width: size * BadgeGeometry.rosetteBezel * 2, height: size * BadgeGeometry.rosetteBezel * 2)
        }

        // Thin highlight just inside the edge, and the edge itself.
        BadgeOutline(silhouette: art.silhouette, part: .outer, inset: size * 0.03)
            .stroke(rimLine, lineWidth: max(0.6, size * 0.009))
        outer
            .stroke(edgeColor, lineWidth: isHighContrast ? max(1, size * 0.016) : max(0.5, size * 0.008))
    }

    private var metal: (light: Color, mid: Color, deep: Color) {
        (art.metal.light.color, art.metal.mid.color, art.metal.deep.color)
    }

    private var rimLine: Color {
        if isColored { return .white.opacity(0.6) }
        return .white.opacity(isDark ? 0.10 : 0.7)
    }

    private var edgeColor: Color {
        if isColored {
            return isHighContrast ? .black.opacity(0.55) : art.metal.deep.color.opacity(0.55)
        }
        return Color(.systemGray2).opacity(isHighContrast ? 1 : 0.6)
    }

    /// The gem's crown: eight facets between the outline and the table,
    /// each lit by how much it faces the top-leading light.
    private var facets: some View {
        let colored = isColored
        let ridgeColor = rimLine
        return Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            let outerPoints = BadgeGeometry.gemVertices(in: rect, part: .outer)
            let innerPoints = BadgeGeometry.gemVertices(in: rect, part: .face)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            for index in outerPoints.indices {
                let next = (index + 1) % outerPoints.count
                var facet = Path()
                facet.move(to: outerPoints[index])
                facet.addLine(to: outerPoints[next])
                facet.addLine(to: innerPoints[next])
                facet.addLine(to: innerPoints[index])
                facet.closeSubpath()
                let facing = BadgeGeometry.facing(
                    CGPoint(x: (outerPoints[index].x + outerPoints[next].x) / 2,
                            y: (outerPoints[index].y + outerPoints[next].y) / 2),
                    center: center
                )
                let shade: Color = facing >= 0
                    ? .white.opacity((colored ? 0.42 : 0.30) * facing)
                    : .black.opacity((colored ? 0.16 : 0.06) * -facing)
                context.fill(facet, with: .color(shade))

                var ridge = Path()
                ridge.move(to: outerPoints[index])
                ridge.addLine(to: innerPoints[index])
                context.stroke(ridge, with: .color(ridgeColor), lineWidth: max(0.5, canvasSize.width * 0.008))
            }
        }
    }

    // MARK: - Face

    @ViewBuilder
    private var face: some View {
        if isColored {
            faceShape
                .fill(LinearGradient(
                    stops: [
                        .init(color: art.body.light.color, location: 0),
                        .init(color: art.body.mid.color, location: 0.5),
                        .init(color: art.body.deep.color, location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .overlay(gloss)
        } else {
            faceShape.fill(Color(.systemGray5))
        }
        // Bevel: the face sits a little below the rim — shade on the lit
        // side, a highlight on the far side.
        faceShape.stroke(
            LinearGradient(
                colors: isColored
                    ? [.black.opacity(0.32), .black.opacity(0.05), .white.opacity(0.5)]
                    : [.black.opacity(isDark ? 0.45 : 0.10), .clear, .white.opacity(isDark ? 0.08 : 0.6)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            lineWidth: max(0.8, size * 0.022)
        )
    }

    /// A diagonal gloss: brighter at the top-leading corner and one faint
    /// streak — glossy enamel, not glass. Off with Increase Contrast.
    @ViewBuilder
    private var gloss: some View {
        if !isHighContrast {
            ZStack {
                LinearGradient(
                    colors: [.white.opacity(0.34), .white.opacity(0.06), .clear],
                    startPoint: .topLeading, endPoint: UnitPoint(x: 0.62, y: 0.62)
                )
                Rectangle()
                    .fill(.white.opacity(0.10))
                    .frame(width: size * 0.16, height: size * 1.4)
                    .rotationEffect(.degrees(45))
                    .offset(x: -size * 0.14, y: -size * 0.14)
            }
            .clipShape(faceShape)
        }
    }

    // MARK: - Glyph and numeral

    @ViewBuilder
    private var content: some View {
        if look == .hiddenSecret {
            Image(systemName: AchievementArt.secretSymbol)
                .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
                .foregroundStyle(glyphColor)
        } else if let numeral = art.numeral {
            VStack(spacing: -size * 0.005) {
                Image(systemName: art.symbol)
                    .font(.system(size: size * 0.135, weight: .bold))
                Text(numeralText(numeral))
                    .font(.system(size: size * 0.30, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: size * BadgeGeometry.faceHalfWidth(art.silhouette) * 1.7)
            }
            .foregroundStyle(glyphColor)
            .shadow(color: glyphShadow, radius: size * 0.018, x: 0, y: size * 0.014)
            .offset(y: size * 0.012)
        } else {
            Image(systemName: art.symbol)
                .font(.system(size: size * 0.32, weight: .semibold))
                .foregroundStyle(glyphColor)
                .shadow(color: glyphShadow, radius: size * 0.02, x: 0, y: size * 0.016)
        }
    }

    private func numeralText(_ numeral: AchievementArt.Numeral) -> AttributedString {
        var digits = AttributedString(numeral.digits)
        digits.kern = -size * 0.008
        guard !numeral.suffix.isEmpty else { return digits }
        var suffix = AttributedString(numeral.suffix)
        suffix.font = .system(size: size * (numeral.suffix == "%" ? 0.17 : 0.21), weight: .heavy, design: .rounded)
        return digits + suffix
    }

    private var glyphColor: Color {
        isColored ? .white : Color(.systemGray)
    }

    private var glyphShadow: Color {
        guard isColored else { return .clear }
        return art.body.deep.color.opacity(isHighContrast ? 0.9 : 0.6)
    }

    // MARK: - Sparkle and shine

    /// One ✦ on gold, a second glint on the diamond's lower facets — both
    /// clear of the glyph and the numeral.
    private var sparkles: some View {
        ZStack {
            sparkle(scale: 1)
                .position(x: size * 0.745, y: size * 0.255)
            if art.silhouette == .gem {
                sparkle(scale: 0.62)
                    .position(x: size * 0.19, y: size * 0.81)
            }
        }
        .frame(width: size, height: size)
    }

    private func sparkle(scale: CGFloat) -> some View {
        Image(systemName: "sparkle")
            .font(.system(size: size * 0.12 * scale, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .white.opacity(0.9), radius: size * 0.025 * scale)
    }

    private func shine(_ phase: CGFloat) -> some View {
        LinearGradient(
            colors: [.clear, .white.opacity(isColored ? 0.6 : 0.35), .clear],
            startPoint: .leading, endPoint: .trailing
        )
        .frame(width: size * 0.32, height: size * 1.8)
        .rotationEffect(.degrees(22))
        .offset(x: phase * size * 1.1)
        .frame(width: size, height: size)
        .mask(outer)
        .allowsHitTesting(false)
    }
}

// MARK: - Silhouettes

/// The outline of a badge (`outer`) or of its face (`face`), for any tier.
/// `inset` pulls the outline in by that many points (highlight lines).
struct BadgeOutline: Shape {
    var silhouette: AchievementArt.Silhouette
    var part: BadgeGeometry.Part
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        BadgeGeometry.path(silhouette, part: part, inset: inset, in: rect)
    }
}

/// Badge geometry in shares of the badge's side. Plain functions (no view
/// isolation), so `Shape.path(in:)` and `Canvas` can call them anywhere.
enum BadgeGeometry {
    enum Part: Sendable { case outer, face }

    /// Face radius as a share of the side, per silhouette.
    static func faceRadius(_ silhouette: AchievementArt.Silhouette) -> CGFloat {
        switch silhouette {
        case .medal: 0.385
        case .hexagon: 0.40
        case .rosette: 0.355
        case .gem: 0.39
        }
    }

    /// Half the face's width on its centre line (the numeral must fit).
    static func faceHalfWidth(_ silhouette: AchievementArt.Silhouette) -> CGFloat {
        switch silhouette {
        case .hexagon: faceRadius(.hexagon) * cos(.pi / 6)
        default: faceRadius(silhouette)
        }
    }

    /// The rosette's engraved ring, as a share of the side.
    static let rosetteBezel: CGFloat = 0.395

    /// −1…1: how much a point on the rim faces the top-leading light.
    static func facing(_ point: CGPoint, center: CGPoint) -> CGFloat {
        let dx = point.x - center.x, dy = point.y - center.y
        let length = max(hypot(dx, dy), 0.001)
        return (dx * -0.7071 + dy * -0.7071) / length
    }

    static func path(_ silhouette: AchievementArt.Silhouette, part: Part, inset: CGFloat, in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        switch (silhouette, part) {
        case (.medal, .outer):
            return circle(center, side * 0.5 - inset)
        case (.medal, .face), (.rosette, .face):
            return circle(center, side * faceRadius(silhouette) - inset)
        case (.hexagon, _):
            // Pointy top. The outer radius pokes past the frame by what the
            // rounded corners take back, so the hexagon fills it.
            let radius = part == .outer ? side * 0.515 : side * faceRadius(.hexagon)
            let corner = part == .outer ? side * 0.10 : side * 0.07
            let points = polygon(center: center, sides: 6, radius: radius - inset / cos(.pi / 6), rotation: -.pi / 2)
            return rounded(points, corner: max(corner - inset * 0.5, 0.5))
        case (.rosette, .outer):
            // A twelve-point seal with rounded tips and valleys.
            let tips = 12
            let outerRadius = side * 0.5 - inset
            let innerRadius = outerRadius - side * 0.06
            let points = (0..<(tips * 2)).map { index -> CGPoint in
                let angle = -Double.pi / 2 + Double(index) * .pi / Double(tips)
                let radius = index.isMultiple(of: 2) ? outerRadius : innerRadius
                return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            }
            return rounded(points, corner: side * 0.035)
        case (.gem, _):
            let points = gemVertices(in: rect, part: part, inset: inset)
            return rounded(points, corner: part == .outer ? side * 0.035 : side * 0.02)
        }
    }

    /// The gem's octagon (flat top): the outline touches the frame's
    /// edges, the table is the face.
    static func gemVertices(in rect: CGRect, part: Part, inset: CGFloat = 0) -> [CGPoint] {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let apothem = (part == .outer ? side * 0.5 : side * faceRadius(.gem)) - inset
        return polygon(center: center, sides: 8, radius: apothem / cos(.pi / 8), rotation: .pi / 8)
    }

    static func polygon(center: CGPoint, sides: Int, radius: CGFloat, rotation: Double) -> [CGPoint] {
        (0..<sides).map { index in
            let angle = rotation + Double(index) * 2 * .pi / Double(sides)
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    /// A closed outline through `points` with every corner rounded.
    static func rounded(_ points: [CGPoint], corner: CGFloat) -> Path {
        var path = Path()
        guard let last = points.last, let first = points.first else { return path }
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for index in points.indices {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: corner)
        }
        path.closeSubpath()
        return path
    }

    /// A circle built from an arc, never an ellipse path: iOS 27 draws a
    /// gradient-filled ellipse Shape smaller than its frame as a rounded
    /// square the size of the frame, shifted to the ellipse's origin — the
    /// bronze and gold faces spilled out of their rims (2026-12-07).
    static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        var path = Path()
        path.addArc(center: center, radius: max(radius, 0), startAngle: .zero, endAngle: .degrees(360), clockwise: false)
        path.closeSubpath()
        return path
    }
}

// MARK: - Tier ladder

/// The four silhouettes in a row, the badge's own in its metal — the shape
/// language at a glance (detail sheet).
struct AchievementTierLadder: View {
    let tier: AchievementTier
    var isUnlocked: Bool

    @ScaledMetric(relativeTo: .footnote) private var mark: CGFloat = 16

    private static let tiers: [AchievementTier] = [.bronze, .silver, .gold, .diamond]

    /// «Бронза» … «Бриллиант» under the shapes — the shapes alone don't say
    /// which tier is which.
    static func name(of tier: AchievementTier) -> String {
        switch tier {
        case .bronze: String(localized: "achievements.tier.bronze")
        case .silver: String(localized: "achievements.tier.silver")
        case .gold: String(localized: "achievements.tier.gold")
        case .diamond: String(localized: "achievements.tier.diamond")
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            shapes
            Text(Self.name(of: tier))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.name(of: tier))
    }

    private var shapes: some View {
        HStack(spacing: mark * 0.6) {
            ForEach(Self.tiers, id: \.self) { item in
                let silhouette = AchievementArt.silhouette(for: item)
                let metal = AchievementArt.metal(for: item)
                let isCurrent = item == tier
                BadgeOutline(silhouette: silhouette, part: .outer)
                    .fill(isCurrent && isUnlocked
                          ? AnyShapeStyle(LinearGradient(colors: [metal.light.color, metal.mid.color, metal.deep.color],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color(isCurrent ? .systemGray2 : .systemGray4)))
                    .overlay(
                        BadgeOutline(silhouette: silhouette, part: .outer)
                            .stroke(isCurrent ? Color.primary.opacity(0.25) : .clear, lineWidth: 0.5)
                    )
                    .frame(width: isCurrent ? mark * 1.25 : mark, height: isCurrent ? mark * 1.25 : mark)
            }
        }
        .accessibilityHidden(true)
    }
}
