import SwiftUI

/// Аки, drawn — the design's `Mascot` component (a 200 × 200 box) as a
/// `Canvas`: sharp at any size, no assets, and a one-colour `mono` mode for
/// the Lock Screen, where the mood reads from the face and the crossbar.
struct AkiMascotView: View {
    let mood: AkiMood
    var mono = false

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 200
            context.translateBy(x: (size.width - 200 * scale) / 2, y: (size.height - 200 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            AkiMascotPainter(mood: mood, mono: mono).draw(in: &context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The drawing, in the design's 200-unit space.
struct AkiMascotPainter {
    let mood: AkiMood
    let mono: Bool

    // MARK: Colours

    private struct Colors {
        var ground, coral, coralDk, coralHi, yellow, yellowDk, yellowHi, peach, peachDk, peachHi: Color
        var coin, coinRim, ink, white, cheek, mouth, tongue, drop, flame, flameIn, zz, spark, blue: Color
    }

    private var c: Colors {
        if mono {
            let w = Color.white
            return Colors(
                ground: .clear, coral: w.opacity(0.55), coralDk: .clear, coralHi: .clear,
                yellow: w.opacity(0.95), yellowDk: .clear, yellowHi: .clear,
                peach: w.opacity(0.78), peachDk: .clear, peachHi: .clear,
                coin: w.opacity(0.7), coinRim: w.opacity(0.45), ink: Self.hex(0x0B0B12), white: w,
                cheek: .clear, mouth: Self.hex(0x0B0B12), tongue: w.opacity(0.4), drop: w.opacity(0.8),
                flame: w.opacity(0.6), flameIn: w.opacity(0.9), zz: w, spark: w, blue: w
            )
        }
        return Colors(
            ground: Color(red: 20 / 255, green: 55 / 255, blue: 100 / 255).opacity(0.16),
            coral: Self.hex(0xF67E6F), coralDk: Self.hex(0xDC5E56), coralHi: Self.hex(0xFFB7AA),
            yellow: Self.hex(0xFCD45E), yellowDk: Self.hex(0xE5B42E), yellowHi: Self.hex(0xFFF1B8),
            peach: Self.hex(0xFD9F7B), peachDk: Self.hex(0xE57F5C), peachHi: Self.hex(0xFFD3BD),
            coin: Self.hex(0xFFA412), coinRim: Self.hex(0xFFC35E), ink: Self.hex(0x2A2238), white: .white,
            cheek: Self.hex(0xFF7F86), mouth: Self.hex(0x7A2433), tongue: Self.hex(0xFF8E9A), drop: Self.hex(0x6EC3FF),
            flame: Self.hex(0xFF7A1A), flameIn: Self.hex(0xFFD23F), zz: Self.hex(0xDCE5FF), spark: Self.hex(0xFFB300),
            blue: Self.hex(0x4AA8F5)
        )
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    // MARK: Geometry

    private struct Pill {
        var a, b, ha, hb: CGPoint
        var width, highlightWidth: CGFloat
    }

    /// A capsule from `a` to `b` with its highlight streak (the design's `pill`).
    private func pill(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ w: CGFloat) -> Pill {
        let dx = x2 - x1, dy = y2 - y1
        let len = max((dx * dx + dy * dy).squareRoot(), 1)
        let ux = dx / len, uy = dy / len
        var nx = uy, ny = -ux
        if ny > 0 || (ny == 0 && nx > 0) { nx = -nx; ny = -ny }
        let off = w * 0.24, s = min(w * 0.45, len * 0.3)
        return Pill(
            a: CGPoint(x: x1, y: y1), b: CGPoint(x: x2, y: y2),
            ha: CGPoint(x: x1 + ux * s + nx * off, y: y1 + uy * s + ny * off),
            hb: CGPoint(x: x2 - ux * s + nx * off, y: y2 - uy * s + ny * off),
            width: w, highlightWidth: max(4, w * 0.3)
        )
    }

    private var crossbar: Pill {
        let p: (CGFloat, CGFloat, CGFloat, CGFloat)
        switch mood {
        case .calm, .nudge: p = (78, 144, 134, 136)
        case .happy, .fire: p = (76, 136, 138, 120)
        case .worried: p = (74, 134, 132, 156)
        case .broke: p = (70, 183, 130, 183)
        case .sad: p = (78, 148, 132, 160)
        case .party: p = (80, 34, 142, 24)
        case .sleepy: p = (80, 150, 134, 148)
        case .peek: p = (92, 100, 139, 79)
        }
        return pill(p.0, p.1, p.2, p.3, mood == .peek ? 20 : 28)
    }

    private var coin: (center: CGPoint, r: CGFloat) {
        switch mood {
        case .happy: (CGPoint(x: 162, y: 56), 19)
        case .party: (CGPoint(x: 170, y: 64), 18)
        case .broke: (CGPoint(x: 170, y: 44), 16)
        default: (CGPoint(x: 152, y: 98), 22)
        }
    }

    // MARK: Drawing

    func draw(in ctx: inout GraphicsContext) {
        let c = c
        // Ground shadow.
        ctx.fill(Path(ellipseIn: CGRect(x: 51, y: 180, width: 112, height: 12)), with: .color(c.ground))

        if mood == .fire { drawFlame(&ctx, c) }
        if mood == .nudge { drawClock(&ctx, c) }
        if mood == .sleepy { drawZz(&ctx, c) }
        if mood == .party { drawConfetti(&ctx, c) }
        if mood == .happy || mood == .party { drawSparkles(&ctx, c) }

        drawPill(&ctx, pill(64, 166, 106, 60, 38), fill: c.coral, shade: c.coralDk, highlight: c.coralHi, highlightOpacity: 0.6, shadeOffset: CGSize(width: 3, height: 5))
        if mood != .broke { drawCoin(&ctx, c, wings: false) }
        drawPill(&ctx, pill(104, 62, 150, 164, 38), fill: c.yellow, shade: c.yellowDk, highlight: c.yellowHi, highlightOpacity: 0.7, shadeOffset: CGSize(width: 3, height: 5))
        if mood == .broke { drawCoin(&ctx, c, wings: true) }

        drawFace(&ctx, c)

        if mood == .worried || mood == .nudge {
            var drop = Path()
            drop.move(to: CGPoint(x: 150, y: 58))
            drop.addQuadCurve(to: CGPoint(x: 150, y: 72), control: CGPoint(x: 156.5, y: 67.5))
            drop.addQuadCurve(to: CGPoint(x: 150, y: 58), control: CGPoint(x: 143.5, y: 67.5))
            ctx.fill(drop, with: .color(c.drop))
        }

        drawPill(&ctx, crossbar, fill: c.peach, shade: c.peachDk, highlight: c.peachHi, highlightOpacity: 0.65, shadeOffset: CGSize(width: 2, height: 4))
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private func drawPill(_ ctx: inout GraphicsContext, _ p: Pill, fill: Color, shade: Color, highlight: Color, highlightOpacity: Double, shadeOffset: CGSize) {
        let round = StrokeStyle(lineWidth: p.width, lineCap: .round)
        let shadePath = line(CGPoint(x: p.a.x + shadeOffset.width, y: p.a.y + shadeOffset.height),
                             CGPoint(x: p.b.x + shadeOffset.width, y: p.b.y + shadeOffset.height))
        ctx.stroke(shadePath, with: .color(shade), style: round)
        ctx.stroke(line(p.a, p.b), with: .color(fill), style: round)
        ctx.stroke(line(p.ha, p.hb), with: .color(highlight.opacity(highlightOpacity)),
                   style: StrokeStyle(lineWidth: p.width == 38 ? 10 : p.highlightWidth, lineCap: .round))
    }

    private func drawCoin(_ ctx: inout GraphicsContext, _ c: Colors, wings: Bool) {
        let (center, r) = coin
        if wings {
            for side in [-1.0, 1.0] {
                var wing = ctx
                let wx = center.x + 20 * side, wy = center.y - 4
                wing.translateBy(x: wx, y: wy)
                wing.rotate(by: .degrees(25 * side))
                let rect = CGRect(x: -11, y: -5.5, width: 22, height: 11)
                wing.fill(Path(ellipseIn: rect), with: .color(c.white))
                wing.stroke(Path(ellipseIn: rect), with: .color(c.ink), lineWidth: 2.5)
            }
        }
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)), with: .color(c.coinRim))
        let ri = r - 4
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - ri, y: center.y - ri, width: ri * 2, height: ri * 2)), with: .color(c.coin))
        let text = ctx.resolve(Text(verbatim: "$").font(.system(size: (r * 1.15).rounded(), weight: .black, design: .rounded)).foregroundColor(c.white))
        ctx.draw(text, at: CGPoint(x: center.x, y: center.y), anchor: .center)
    }

    private func drawFace(_ ctx: inout GraphicsContext, _ c: Colors) {
        var f = ctx
        f.translateBy(x: 118, y: 95)
        f.rotate(by: .degrees(-24))

        let cheeks = !mono && [.calm, .happy, .party, .peek].contains(mood)
        if cheeks {
            for x in [-13.0, 13.0] {
                f.fill(Path(ellipseIn: CGRect(x: x - 4, y: 5 - 2.4, width: 8, height: 4.8)), with: .color(c.cheek.opacity(0.6)))
            }
        }

        let thin = StrokeStyle(lineWidth: 2.6, lineCap: .round)
        switch mood {
        case .calm, .worried, .sad, .nudge, .fire:
            let wide = mood == .worried || mood == .nudge
            let rx: CGFloat = wide ? 6.2 : 5, ry: CGFloat = wide ? 7.4 : 6
            let (px, py, pr): (CGFloat, CGFloat, CGFloat) = switch mood {
            case .calm: (0.5, 1, 3)
            case .worried: (0, 0, 2.2)
            case .sad: (0, 2, 3)
            case .nudge: (-1.6, -1.8, 2.8)
            default: (0.5, 0.5, 3.2)
            }
            for x in [-7.0, 7.0] {
                f.fill(Path(ellipseIn: CGRect(x: x - rx, y: -4 - ry, width: rx * 2, height: ry * 2)), with: .color(c.white))
                f.fill(Path(ellipseIn: CGRect(x: x + px - pr, y: -4 + py - pr, width: pr * 2, height: pr * 2)), with: .color(c.ink))
                f.fill(Path(ellipseIn: CGRect(x: x + px + 1.2 - 1.1, y: -4 + py - 1.2 - 1.1, width: 2.2, height: 2.2)), with: .color(c.white))
            }
        case .happy, .party:
            for x in [-7.0, 7.0] {
                var p = Path()
                p.move(to: CGPoint(x: x - 5, y: -2))
                p.addQuadCurve(to: CGPoint(x: x + 5, y: -2), control: CGPoint(x: x, y: -9))
                f.stroke(p, with: .color(c.ink), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
            }
        case .sleepy:
            for x in [-7.0, 7.0] {
                var p = Path()
                p.move(to: CGPoint(x: x - 5, y: -4))
                p.addQuadCurve(to: CGPoint(x: x + 5, y: -4), control: CGPoint(x: x, y: 1))
                f.stroke(p, with: .color(c.ink), style: thin)
            }
        case .broke:
            for x in [-7.0, 7.0] {
                f.stroke(line(CGPoint(x: x - 4, y: -8), CGPoint(x: x + 4, y: 0)), with: .color(c.ink), style: thin)
                f.stroke(line(CGPoint(x: x + 4, y: -8), CGPoint(x: x - 4, y: 0)), with: .color(c.ink), style: thin)
            }
        case .peek:
            break   // the crossbar covers the eyes
        }

        // Brows.
        if [.worried, .sad, .nudge].contains(mood) {
            let s = StrokeStyle(lineWidth: 2.4, lineCap: .round)
            f.stroke(line(CGPoint(x: -13, y: -11), CGPoint(x: -4, y: -15)), with: .color(c.ink), style: s)
            f.stroke(line(CGPoint(x: 4, y: -15), CGPoint(x: 13, y: -11)), with: .color(c.ink), style: s)
        } else if mood == .fire {
            f.stroke(line(CGPoint(x: -13, y: -16), CGPoint(x: -4, y: -12)), with: .color(c.ink), style: thin)
            f.stroke(line(CGPoint(x: 4, y: -12), CGPoint(x: 13, y: -16)), with: .color(c.ink), style: thin)
        }

        // Mouth.
        switch mood {
        case .calm, .peek:
            var p = Path()
            p.move(to: CGPoint(x: -5, y: 7))
            p.addQuadCurve(to: CGPoint(x: 5, y: 7), control: CGPoint(x: 0, y: 12))
            f.stroke(p, with: .color(c.ink), style: thin)
        case .happy, .fire, .party:
            var p = Path()
            p.move(to: CGPoint(x: -7, y: 5))
            p.addQuadCurve(to: CGPoint(x: 7, y: 5), control: CGPoint(x: 0, y: 18))
            p.closeSubpath()
            f.fill(p, with: .color(c.mouth))
            f.stroke(p, with: .color(c.mouth), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            f.fill(Path(ellipseIn: CGRect(x: -3, y: 10.5 - 1.8, width: 6, height: 3.6)), with: .color(c.tongue))
        case .worried:
            var p = Path()
            p.move(to: CGPoint(x: -7, y: 9))
            var x: CGFloat = -7
            for i in 0..<4 {
                let up = i % 2 == 0
                p.addQuadCurve(to: CGPoint(x: x + 3.5, y: 9), control: CGPoint(x: x + 1.75, y: up ? 6.6 : 11.4))
                x += 3.5
            }
            f.stroke(p, with: .color(c.ink), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
        case .broke, .nudge, .sleepy:
            let big = mood == .broke
            let rx: CGFloat = big ? 3.4 : 2.6, ry: CGFloat = big ? 4.2 : 3.2
            f.fill(Path(ellipseIn: CGRect(x: -rx, y: 9 - ry, width: rx * 2, height: ry * 2)), with: .color(c.mouth))
        case .sad:
            var p = Path()
            p.move(to: CGPoint(x: -5, y: 11))
            p.addQuadCurve(to: CGPoint(x: 5, y: 11), control: CGPoint(x: 0, y: 6))
            f.stroke(p, with: .color(c.ink), style: thin)
            var tear = Path()
            tear.move(to: CGPoint(x: -9, y: 3))
            tear.addQuadCurve(to: CGPoint(x: -9, y: 11.4), control: CGPoint(x: -5.8, y: 8))
            tear.addQuadCurve(to: CGPoint(x: -9, y: 3), control: CGPoint(x: -12.2, y: 8))
            f.fill(tear, with: .color(c.drop))
        }
    }

    private func drawFlame(_ ctx: inout GraphicsContext, _ c: Colors) {
        var outer = Path()
        outer.move(to: CGPoint(x: 106, y: 2))
        outer.addCurve(to: CGPoint(x: 126, y: 40), control1: CGPoint(x: 118, y: 16), control2: CGPoint(x: 130, y: 24))
        outer.addCurve(to: CGPoint(x: 106, y: 58), control1: CGPoint(x: 123, y: 52), control2: CGPoint(x: 113, y: 58))
        outer.addCurve(to: CGPoint(x: 86, y: 40), control1: CGPoint(x: 99, y: 58), control2: CGPoint(x: 89, y: 52))
        outer.addCurve(to: CGPoint(x: 98, y: 10), control1: CGPoint(x: 83, y: 28), control2: CGPoint(x: 95, y: 22))
        outer.addCurve(to: CGPoint(x: 106, y: 22), control1: CGPoint(x: 100, y: 18), control2: CGPoint(x: 103, y: 20))
        outer.addCurve(to: CGPoint(x: 106, y: 2), control1: CGPoint(x: 107, y: 14), control2: CGPoint(x: 106, y: 8))
        ctx.fill(outer, with: .color(c.flame))
        var inner = Path()
        inner.move(to: CGPoint(x: 106, y: 22))
        inner.addCurve(to: CGPoint(x: 115, y: 45), control1: CGPoint(x: 113, y: 30), control2: CGPoint(x: 118, y: 36))
        inner.addCurve(to: CGPoint(x: 106, y: 54), control1: CGPoint(x: 113, y: 51), control2: CGPoint(x: 109, y: 54))
        inner.addCurve(to: CGPoint(x: 97, y: 46), control1: CGPoint(x: 103, y: 54), control2: CGPoint(x: 98, y: 51))
        inner.addCurve(to: CGPoint(x: 103, y: 28), control1: CGPoint(x: 96, y: 39), control2: CGPoint(x: 101, y: 34))
        inner.addCurve(to: CGPoint(x: 106, y: 22), control1: CGPoint(x: 104, y: 32), control2: CGPoint(x: 106, y: 31))
        ctx.fill(inner, with: .color(c.flameIn))
    }

    private func drawClock(_ ctx: inout GraphicsContext, _ c: Colors) {
        let face = Path(ellipseIn: CGRect(x: 28, y: 40, width: 32, height: 32))
        ctx.fill(face, with: .color(mono ? c.white.opacity(0.9) : c.white))
        ctx.stroke(face, with: .color(c.ink), lineWidth: 3.5)
        let s = StrokeStyle(lineWidth: 3, lineCap: .round)
        ctx.stroke(line(CGPoint(x: 44, y: 56), CGPoint(x: 44, y: 46)), with: .color(c.ink), style: s)
        ctx.stroke(line(CGPoint(x: 44, y: 56), CGPoint(x: 51, y: 60)), with: .color(c.ink), style: s)
        let bell = mono ? c.white : c.ink
        ctx.stroke(line(CGPoint(x: 22, y: 36), CGPoint(x: 28, y: 41)), with: .color(bell), style: s)
        ctx.stroke(line(CGPoint(x: 66, y: 36), CGPoint(x: 60, y: 41)), with: .color(bell), style: s)
    }

    private func drawZz(_ ctx: inout GraphicsContext, _ c: Colors) {
        let small = ctx.resolve(Text(verbatim: "z").font(.system(size: 18, weight: .black, design: .rounded)).foregroundColor(c.zz))
        ctx.draw(small, at: CGPoint(x: 150, y: 58), anchor: .bottomLeading)
        let big = ctx.resolve(Text(verbatim: "Z").font(.system(size: 26, weight: .black, design: .rounded)).foregroundColor(c.zz))
        ctx.draw(big, at: CGPoint(x: 164, y: 38), anchor: .bottomLeading)
    }

    private func drawConfetti(_ ctx: inout GraphicsContext, _ c: Colors) {
        let pieces: [(CGFloat, CGFloat, Double, Color)] = [
            (26, 66, 28, c.coral), (48, 26, -20, c.coin), (176, 106, 40, c.blue),
            (22, 118, -35, c.yellow), (154, 8, 15, c.coral), (64, 8, -50, c.blue),
        ]
        for (x, y, angle, color) in pieces {
            var p = ctx
            p.translateBy(x: x, y: y)
            p.rotate(by: .degrees(angle))
            p.fill(Path(roundedRect: CGRect(x: -4.5, y: -2.5, width: 9, height: 5), cornerRadius: 1.5), with: .color(color))
        }
        let dots: [(CGFloat, CGFloat, CGFloat, Color)] = [(186, 132, 3.5, c.coral), (34, 90, 3, c.blue), (100, 6, 3, c.yellow)]
        for (x, y, r, color) in dots {
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
        }
    }

    private func drawSparkles(_ ctx: inout GraphicsContext, _ c: Colors) {
        for (x, y, r) in [(188.0, 36.0, 8.0), (136.0, 31.0, 5.0), (190.0, 83.0, 5.0)] as [(CGFloat, CGFloat, CGFloat)] {
            var p = Path()
            p.move(to: CGPoint(x: x, y: y - r))
            p.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x, y: y))
            p.addQuadCurve(to: CGPoint(x: x, y: y + r), control: CGPoint(x: x, y: y))
            p.addQuadCurve(to: CGPoint(x: x - r, y: y), control: CGPoint(x: x, y: y))
            p.addQuadCurve(to: CGPoint(x: x, y: y - r), control: CGPoint(x: x, y: y))
            ctx.fill(p, with: .color(c.spark))
        }
    }
}
