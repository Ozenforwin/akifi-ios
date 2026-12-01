import SwiftUI
import UIKit

/// Whether the iOS 26 tab bar is minimised (the user scrolled down and it
/// shrank to one round button on the leading side), and where that button
/// is — the «+» moves down beside it into the place the assistant's round
/// tab used to take (2026-12-01).
struct TabBarMinimizeState: Equatable, Sendable {
    var isMinimized = false
    /// Vertical centre of the minimised button, window coordinates.
    var buttonMidY: CGFloat?
}

/// Watches the window's `UITabBar`. There is no public API for its state
/// on iOS 26 (iOS 27 adds `UIBarMinimization`, for navigation bars only),
/// so it reads the bar's own subviews, without private names: the
/// expanded bar is a visible subview at least half the bar's width; the
/// minimised one is only narrow ones. Their `isHidden` flips when the bar
/// changes, which KVO reports. A bar that looks like neither (iOS 18's
/// classic bar, another layout) reports «not minimised» — the «+» stays
/// where it always was.
struct TabBarMinimizeObserver: UIViewRepresentable {
    let onChange: @MainActor (TabBarMinimizeState) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        view.isHidden = true
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleUIView(_ view: ObserverView, coordinator: ()) {
        view.detach()
    }

    /// The bar's state from its direct subviews' frames and visibility.
    static func state(barWidth: CGFloat, subviews: [(frame: CGRect, visible: Bool)]) -> TabBarMinimizeState {
        let visible = subviews.filter(\.visible)
        guard barWidth > 0, !visible.isEmpty,
              !visible.contains(where: { $0.frame.width >= barWidth / 2 }),
              let button = visible.max(by: { $0.frame.width < $1.frame.width }) else {
            return TabBarMinimizeState()
        }
        return TabBarMinimizeState(isMinimized: true, buttonMidY: button.frame.midY)
    }

    final class ObserverView: UIView {
        var onChange: (@MainActor (TabBarMinimizeState) -> Void)?
        private weak var bar: UITabBar?
        private var observations: [NSKeyValueObservation] = []
        private var last: TabBarMinimizeState?
        private var attempts = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func detach() {
            observations.forEach { $0.invalidate() }
            observations = []
            bar = nil
        }

        /// The tab bar may appear after this view does — a few tries.
        private func attach() {
            detach()
            guard let window, let found = Self.findTabBar(in: window) else {
                guard attempts < 10 else { return }
                attempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.attach() }
                return
            }
            bar = found
            observations = found.subviews.flatMap { sub in
                [
                    sub.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                        DispatchQueue.main.async { self?.report() }
                    },
                    sub.observe(\.alpha, options: [.new]) { [weak self] _, _ in
                        DispatchQueue.main.async { self?.report() }
                    },
                ]
            }
            report()
        }

        private func report() {
            guard let bar, let window = bar.window else { return }
            let state = TabBarMinimizeObserver.state(
                barWidth: bar.bounds.width,
                subviews: bar.subviews.map { sub in
                    (sub.convert(sub.bounds, to: window), !sub.isHidden && sub.alpha > 0.01)
                }
            )
            guard state != last else { return }
            last = state
            onChange?(state)
        }

        private static func findTabBar(in view: UIView) -> UITabBar? {
            if let bar = view as? UITabBar { return bar }
            for sub in view.subviews {
                if let bar = findTabBar(in: sub) { return bar }
            }
            return nil
        }
    }
}
