import SwiftUI

/// One achievement in the grid: the crafted badge (`AchievementBadgeArt` —
/// tier shape, category colour, glyph or a series' number), the name, and
/// under it the points once earned or how far along it is. Sits free on
/// the grouped background, no card around it (Quicken / GoHenry / Lyft
/// badge walls).
struct AchievementBadgeView: View {
    let achievement: Achievement
    let isUnlocked: Bool
    let progress: Double

    @ScaledMetric(relativeTo: .title) private var badgeSize: CGFloat = 80

    /// The art keeps a sane size at accessibility text sizes — the name
    /// and the caption grow, the badge stops.
    private var artSize: CGFloat { min(badgeSize, 112) }

    private var isHiddenSecret: Bool { achievement.isSecret && !isUnlocked }

    private var art: AchievementArt { AchievementArt(achievement) }

    private var progressLabel: String? {
        AchievementArt.progressLabel(
            progress: progress,
            conditionType: achievement.conditionType,
            conditionValue: achievement.conditionValue
        )
    }

    var body: some View {
        VStack(spacing: 6) {
            AchievementBadgeArt(
                art: art,
                look: isUnlocked ? .unlocked : (isHiddenSecret ? .hiddenSecret : .locked),
                size: artSize
            )
            .padding(.bottom, 2)

            Text(verbatim: isHiddenSecret ? "???" : achievement.localizedName)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(isUnlocked ? .primary : .secondary)

            footer
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: isHiddenSecret
                                 ? AchievementCategoryLabel.title(.secret)
                                 : achievement.localizedName))
        .accessibilityValue(Text(verbatim: accessibilityValue))
    }

    /// Points once earned; the bar with «3/7» while counting; the points
    /// it is worth, dimmed, when there is nothing to count. A secret keeps
    /// its value to itself. One caption line high in every case.
    private var footer: some View {
        ZStack {
            Text(verbatim: "+0").hidden()
            if isUnlocked {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(Color.tierGold)
                    Text(verbatim: "+\(achievement.points)")
                        .foregroundStyle(.secondary)
                }
            } else if isHiddenSecret {
                EmptyView()
            } else if let progressLabel {
                HStack(spacing: 5) {
                    AchievementProgressBar(value: progress, tint: art.body.mid.color)
                        .frame(width: artSize * 0.42, height: 4)
                    Text(verbatim: progressLabel)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            } else {
                Text(verbatim: "+\(achievement.points)")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
    }

    private var accessibilityValue: String {
        guard !isUnlocked else { return String(localized: "achievements.state.unlocked") }
        let state = String(localized: "achievements.state.locked")
        guard !isHiddenSecret, progress > 0 else { return state }
        let percent = AchievementArt.percent(progress)
        return state + ", " + String(localized: "achievements.detail.progress \(percent)")
    }
}

/// A thin capsule filled to `value` (0…1) — progress under a locked badge
/// and in its detail sheet.
struct AchievementProgressBar: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(max(value.isFinite ? value : 0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.systemFill))
                Capsule()
                    .fill(tint)
                    .frame(width: fraction > 0 ? max(proxy.size.height, proxy.size.width * fraction) : 0)
            }
        }
        .accessibilityHidden(true)
    }
}
