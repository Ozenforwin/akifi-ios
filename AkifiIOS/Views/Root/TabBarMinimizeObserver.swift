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

/// Where the tab bar is, for what floats over it — the «+» and the
/// banners: its top per tab, and its minimised round button.
///
/// An object of its own, read only by the floating layers: the bar
/// minimises at the start of nearly every scroll and comes back at its
/// end. Held as `@State` in `MainTabView` it ran that body — and through
/// it Home's — at the start of each scroll, a dropped frame just as the
/// bar began to shrink (2026-12-01).
@Observable @MainActor
final class TabBarPlacement {
    /// Top edge of the tab bar in global coordinates, per tab. Per tab
    /// because a hidden tab may re-lay out without the bar's inset and
    /// report the screen bottom; only the selected tab's value is used.
    private(set) var tops: [AppTab: CGFloat] = [:]
    var minimize = TabBarMinimizeState()

    /// Gap between the top of the tab bar and the bottom of the «+».
    nonisolated static let addButtonGap: CGFloat = 12
    /// The «+» and the banners following the bar.
    nonisolated static let followAnimation: Animation = .spring(duration: 0.4, bounce: 0.15)

    func reportTop(_ top: CGFloat, from tab: AppTab) {
        if tops[tab] != top { tops[tab] = top }
    }

    /// Bottom inset of the «+» from the screen's bottom edge.
    func addButtonBottomInset(selectedTab: AppTab, screenMaxY: CGFloat) -> CGFloat {
        Self.addButtonBottomInset(minimize: minimize, tabBarTop: tops[selectedTab], screenMaxY: screenMaxY)
    }

    /// Beside a minimised bar's round button, otherwise just above the bar.
    nonisolated static func addButtonBottomInset(minimize: TabBarMinimizeState, tabBarTop: CGFloat?, screenMaxY: CGFloat) -> CGFloat {
        if minimize.isMinimized, let midY = minimize.buttonMidY,
           let inset = AkifiChrome.floatingButtonBottomInset(
               besideMinimizedBarMidY: midY, screenMaxY: screenMaxY, buttonSize: FABView.mainButtonSize
           ) {
            return inset
        }
        return AkifiChrome.floatingButtonBottomInset(tabBarTop: tabBarTop, screenMaxY: screenMaxY, gap: addButtonGap)
    }
}

/// Watches the window's `UITabBar`. There is no public API for its state
/// on iOS 26 (iOS 27 adds `UIBarMinimization`, for navigation bars only),
/// so it reads the bar's own subviews, without private names: the
/// expanded bar is a visible subview at least half the bar's width; the
/// minimised one is only narrow ones (same on iOS 26.5 and 27.2). A bar
/// that looks like neither reports «not minimised» — the «+» stays where
/// it always was.
///
/// Before iOS 26 the bar never minimises, and nothing is read: the classic
/// bar is a full-width background plus one narrow button per tab — wide and
/// narrow at once, the shape of the iOS 26 morph — so it was read as
/// «minimising» and the «+» sat on the «Бюджеты» tab (iOS 18.6, 2026-12-09).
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
    ///
    /// Measured on iOS 27.2: the minimised round button appears when the
    /// bar *starts* to shrink, the wide bar is hidden ~0.8 s later, when
    /// the morph ends (and back the other way). While both are visible
    /// the bar is on its way from `stable` — the last state with only one
    /// of them — to the other, so the «+» moves with the bar's start.
    static func state(
        barWidth: CGFloat,
        subviews: [(frame: CGRect, visible: Bool)],
        stable: TabBarMinimizeState = TabBarMinimizeState(),
        rendering: AkifiGlassRendering = .current
    ) -> TabBarMinimizeState {
        guard rendering == .liquidGlass, barWidth > 0 else { return TabBarMinimizeState() }
        let visible = subviews.filter(\.visible)
        let wide = visible.contains { $0.frame.width >= barWidth / 2 }
        // The round button: the narrowest visible one (a wider temporary
        // view joins it during the morph).
        let button = visible.filter { $0.frame.width < barWidth / 2 }.min { $0.frame.width < $1.frame.width }
        switch (wide, button) {
        case (_, nil):
            return TabBarMinimizeState()
        case (false, let button?):
            return TabBarMinimizeState(isMinimized: true, buttonMidY: button.frame.midY)
        case (true, let button?):
            return stable.isMinimized
                ? TabBarMinimizeState()
                : TabBarMinimizeState(isMinimized: true, buttonMidY: button.frame.midY)
        }
    }

    /// Whether `subviews` show only one of the two bars (not a morph).
    static func isStable(barWidth: CGFloat, subviews: [(frame: CGRect, visible: Bool)]) -> Bool {
        let visible = subviews.filter(\.visible)
        let wide = visible.contains { $0.frame.width >= barWidth / 2 }
        let narrow = visible.contains { $0.frame.width < barWidth / 2 }
        return !(wide && narrow)
    }

    /// Looks at the bar twenty times a second while on screen. Subscribing
    /// to the bar's subviews once (KVO) missed changes on a device (iOS
    /// 27.2): the bar builds or replaces them after it appears. A look
    /// costs a few `isHidden` reads.
    final class ObserverView: UIView {
        var onChange: (@MainActor (TabBarMinimizeState) -> Void)?
        private weak var bar: UITabBar?
        private var timer: Timer?
        private var last: TabBarMinimizeState?
        private var stable = TabBarMinimizeState()
        /// No bar in the window: the next walk of its views, not before.
        private var nextSearch: CFTimeInterval = 0

        static let interval: TimeInterval = 0.05

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func detach() {
            timer?.invalidate()
            timer = nil
            bar = nil
        }

        private func attach() {
            // No minimising bar to follow before iOS 26 (see the type's doc).
            guard timer == nil, AkifiGlassRendering.current == .liquidGlass else { return }
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.01
            // `.common`: keeps ticking while a scroll view is tracking.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            tick()
        }

        private func tick() {
            guard let window else { return }
            if bar?.window !== window {
                // A walk of the whole window: once a second at most while
                // there is no bar (iPad sidebar, a window without tabs).
                let now = CACurrentMediaTime()
                guard now >= nextSearch else { return }
                bar = Self.findTabBar(in: window)
                if bar == nil { nextSearch = now + 1 }
            }
            guard let bar else { return }
            let subviews = bar.subviews.map { sub in
                (frame: sub.convert(sub.bounds, to: window), visible: !sub.isHidden && sub.alpha > 0.01)
            }
            let state = TabBarMinimizeObserver.state(barWidth: bar.bounds.width, subviews: subviews, stable: stable)
            if TabBarMinimizeObserver.isStable(barWidth: bar.bounds.width, subviews: subviews) {
                stable = state
            }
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

