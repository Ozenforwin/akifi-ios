import SwiftUI

/// Home's streak card (1.6.5): the run, its freezes, and — when the day is
/// still open in the evening or a run just paused — one button that keeps or
/// returns it («Сегодня без трат» / «Вернуть серию»). Opens the streak
/// screen. What it says is `StreakCardContent`.
struct StreakBadgeView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var marking = false

    private var dataStore: DataStore { appViewModel.dataStore }
    private var noSpend: NoSpendDaysStore { NoSpendDaysStore.shared }

    @ScaledMetric(relativeTo: .body) private var iconTileSize: CGFloat = 36

    /// The flame's colour climbs with the streak — the tier is the meaning
    /// (one solid colour per tier; the old two-stop gradients were
    /// decoration).
    nonisolated static func tierColorHex(for streak: Int) -> String? {
        switch streak {
        case 30...: "#8B5CF6"
        case 14...: "#F97316"
        case 7...: "#F59E0B"
        case 3...: "#FBBF24"
        default: nil
        }
    }

    static let freezeColor = Color(hex: "#38A3E8")

    var body: some View {
        // Read here so a new entry or mark redraws the card.
        let _ = dataStore.transactions.count
        let _ = noSpend.days
        let now = Date()
        let content = StreakCardContent.make(
            streak: StreakTracker.state(dataStore: dataStore, now: now),
            hour: Calendar.current.component(.hour, from: now),
            today: SharedSnapshot.dayKey(for: now),
            noSpendDays: noSpend.days
        )
        Group {
            if let content {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink {
                        StreakDetailView()
                    } label: {
                        header(content)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(String(localized: "streak.card.hint"))

                    if let action = content.action {
                        actionButton(action)
                    }
                }
                .akifiCard()
            }
        }
        .task(id: dataStore.profile?.id) {
            await noSpend.refresh(userId: dataStore.profile?.id)
        }
    }

    // MARK: - Pieces

    private func header(_ content: StreakCardContent) -> some View {
        let tint = Self.tierColorHex(for: content.flameDays).map { Color(hex: $0) } ?? .gray
        let paused = content.title == .paused
        return HStack(spacing: 12) {
            Image(systemName: paused ? "snowflake" : "flame.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(paused ? Self.freezeColor : tint)
                .frame(width: iconTileSize, height: iconTileSize)
                .background((paused ? Self.freezeColor : tint).opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title(content.title))
                    .font(.subheadline.weight(.semibold))
                Text(line(content.line))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            if content.freezes > 0 {
                Label {
                    Text(verbatim: "\(content.freezes)")
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "snowflake")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Self.freezeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Self.freezeColor.opacity(0.12), in: Capsule())
                .accessibilityLabel(String(format: String(localized: "streak.freezes.a11y %lld"), content.freezes))
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func actionButton(_ action: StreakCardContent.Action) -> some View {
        Button {
            perform(action)
        } label: {
            Label(actionTitle(action), systemImage: "leaf.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.akifiSecondary)
        .controlSize(.regular)
        .disabled(marking)
    }

    private func perform(_ action: StreakCardContent.Action) {
        let user = dataStore.profile?.id
        let days: [String]
        switch action {
        case .markToday: days = [SharedSnapshot.dayKey(for: Date())]
        case .returnDays(let missed): days = missed
        }
        marking = true
        HapticManager.success()
        Task {
            for day in days { await noSpend.mark(day, userId: user) }
            marking = false
        }
    }

    // MARK: - Words

    private func title(_ title: StreakCardContent.Title) -> String {
        switch title {
        case .days(let n): String(format: String(localized: "streak.card.days %lld"), n)
        case .paused: String(localized: "streak.card.paused")
        case .fresh: String(localized: "streak.card.fresh")
        }
    }

    private func line(_ line: StreakCardContent.Line) -> String {
        switch line {
        case .noSpendToday: String(localized: "streak.line.noSpendToday")
        case .recordedToday: String(localized: "streak.line.recordedToday")
        case .frozen(let n): String(format: String(localized: "streak.line.frozen %lld"), n)
        case .waitingCovered: String(localized: "streak.line.waitingCovered")
        case .waiting: String(localized: "streak.line.waiting")
        case .paused(let run): String(format: String(localized: "streak.line.paused %lld"), run)
        case .fresh(let best): String(format: String(localized: "streak.line.fresh %lld"), best)
        }
    }

    private func actionTitle(_ action: StreakCardContent.Action) -> String {
        switch action {
        case .markToday: String(localized: "streak.action.markToday")
        case .returnDays(let days) where days.count == 1: String(localized: "streak.action.returnOne")
        case .returnDays(let days): String(format: String(localized: "streak.action.returnMany %lld"), days.count)
        }
    }
}
