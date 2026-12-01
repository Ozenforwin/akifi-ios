import SwiftUI

// MARK: - Liquid Glass foundation (Akifi 1.6)
//
// Availability-safe building blocks for the navigation / controls layer.
// Rules: `.claude/design/liquid-glass.md`. The deployment target is iOS 18,
// Liquid Glass exists only on iOS 26+, so every glass-only API in the app
// goes through these helpers instead of ad-hoc `#available` checks:
//
// | Helper                      | iOS 26+                         | iOS 18–25 fallback                  |
// |-----------------------------|---------------------------------|-------------------------------------|
// | `.akifiGlass(in:tint:interactive:)` | `.glassEffect(...)`     | `.regularMaterial` (or solid tint)  |
// | `.akifiGlassID(_:in:)`      | `.glassEffectID(_:in:)`         | no-op                               |
// | `AkifiGlassContainer`       | `GlassEffectContainer`          | content as is (plain stack)         |
// | `.akifiPrimary` button      | `.glassProminent`               | `.borderedProminent`                |
// | `.akifiSecondary` button    | `.glass`                        | `.bordered`                         |
// | `.akifiGlassBanner()`       | glass capsule                   | material capsule                    |
// | `.akifiTabBarMinimizeOnScroll()` | `.tabBarMinimizeBehavior(.onScrollDown)` | no-op            |
// | `.akifiSearchToolbarMinimize()` | `.searchToolbarBehavior(.minimize)` | no-op (field under the bar) |
// | `.akifiCard()` (content!)   | grouped-background card         | same                                |
//
// Glass is for chrome only (bars, floating buttons, banners). Content —
// cards, rows, charts — uses `.akifiCard()`, never glass.

// MARK: - Rendering mode

/// Which visual language the chrome helpers render with on this device.
///
/// The decision is a pure function of the OS version so it can be unit
/// tested; the helpers below pair it with `#available` (the compiler needs
/// the availability check to call iOS 26 API at all).
enum AkifiGlassRendering: Equatable, Sendable {
    /// iOS 26+: system Liquid Glass (`glassEffect`, glass button styles).
    case liquidGlass
    /// iOS 18–25: classic materials and bordered button styles.
    case material

    /// First OS major version with Liquid Glass.
    static let liquidGlassMinimumMajorVersion = 26

    static func resolve(operatingSystemMajorVersion major: Int) -> AkifiGlassRendering {
        major >= liquidGlassMinimumMajorVersion ? .liquidGlass : .material
    }

    /// The mode of the running OS.
    static var current: AkifiGlassRendering {
        resolve(operatingSystemMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
}

// MARK: - Glass effect

extension View {
    /// Liquid Glass background in `shape` on iOS 26+, a material (or, when
    /// tinted, a solid tint fill) on earlier systems.
    ///
    /// - Parameters:
    ///   - shape: the glass outline (`Capsule()`, `Circle()`,
    ///     `RoundedRectangle(cornerRadius:style:)`).
    ///   - tint: colours the glass (use for one prominent control, e.g. the
    ///     «+» button). The fallback paints the shape with it so white
    ///     symbols on top stay legible.
    ///   - interactive: the glass reacts to touches (scale/shimmer) — only
    ///     for views that are themselves tappable.
    ///
    /// Reduce Transparency / Increase Contrast are honoured by the system
    /// for both glass and materials.
    @ViewBuilder
    func akifiGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Self.akifiGlassValue(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background {
                if let tint {
                    shape.fill(tint)
                } else {
                    shape.fill(.regularMaterial)
                }
            }
        }
    }

    /// Capsule glass — the common case for small floating controls.
    func akifiGlass(tint: Color? = nil, interactive: Bool = false) -> some View {
        akifiGlass(in: Capsule(), tint: tint, interactive: interactive)
    }

    /// `glassEffectID` on iOS 26+ (lets glass shapes inside one
    /// `AkifiGlassContainer` morph into each other); nothing before.
    @ViewBuilder
    func akifiGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    @available(iOS 26.0, *)
    fileprivate static func akifiGlassValue(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

// MARK: - Glass container

/// Groups glass shapes so they render together, blend when close and morph
/// (with `.akifiGlassID`) — `GlassEffectContainer` on iOS 26+. Before iOS 26
/// the content is returned unchanged: lay it out with your own stack inside,
/// exactly as you would inside `GlassEffectContainer`.
struct AkifiGlassContainer<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Buttons

/// The two call-to-action styles of the app. Use through
/// `.buttonStyle(.akifiPrimary)` / `.buttonStyle(.akifiSecondary)` (or
/// `AkifiButtonStyle.primary` / `.secondary`). Destructive buttons keep
/// `role: .destructive`; the role passes through to the system style.
struct AkifiButtonStyle: PrimitiveButtonStyle {
    enum Kind: Equatable, Sendable {
        /// The main action of a screen or form (one per screen).
        case primary
        /// Any other prominent action next to it.
        case secondary
    }

    /// The system style a kind resolves to — the testable half of the
    /// availability mapping.
    enum SystemStyle: Equatable, Sendable {
        case glassProminent, glass, borderedProminent, bordered
    }

    let kind: Kind

    static let primary = AkifiButtonStyle(kind: .primary)
    static let secondary = AkifiButtonStyle(kind: .secondary)

    static func systemStyle(for kind: Kind, rendering: AkifiGlassRendering) -> SystemStyle {
        switch (kind, rendering) {
        case (.primary, .liquidGlass): .glassProminent
        case (.secondary, .liquidGlass): .glass
        case (.primary, .material): .borderedProminent
        case (.secondary, .material): .bordered
        }
    }

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let button = Button(configuration)
        if #available(iOS 26.0, *) {
            switch kind {
            case .primary: button.buttonStyle(.glassProminent)
            case .secondary: button.buttonStyle(.glass)
            }
        } else {
            switch kind {
            case .primary: button.buttonStyle(.borderedProminent)
            case .secondary: button.buttonStyle(.bordered)
            }
        }
    }
}

extension PrimitiveButtonStyle where Self == AkifiButtonStyle {
    /// Primary call to action: `.glassProminent` on iOS 26+, `.borderedProminent` before.
    static var akifiPrimary: AkifiButtonStyle { .primary }
    /// Secondary action: `.glass` on iOS 26+, `.bordered` before.
    static var akifiSecondary: AkifiButtonStyle { .secondary }
}

extension View {
    /// A `Menu` whose label looks like the primary button (`.glassProminent`
    /// on iOS 26+, `.borderedProminent` before) — for a menu that is the
    /// main action of its row («Выбрать категорию» in «Новые оплаты»).
    @ViewBuilder
    func akifiPrimaryMenuButton() -> some View {
        if #available(iOS 26.0, *) {
            self.menuStyle(.button).buttonStyle(.glassProminent)
        } else {
            self.menuStyle(.button).buttonStyle(.borderedProminent)
        }
    }

    /// A `Menu` whose label looks like the secondary button (`.glass` on
    /// iOS 26+, `.bordered` before). A `Menu` ignores custom button styles
    /// such as `AkifiButtonStyle`, so it gets the system styles directly —
    /// use this when a menu sits next to `.akifiSecondary` buttons.
    @ViewBuilder
    func akifiSecondaryMenuButton() -> some View {
        if #available(iOS 26.0, *) {
            self.menuStyle(.button).buttonStyle(.glass)
        } else {
            self.menuStyle(.button).buttonStyle(.bordered)
        }
    }
}

// MARK: - Content cards (NOT glass)

/// Content card: `secondarySystemGroupedBackground` on a grouped screen
/// background, continuous corners, no shadow, no border. Cards are content —
/// never put glass on them.
struct CardStyle: ViewModifier {
    enum Size: Equatable, Sendable {
        /// Regular content card — 20 pt corners.
        case regular
        /// Small row-like card — 12 pt corners.
        case compact

        var cornerRadius: CGFloat {
            switch self {
            case .regular: 20
            case .compact: 12
            }
        }

        var defaultPadding: CGFloat {
            switch self {
            case .regular: 16
            case .compact: 12
            }
        }
    }

    var size: Size = .regular
    /// Inner padding; `nil` uses the size's default, `0` for edge-to-edge content.
    var padding: CGFloat?
    /// An identity colour washed over the card (the account cards on Home —
    /// Vladimir wants each account in its own colour, 2026-11-28). Still
    /// content, not glass: a light diagonal wash and a hairline in the
    /// colour, no shadow.
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        content
            .padding(padding ?? size.defaultPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Color(.secondarySystemGroupedBackground))
                    if let tint {
                        shape.fill(
                            LinearGradient(
                                colors: [tint.opacity(Self.tintWash.start), tint.opacity(Self.tintWash.end)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        shape.strokeBorder(tint.opacity(Self.tintStroke), lineWidth: 0.5)
                    }
                }
            }
            // Nested shapes (`ConcentricRectangle`, `.containerRelative`)
            // follow the card's corners.
            .containerShape(shape)
    }

    /// Wash opacities (top-leading → bottom-trailing), as on the pre-1.6 cards.
    static let tintWash: (start: Double, end: Double) = (0.10, 0.22)
    static let tintStroke: Double = 0.20
}

extension View {
    /// Wraps the view in the standard content card (see `CardStyle`).
    func akifiCard(_ size: CardStyle.Size = .regular, padding: CGFloat? = nil, tint: Color? = nil) -> some View {
        modifier(CardStyle(size: size, padding: padding, tint: tint))
    }
}

// MARK: - Floating banners

/// Small floating glass banner — above the «+» on the signed-in screens,
/// near the top on the signed-out ones (offline state, data problems, undo
/// toasts). A capsule while it fits one line; taller
/// content keeps 24 pt continuous corners so text never runs into the curve.
struct AkifiGlassBanner: ViewModifier {
    static let cornerRadius: CGFloat = 24
    static let defaultInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)

    /// Padding between the banner's edge and its content. Banners ending in
    /// a 44 pt icon button pass a smaller trailing inset — the button's own
    /// hit area already provides the spacing.
    var contentInsets: EdgeInsets = Self.defaultInsets

    func body(content: Content) -> some View {
        content
            .padding(contentInsets)
            .frame(minHeight: 44)
            .akifiGlass(in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
            .padding(.horizontal, AkifiChrome.screenEdgeInset)
    }
}

extension View {
    /// Styles the view as a floating glass banner (see `AkifiGlassBanner`).
    func akifiGlassBanner(contentInsets: EdgeInsets = AkifiGlassBanner.defaultInsets) -> some View {
        modifier(AkifiGlassBanner(contentInsets: contentInsets))
    }
}

// MARK: - Search

extension View {
    /// `.searchable` collapses into a toolbar search button that expands
    /// into the glass field when tapped (iOS 26+). Before iOS 26 the field
    /// stays in its usual place under the navigation bar.
    @ViewBuilder
    func akifiSearchToolbarMinimize() -> some View {
        if #available(iOS 26.0, *) {
            self.searchToolbarBehavior(.minimize)
        } else {
            self
        }
    }
}

// MARK: - Chrome metrics

/// Shared measurements of the floating chrome.
enum AkifiChrome {
    /// Horizontal inset of floating banners from the screen edges.
    static let screenEdgeInset: CGFloat = 16

    /// Distance of a top banner from the top safe-area edge on the
    /// signed-out screens (no navigation bar there). The signed-in banner
    /// stack sits at the bottom instead — see `bannerBottomInset`.
    static let bannerTopInset: CGFloat = 50

    /// Gap between the banner stack and the «+» under it.
    static let bannerGapAboveButton: CGFloat = 8
    /// Gap between the banner stack and the keyboard — room for a one-line
    /// field or composer resting on the keyboard.
    static let bannerGapAboveKeyboard: CGFloat = 72

    /// Bottom of the signed-in banner stack above the screen's bottom edge
    /// (UX audit, 2026-11-29: at the top it covered the large title). Just
    /// above the floating «+» whose bottom sits `buttonBottomInset` up —
    /// the stack never covers the button, the tab bar, a title or a toolbar.
    /// `buttonBottomInset` nil (keyboard up): measured from the keyboard.
    static func bannerBottomInset(buttonBottomInset: CGFloat?, buttonSize: CGFloat) -> CGFloat {
        guard let buttonBottomInset, buttonBottomInset.isFinite else { return bannerGapAboveKeyboard }
        return buttonBottomInset + buttonSize + bannerGapAboveButton
    }

    /// Trailing inset of the floating «+»: lines up with the trailing edge
    /// of the iOS 26 floating tab bar; the classic bar is edge to edge, so
    /// the standard margin is used there.
    static var floatingButtonTrailingInset: CGFloat {
        floatingButtonTrailingInset(for: .current)
    }

    static func floatingButtonTrailingInset(for rendering: AkifiGlassRendering) -> CGFloat {
        switch rendering {
        case .liquidGlass: 21
        case .material: 16
        }
    }

    /// Bottom room scrolling content needs so its last row can scroll clear
    /// of the floating «+» (button height + gap above the tab bar).
    static let floatingButtonClearance: CGFloat = 56 + 12 + 8

    /// Typical height of the tab bar region (bar + home indicator), used
    /// until the real one has been measured.
    static let estimatedTabBarRegionHeight: CGFloat = 83

    /// Distance from the screen's bottom edge to the bottom of a floating
    /// button that sits `gap` above the tab bar whose top edge is at
    /// `tabBarTop` (global coordinates). A missing or implausible
    /// measurement (at or below the screen bottom — a tab laid out without
    /// the bar) falls back to the estimated tab bar height.
    static func floatingButtonBottomInset(tabBarTop: CGFloat?, screenMaxY: CGFloat, gap: CGFloat) -> CGFloat {
        guard let tabBarTop, tabBarTop > 0, tabBarTop < screenMaxY else {
            return estimatedTabBarRegionHeight + gap
        }
        return screenMaxY - tabBarTop + gap
    }

    /// Bottom inset of a button of `buttonSize` centred on the minimised
    /// tab bar's round button (its centre at `buttonMidY`): the «+» moves
    /// down beside it while the bar is minimised. nil for a measurement
    /// that can't be a tab bar (off screen, or not near the bottom).
    static func floatingButtonBottomInset(besideMinimizedBarMidY buttonMidY: CGFloat, screenMaxY: CGFloat, buttonSize: CGFloat) -> CGFloat? {
        let fromBottom = screenMaxY - buttonMidY
        guard fromBottom > buttonSize / 2, fromBottom < 160 else { return nil }
        return fromBottom - buttonSize / 2
    }
}

// MARK: - Floating «+» clearance

extension View {
    /// Extra bottom room for scrolling content on screens the floating «+»
    /// hovers over (tab roots and everything pushed onto their stacks): the
    /// last row can scroll clear of the button. Replaces the old ~120 pt
    /// spacers — the system already insets for the tab bar itself.
    func akifiFloatingButtonClearance() -> some View {
        contentMargins(.bottom, AkifiChrome.floatingButtonClearance, for: .scrollContent)
    }
}

// MARK: - Tab bar

extension View {
    /// The tab bar shrinks while the user scrolls down (iOS 26+). No-op on
    /// earlier systems, whose tab bar doesn't minimise.
    @ViewBuilder
    func akifiTabBarMinimizeOnScroll() -> some View {
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

// MARK: - Scroll edge

extension View {
    /// iOS 26: the hard scroll-edge effect at `edge` — scrolled content stops
    /// showing through the bar (Home: the month card's large coloured sums
    /// under the collapsed title). Earlier systems have opaque-enough bars.
    @ViewBuilder
    func akifiHardScrollEdge(_ edge: VerticalEdge) -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.hard, for: edge == .top ? .top : .bottom)
        } else {
            self
        }
    }
}

// MARK: - Custom bars on a safe-area edge

extension View {
    /// Pins `content` to a safe-area edge as a bar (a bottom call to
    /// action, a filter row under the navigation bar). iOS 26+:
    /// `safeAreaBar` — no background of its own, content scrolls under it
    /// with the system scroll-edge effect, like the navigation bar. Earlier
    /// systems: `safeAreaInset` on the classic bar material, so scrolled
    /// content can't show through the controls.
    ///
    /// - Parameter hardEdge: a tall bar with several rows of text and
    ///   controls (a pinned filter header) needs the `.hard` scroll edge
    ///   effect on iOS 26 to stay legible; one row of buttons is fine with
    ///   the default soft edge.
    @ViewBuilder
    func akifiSafeAreaBar<Content: View>(
        edge: VerticalEdge,
        spacing: CGFloat? = nil,
        hardEdge: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: edge, spacing: spacing, content: content)
                .scrollEdgeEffectStyle(hardEdge ? .hard : .automatic, for: edge == .top ? .top : .bottom)
        } else {
            self.safeAreaInset(edge: edge, spacing: spacing) {
                content().background(.bar)
            }
        }
    }
}
