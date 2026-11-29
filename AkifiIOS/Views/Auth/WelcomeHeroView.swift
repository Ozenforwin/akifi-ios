import SwiftUI
import UIKit

// The welcome screen's hero and its value-prop pages (2026-11-29
// redesign). Decorative pieces are built from the app's own parts — the
// account card look, quick-entry chips, a category donut — never
// screenshots, so they stay sharp, localised and in step with the app.

// MARK: - Hero

/// Аки in the middle, account cards and glass category chips floating
/// around him at different depths: each drifts slowly by its depth (a
/// parallax that needs no motion sensors), and they land one after
/// another when the screen appears. With Reduce Motion everything stands
/// still. Decorative: its type size is fixed so large text never makes the
/// pieces collide (the screen's real text scales).
struct WelcomeHeroView: View {
    var akiMood: AkiMood = .happy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    /// A floating piece: where it sits (unit coordinates of the hero), how
    /// far it drifts, its tilt.
    private struct Placement {
        let x, y: CGFloat
        let depth: CGFloat
        let tilt: Double
        let phase: Double
        var scale: CGFloat = 1
    }

    private enum Piece: Int, CaseIterable {
        case cardBack, cardRight, cardFront, chipCafe, chipTaxi, chipGroceries

        var placement: Placement {
            switch self {
            case .cardBack: Placement(x: 0.22, y: 0.18, depth: 0.6, tilt: -9, phase: 0.0)
            case .cardRight: Placement(x: 0.81, y: 0.44, depth: 1.0, tilt: 8, phase: 1.7)
            case .cardFront: Placement(x: 0.20, y: 0.80, depth: 0.8, tilt: 5, phase: 3.1, scale: 0.86)
            case .chipCafe: Placement(x: 0.80, y: 0.10, depth: 1.3, tilt: 4, phase: 0.9)
            case .chipTaxi: Placement(x: 0.13, y: 0.50, depth: 1.2, tilt: -5, phase: 2.4)
            case .chipGroceries: Placement(x: 0.78, y: 0.86, depth: 1.4, tilt: -3, phase: 4.0)
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if reduceMotion {
                scene(size: size, time: 0)
            } else {
                TimelineView(.animation(minimumInterval: WelcomeMotion.ambientFrameInterval)) { context in
                    scene(size: size, time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
        .onAppear {
            guard !landed else { return }
            if reduceMotion {
                landed = true
            } else {
                withAnimation(WelcomeMotion.spring) { landed = true }
            }
        }
    }

    private func scene(size: CGSize, time: TimeInterval) -> some View {
        let akiSize = min(size.height * 0.62, size.width * 0.46)
        return ZStack {
            // Behind Аки: the two back cards.
            piece(.cardBack, size: size, time: time) {
                WelcomeMiniAccountCard(name: String(localized: "welcome.hero.card.main"), icon: "💳", amount: String(localized: "welcome.hero.amount.main"), colorHex: "#60A5FA", texture: .waves)
            }
            piece(.cardRight, size: size, time: time) {
                WelcomeMiniAccountCard(name: String(localized: "welcome.hero.card.family"), icon: "🏠", amount: String(localized: "welcome.hero.amount.family"), colorHex: "#A78BFA", texture: .dots, isShared: true)
            }

            AkiAnimatedView(mood: akiMood)
                .frame(width: akiSize, height: akiSize)
                .position(x: size.width / 2, y: size.height * 0.54)
                .scaleEffect(landed ? 1 : 0.7)
                .opacity(landed ? 1 : 0)

            // In front of him: the cash card and the chips.
            piece(.cardFront, size: size, time: time) {
                WelcomeMiniAccountCard(name: String(localized: "welcome.hero.card.cash"), icon: "💵", amount: String(localized: "welcome.hero.amount.cash"), colorHex: "#34D399")
            }
            piece(.chipCafe, size: size, time: time) {
                WelcomeGlassChip(icon: "☕", title: String(localized: "welcome.hero.chip.cafe"))
            }
            piece(.chipTaxi, size: size, time: time) {
                WelcomeGlassChip(icon: "🚕", title: String(localized: "welcome.hero.chip.taxi"))
            }
            piece(.chipGroceries, size: size, time: time) {
                WelcomeGlassChip(icon: "🛒", title: String(localized: "welcome.hero.chip.groceries"))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func piece<Content: View>(_ piece: Piece, size: CGSize, time: TimeInterval, @ViewBuilder content: () -> Content) -> some View {
        let p = piece.placement
        let w = 2 * Double.pi / WelcomeMotion.floatPeriod
        let dx = 7 * p.depth * sin(time * w + p.phase)
        let dy = 9 * p.depth * cos(time * w * 0.8 + p.phase)
        let tilt = p.tilt + 1.5 * sin(time * w * 0.6 + p.phase)
        let delay = Double(piece.rawValue) * WelcomeMotion.entranceStagger
        return content()
            .scaleEffect(p.scale * (landed ? 1 : 0.6))
            .rotationEffect(.degrees(tilt))
            .opacity(landed ? 1 : 0)
            .position(x: size.width * p.x + dx, y: size.height * p.y + dy)
            .animation(reduceMotion ? nil : WelcomeMotion.spring.delay(delay), value: landed)
    }
}

// MARK: - Value-prop pages

/// Three short pages under the headline, each a live mini demo: the
/// quick-entry line typing «кофе 300» with the «Кафе» chip lighting up,
/// the category donut drawing itself, the shared family account. They
/// advance by themselves — not with Reduce Motion or VoiceOver (content
/// that moves on its own can't be read at one's own pace); a swipe or a
/// dot always works.
struct WelcomeValueProps: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page = 0
    /// Paused after the user swiped or tapped a dot.
    @State private var userTookOver = false

    static let pageCount = 3

    private var autoAdvances: Bool {
        !reduceMotion && !UIAccessibility.isVoiceOverRunning && !userTookOver
    }

    var body: some View {
        VStack(spacing: 6) {
            TabView(selection: pageBinding) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    pageView(index)
                        .padding(.horizontal, 24)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // The demo (fixed size) plus the caption, which grows with the
            // text size.
            .frame(height: typeSize.isAccessibilitySize ? 260 : 134)

            dots
        }
        .task(id: page) {
            guard autoAdvances else { return }
            try? await Task.sleep(for: WelcomeMotion.pageInterval)
            guard !Task.isCancelled, autoAdvances else { return }
            withAnimation(WelcomeMotion.spring) { page = (page + 1) % Self.pageCount }
        }
    }

    /// A swipe is the user's: the pages stop moving on their own.
    private var pageBinding: Binding<Int> {
        Binding(
            get: { page },
            set: { newValue in
                if newValue != page {
                    userTookOver = true
                    HapticManager.selection()
                }
                page = newValue
            }
        )
    }

    @ViewBuilder
    private func pageView(_ index: Int) -> some View {
        let active = index == page
        VStack(spacing: 10) {
            Group {
                switch index {
                case 0: QuickEntryDemo(isActive: active)
                case 1: DonutDemo(isActive: active)
                default: SharedAccountDemo(isActive: active)
                }
            }
            .frame(height: 98)
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)

            Text(caption(index))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ index: Int) -> String {
        switch index {
        case 0: String(localized: "welcome.page.quickEntry")
        case 1: String(localized: "welcome.page.analytics")
        default: String(localized: "welcome.page.shared")
        }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<Self.pageCount, id: \.self) { index in
                Button {
                    userTookOver = true
                    HapticManager.selection()
                    withAnimation(WelcomeMotion.spring) { page = index }
                } label: {
                    Capsule()
                        .fill(index == page ? Color.accent : Color.primary.opacity(0.22))
                        .frame(width: index == page ? 22 : 8, height: 8)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(WelcomeMotion.snappy, value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "welcome.pages.label"))
        .accessibilityValue(Text(String(format: String(localized: "welcome.pages.value"), page + 1, Self.pageCount)))
        .accessibilityAdjustableAction { direction in
            userTookOver = true
            switch direction {
            case .increment: page = min(page + 1, Self.pageCount - 1)
            case .decrement: page = max(page - 1, 0)
            @unknown default: break
            }
        }
    }
}

// MARK: Demo (a): quick entry

/// The quick-entry line typing «кофе 300», then the «Кафе» chip lighting
/// up — the sheet's own chip component.
private struct QuickEntryDemo: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typed = ""
    @State private var matched = false

    private var phrase: String { String(localized: "welcome.demo.phrase") }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accent)
                Text(verbatim: typed.isEmpty ? " " : typed)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Rectangle()
                    .fill(Color.accent)
                    .frame(width: 2, height: 22)
                    .opacity(matched ? 0 : 1)
                Spacer(minLength: 0)
                Image(systemName: "mic.fill")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .akifiGlass()

            HStack(spacing: 8) {
                QuickEntryChipLabel(icon: "☕", title: String(localized: "welcome.hero.chip.cafe"), isSelected: matched)
                    .scaleEffect(matched && !reduceMotion ? 1.06 : 1)
                QuickEntryChipLabel(icon: "🛒", title: String(localized: "welcome.hero.chip.groceries"), isSelected: false)
                QuickEntryChipLabel(icon: "🚕", title: String(localized: "welcome.hero.chip.taxi"), isSelected: false)
            }
            .animation(WelcomeMotion.snappy, value: matched)
        }
        .task(id: isActive) {
            guard isActive else { return }
            if reduceMotion {
                typed = phrase
                matched = true
                return
            }
            while !Task.isCancelled {
                typed = ""
                matched = false
                try? await Task.sleep(for: .milliseconds(400))
                for character in phrase {
                    if Task.isCancelled { return }
                    typed.append(character)
                    try? await Task.sleep(for: WelcomeMotion.demoTypingInterval)
                }
                matched = true
                try? await Task.sleep(for: .seconds(2.2))
            }
        }
    }
}

// MARK: Demo (b): donut

/// The category donut drawing itself round, with the three biggest
/// categories beside it.
private struct DonutDemo: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    private struct Slice {
        let icon: String
        let share: CGFloat
        let color: Color
    }

    private let slices = [
        Slice(icon: "🛒", share: 0.41, color: Color(hex: "#F472B6")),
        Slice(icon: "☕", share: 0.27, color: Color(hex: "#FB923C")),
        Slice(icon: "🚕", share: 0.19, color: Color(hex: "#FBBF24")),
        Slice(icon: "🎬", share: 0.13, color: Color(hex: "#A78BFA")),
    ]

    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 14)
                ForEach(slices.indices, id: \.self) { i in
                    let start = slices[..<i].reduce(0) { $0 + $1.share }
                    Circle()
                        .trim(from: start * progress, to: max(start * progress, (start + slices[i].share) * progress - 0.006))
                        .stroke(slices[i].color, style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 78, height: 78)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(slices.prefix(3).indices, id: \.self) { i in
                    HStack(spacing: 6) {
                        Circle().fill(slices[i].color).frame(width: 8, height: 8)
                        Text(verbatim: slices[i].icon)
                        Text(verbatim: "\(Int((slices[i].share * 100).rounded())) %")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                    .opacity(progress > 0.2 ? 1 : 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .akifiCard(.regular, padding: 0)
        .task(id: isActive) {
            guard isActive else { return }
            if reduceMotion {
                progress = 1
                return
            }
            progress = 0
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeOut(duration: 1.2)) { progress = 1 }
        }
    }
}

// MARK: Demo (c): shared account

/// The family account card with two members and a new entry by the other
/// one sliding in.
private struct SharedAccountDemo: View {
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsEntry = false

    var body: some View {
        HStack(spacing: 12) {
            WelcomeMiniAccountCard(name: String(localized: "welcome.hero.card.family"), icon: "🏠", amount: String(localized: "welcome.hero.amount.family"), colorHex: "#A78BFA", texture: .dots, isShared: true, width: 160)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: -8) {
                    avatar("А", color: "#60A5FA")
                    avatar("М", color: "#F67E6F")
                }
                HStack(spacing: 6) {
                    Text(verbatim: "🛒")
                    Text(String(localized: "welcome.demo.sharedEntry"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .akifiGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(showsEntry ? 1 : 0)
                .offset(x: showsEntry ? 0 : 24)
            }
            Spacer(minLength: 0)
        }
        .task(id: isActive) {
            guard isActive else { return }
            if reduceMotion {
                showsEntry = true
                return
            }
            showsEntry = false
            try? await Task.sleep(for: .milliseconds(600))
            withAnimation(WelcomeMotion.spring) { showsEntry = true }
        }
    }

    private func avatar(_ letter: String, color: String) -> some View {
        Text(verbatim: letter)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(Color(hex: color), in: Circle())
            .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 2) }
    }
}
