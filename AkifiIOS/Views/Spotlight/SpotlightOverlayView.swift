import SwiftUI

struct SpotlightOverlayView: View {
    let manager: SpotlightManager

    /// Measured; placement waits for it (`SpotlightTooltipLayout`).
    @State private var tooltipHeight: CGFloat = 180

    var body: some View {
        if manager.isActive, let step = manager.currentStep {
            // The overlay's own size, not `UIScreen.main.bounds` (wrong in
            // split view / Stage Manager, deprecated). It ignores the safe
            // area, so its space is the window's — the targets report
            // global frames.
            GeometryReader { proxy in
                ZStack {
                    // Dimmed background with cutout
                    dimOverlay(step: step)

                    // A ring in the app's colour around what the step is about.
                    if let frame = manager.currentFrame {
                        RoundedRectangle(cornerRadius: step.cornerRadius + 3, style: .continuous)
                            .strokeBorder(Color.accent, lineWidth: 3)
                            .frame(width: frame.width + step.padding * 2 + 6, height: frame.height + step.padding * 2 + 6)
                            .position(x: frame.midX, y: frame.midY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    // Tooltip
                    if let frame = manager.currentFrame {
                        tooltipView(step: step, frame: frame, screen: proxy.size)
                            .transition(.opacity)
                    }
                }
            }
            .ignoresSafeArea()
            // VoiceOver stays inside the tour (its card) instead of
            // wandering into the dimmed app behind it.
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .animation(.easeInOut(duration: 0.35), value: manager.currentStepIndex)
        }
    }

    // MARK: - Dim + Cutout

    /// Blocks the app behind the tour. A tap moves on only when it lands on
    /// the highlighted element — a stray tap anywhere used to skip a step
    /// before it was read. The card's buttons move on, too.
    @ViewBuilder
    private func dimOverlay(step: SpotlightStep) -> some View {
        if let frame = manager.currentFrame {
            let cutout = frame.insetBy(dx: -step.padding, dy: -step.padding)
            Color.black.opacity(0.65)
                .reverseMask {
                    RoundedRectangle(cornerRadius: step.cornerRadius, style: .continuous)
                        .frame(width: cutout.width, height: cutout.height)
                        .position(x: cutout.midX, y: cutout.midY)
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .global) { location in
                    if cutout.contains(location) { advance() }
                }
                .accessibilityHidden(true)
        } else {
            Color.black.opacity(0.65)
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
        }
    }

    /// Next step — a light tick, and a success tap on the last one.
    private func advance() {
        HapticManager.play(manager.currentStepIndex + 1 < manager.totalSteps ? .light : .success)
        manager.next()
    }

    // MARK: - Tooltip

    private func tooltipView(step: SpotlightStep, frame: CGRect, screen: CGSize) -> some View {
        let width = min(screen.width - 32, SpotlightTooltipLayout.maxWidth)
        let isLast = manager.currentStepIndex == manager.totalSteps - 1

        return VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: String.LocalizationValue(step.titleKey)))
                .font(.headline)
                .foregroundStyle(.primary)

            Text(String(localized: String.LocalizationValue(step.descriptionKey)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Progress on its own line, the buttons under it — side by side
            // with ten dots «Пропустить» wrapped onto two lines (device,
            // 2026-11-29).
            HStack(spacing: 4) {
                ForEach(0..<manager.totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == manager.currentStepIndex ? Color.accent : Color.secondary.opacity(0.35))
                        .frame(width: i == manager.currentStepIndex ? 14 : 6, height: 6)
                }
            }
            .padding(.top, 4)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "\(manager.currentStepIndex + 1) / \(manager.totalSteps)"))

            HStack {
                Button(String(localized: "spotlight.skip")) {
                    manager.skip()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()

                Spacer(minLength: 12)

                Button(isLast ? String(localized: "spotlight.done") : String(localized: "spotlight.next")) {
                    advance()
                }
                .buttonStyle(.akifiPrimary)
                .buttonBorderShape(.capsule)
                .lineLimit(1)
                .fixedSize()
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .frame(width: width, alignment: .leading)
        // A content card over the dimmed screen — solid, no shadow, no
        // glass (overlays stay content, design doc §3).
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        // Its real height places it (a guessed 140 pt put a taller card
        // over the highlighted element — device, 2026-11-29).
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tooltipHeight = $0 }
        .position(
            x: min(max(width / 2 + 16, frame.midX), screen.width - width / 2 - 16),
            y: SpotlightTooltipLayout.centerY(
                highlight: frame.insetBy(dx: -(step.padding + 3), dy: -(step.padding + 3)),
                height: tooltipHeight,
                preferred: step.tooltipPosition,
                screenHeight: screen.height
            )
        )
    }
}

/// Where the tour's card goes: right under (or over) the highlighted
/// element and its ring, never on it while there is room. Pure,
/// unit-tested.
enum SpotlightTooltipLayout {
    static let maxWidth: CGFloat = 360
    static let gap: CGFloat = 14
    /// Status bar / navigation bar above, home indicator below.
    static let topMargin: CGFloat = 60
    static let bottomMargin: CGFloat = 40

    /// The card's centre y for a card of `height` next to `highlight`
    /// (already including the cut-out's padding and the ring).
    static func centerY(highlight: CGRect, height: CGFloat, preferred: TooltipPosition, screenHeight: CGFloat) -> CGFloat {
        let belowTop = highlight.maxY + gap
        let fitsBelow = belowTop + height <= screenHeight - bottomMargin
        let aboveBottom = highlight.minY - gap
        let fitsAbove = aboveBottom - height >= topMargin
        let below = belowTop + height / 2
        let above = aboveBottom - height / 2
        switch preferred {
        case .below:
            if fitsBelow { return below }
            if fitsAbove { return above }
        case .above:
            if fitsAbove { return above }
            if fitsBelow { return below }
        }
        // A highlight taller than the room around it: the card sits at the
        // bottom of the screen.
        return screenHeight - bottomMargin - height / 2
    }
}
