import SwiftUI

/// Shows whichever celebration `AchievementCenter` has on screen.
struct CelebrationOverlay: View {
    let celebration: Celebration
    let onDismiss: () -> Void

    var body: some View {
        switch celebration {
        case .achievement(let achievement):
            LevelUpView(achievement: achievement, onDismiss: onDismiss)
        case .goalReached(_, let name, let icon):
            LevelUpView(
                achievementName: name,
                points: 0,
                icon: icon,
                tier: "gold",
                headline: String(localized: "savings.goalReached.title"),
                onDismiss: onDismiss
            )
        case .streak(let days):
            StreakMilestoneView(info: StreakTracker.info(for: days), onDismiss: onDismiss)
        }
    }
}

struct LevelUpView: View {
    let achievementName: String
    /// 0 hides the «+N» line (a reached goal earns no points).
    let points: Int
    let icon: String
    let tier: String
    /// The caption over the name — «Достижение получено» by default.
    let headline: String
    /// The achievement's badge (`AchievementBadgeArt`); nil draws the
    /// emoji medal (a reached savings goal).
    let art: AchievementArt?
    let onDismiss: () -> Void

    @State private var showCard = false
    @State private var showParticles = false
    @State private var iconScale: CGFloat = 0.1
    @State private var pointsDisplayed = 0
    /// −1 → 1: one shine across the badge once it has landed.
    @State private var shinePhase: CGFloat = -1
    /// `onDismiss` runs once — the old uncancelled 5 s timer fired it a
    /// second time after a tap, closing the NEXT celebration.
    @State private var isDismissing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @ScaledMetric(relativeTo: .largeTitle) private var medalSize: CGFloat = 100

    private let particles = ["🎉", "🏆", "⭐", "💰", "🎯", "💎", "🔥", "✨", "🥇", "💫", "🌟", "🎊"]

    init(
        achievementName: String,
        points: Int,
        icon: String,
        tier: String = "bronze",
        headline: String = String(localized: "achievement.unlocked"),
        art: AchievementArt? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.achievementName = achievementName
        self.points = points
        self.icon = icon
        self.tier = tier
        self.headline = headline
        self.art = art
        self.onDismiss = onDismiss
    }

    /// An unlocked achievement, with its badge.
    init(achievement: Achievement, onDismiss: @escaping () -> Void) {
        self.init(
            achievementName: achievement.localizedName,
            points: achievement.points,
            icon: achievement.icon,
            tier: achievement.tier.rawValue,
            art: AchievementArt(achievement),
            onDismiss: onDismiss
        )
    }

    /// Tier colour of the medal — meaning (bronze … diamond), flat.
    private var tierColor: Color {
        switch tier {
        case "gold": return Color(hex: "#FBBF24")
        case "silver": return Color(hex: "#9CA3AF")
        case "diamond": return Color(hex: "#22D3EE")
        default: return Color(hex: "#D97706")
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { dismissAnim() }

            // Particles (skipped with Reduce Motion)
            if showParticles && !reduceMotion {
                ForEach(0..<particles.count, id: \.self) { i in
                    EmojiParticle(emoji: particles[i], index: i)
                }
            }

            // Card — content over a dimmed screen: solid, no glass, no
            // shadow (design doc §3, celebration overlays).
            if showCard {
                VStack(spacing: 0) {
                    Group {
                        if let art {
                            AchievementBadgeArt(
                                art: art,
                                size: medalSize * 1.2,
                                shinePhase: reduceMotion ? nil : shinePhase
                            )
                        } else {
                            ZStack {
                                Circle()
                                    .fill(tierColor)
                                Text(icon)
                                    .font(.largeTitle)
                            }
                            .frame(width: medalSize, height: medalSize)
                        }
                    }
                    .scaleEffect(iconScale)
                    .accessibilityHidden(true)

                    Text(headline)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.readableText(tierColor))
                        .textCase(.uppercase)
                        .tracking(2)
                        .padding(.top, 16)

                    Text(achievementName)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                        .padding(.horizontal, 24)

                    if points > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.subheadline)
                                .foregroundStyle(tierColor)
                            Text("+\(pointsDisplayed)")
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.readableText(tierColor))
                        }
                        .padding(.top, 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "+\(points) \(String(localized: "achievement.points"))"))
                    }

                    Button { dismissAnim() } label: {
                        Text(String(localized: "achievement.great"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.akifiPrimary)
                    .controlSize(.large)
                    .padding(.top, 24)
                    .padding(.horizontal, 24)
                }
                .padding(.vertical, 32)
                .frame(maxWidth: 320)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 28, style: .continuous)
                )
                .padding(.horizontal, 24)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.8)),
                    removal: .opacity.combined(with: .scale(scale: 0.9))
                ))
            }
        }
        .onAppear {
            HapticManager.success()

            if reduceMotion {
                // A fade, no spring, no growing medal.
                withAnimation(.easeOut(duration: 0.2)) { showCard = true }
                iconScale = 1.0
            } else {
                withAnimation(.spring(duration: 0.6, bounce: 0.3)) { showCard = true }
                withAnimation(.spring(duration: 0.8, bounce: 0.4).delay(0.2)) { iconScale = 1.0 }
                withAnimation(.easeInOut(duration: 1.0).delay(0.8)) { shinePhase = 1 }
            }
            withAnimation(.spring(duration: 0.5).delay(0.1)) { showParticles = true }
        }
        // Timers are tasks: cancelled with the view, so nothing fires into
        // the next celebration.
        .task {
            // Count-up
            guard points > 0, !reduceMotion else {
                pointsDisplayed = points
                return
            }
            let steps = min(points, 30)
            try? await Task.sleep(for: .milliseconds(500))
            for i in 0...steps {
                guard !Task.isCancelled else { return }
                pointsDisplayed = Int(Double(points) * Double(i) / Double(steps))
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        .task {
            // VoiceOver users close it themselves (it went away mid-reading).
            guard !voiceOverEnabled else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            dismissAnim()
        }
    }

    private func dismissAnim() {
        guard !isDismissing else { return }
        isDismissing = true
        withAnimation(.easeOut(duration: 0.3)) { showCard = false; showParticles = false }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            onDismiss()
        }
    }
}

// MARK: - Emoji Particle

private struct EmojiParticle: View {
    let emoji: String
    let index: Int
    @State private var offset: CGSize = .zero
    @State private var opacity: Double = 1
    @State private var rotation: Double = 0

    var body: some View {
        Text(emoji)
            .font(.system(size: CGFloat.random(in: 24...40)))
            .accessibilityHidden(true)
            .offset(offset)
            .opacity(opacity)
            .rotationEffect(.degrees(rotation))
            .onAppear {
                let angle = Double(index) * (360.0 / 12.0) * .pi / 180
                let radius = CGFloat.random(in: 140...250)
                withAnimation(.easeOut(duration: Double.random(in: 1.2...2.0)).delay(Double(index) * 0.05)) {
                    offset = CGSize(width: cos(angle) * radius, height: sin(angle) * radius - 100)
                    opacity = 0
                    rotation = Double.random(in: -180...180)
                }
            }
    }
}
