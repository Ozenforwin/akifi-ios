import SwiftUI
import Charts

/// Where a tap on a donut chart landed — pure, unit-tested. Swift Charts
/// lays the sectors clockwise from 12 o'clock in data order. Used by the
/// donuts that work as a filter (Analytics «По категориям», Операции →
/// «Обзор расходов»; Vladimir, 2026-11-29: «чтобы пирог был кликабельным
/// и работал как фильтр»).
enum DonutHit: Equatable {
    /// The hole in the middle: clears the filter.
    case hole
    /// On the ring, `fraction` of the way round (0 ..< 1).
    case slice(fraction: Double)
    /// Beyond the ring.
    case outside

    /// The donuts' inner radius (`SectorMark(innerRadius: .ratio(…))`).
    static let innerRatio: CGFloat = 0.55
    /// A little slack past the ring for a finger.
    static let outerSlack: CGFloat = 12

    static func hit(at point: CGPoint, in plot: CGRect, innerRatio: CGFloat = innerRatio) -> DonutHit {
        let radius = min(plot.width, plot.height) / 2
        guard radius > 0 else { return .outside }
        let dx = point.x - plot.midX
        let dy = point.y - plot.midY
        let distance = (dx * dx + dy * dy).squareRoot()
        if distance < radius * innerRatio { return .hole }
        if distance > radius + outerSlack { return .outside }
        // Clockwise from 12 o'clock.
        var angle = atan2(Double(dx), Double(-dy))
        if angle < 0 { angle += 2 * .pi }
        return .slice(fraction: min(max(angle / (2 * .pi), 0), 0.999_999))
    }

    /// The index of the slice `fraction` of the way round; nil without data.
    static func index<T: BinaryInteger>(atFraction fraction: Double, amounts: [T]) -> Int? {
        index(atFraction: fraction, amounts: amounts.map { Decimal(Int64($0)) })
    }

    static func index(atFraction fraction: Double, amounts: [Decimal]) -> Int? {
        let total = amounts.reduce(Decimal(0), +)
        guard total > 0 else { return nil }
        let value = Decimal(fraction) * total
        var cumulative: Decimal = 0
        for (i, amount) in amounts.enumerated() {
            cumulative += amount
            if value < cumulative { return i }
        }
        return amounts.indices.last
    }
}

extension DonutHit {
    #if DEBUG
    /// Screenshot harness: `-AkifiUIHarnessDonutFilter` opens the filter
    /// donuts with their first slice chosen.
    static var harnessPreselects: Bool { ProcessInfo.processInfo.arguments.contains("-AkifiUIHarnessDonutFilter") }
    #else
    static let harnessPreselects = false
    #endif
}

extension View {
    /// Taps on the donut chart this modifies (a `Chart` of `SectorMark`s):
    /// where they landed, by `DonutHit`. Taps only — a drag still scrolls.
    func donutTapGesture(innerRatio: CGFloat = DonutHit.innerRatio, onTap: @escaping (DonutHit) -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            onTap(DonutHit.hit(at: location, in: plot, innerRatio: innerRatio))
                        }
                }
            }
        }
    }
}
