import SwiftUI

/// The streak screen (1.6.5), opened from Home's card: the run and the
/// record, the last two weeks day by day, the freezes and how the next one
/// is earned, «день без трат» for today, and the short rules. A mistaken
/// «без трат» mark for today can be taken back here.
struct StreakDetailView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var busy = false

    private var dataStore: DataStore { appViewModel.dataStore }
    private var noSpend: NoSpendDaysStore { NoSpendDaysStore.shared }

    var body: some View {
        let _ = dataStore.transactions.count
        let _ = noSpend.days
        let now = Date()
        let today = SharedSnapshot.dayKey(for: now)
        let history = StreakTracker.history(dataStore: dataStore, now: now)
        let streak = AkiStreak.resolve(history, on: now)
        let counted = StreakTracker.countedDays(
            transactions: dataStore.transactions, userId: dataStore.profile?.id, noSpendDays: noSpend.days
        )
        let frozen = Set(history.frozenDays).union(streak.frozenSinceLast)

        ScrollView {
            VStack(spacing: 16) {
                hero(streak: streak, best: StreakTracker.best(history))
                twoWeeks(counted: counted, frozen: frozen, today: today, now: now)
                freezes(streak: streak, history: history)
                noSpendCard(streak: streak, today: today, counted: counted)
                rules
                NavigationLink {
                    AchievementsView()
                } label: {
                    HStack {
                        Label(String(localized: "achievements.title"), systemImage: "trophy.fill")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .akifiCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "streak.screen.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await noSpend.refresh(userId: dataStore.profile?.id) }
    }

    // MARK: - Hero

    private func hero(streak: AkiStreak, best: Int) -> some View {
        let paused = streak.brokenRun > 0
        let shown = paused ? streak.brokenRun : streak.days
        let tint = StreakBadgeView.tierColorHex(for: shown).map { Color(hex: $0) } ?? .orange
        return VStack(spacing: 6) {
            Image(systemName: paused ? "snowflake" : "flame.fill")
                .font(.largeTitle.weight(.semibold))
                .imageScale(.large)
                .foregroundStyle(paused ? StreakBadgeView.freezeColor : tint)
                .symbolEffect(.bounce, value: streak.days)
                .accessibilityHidden(true)
            Text(verbatim: "\(shown)")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(paused ? String(localized: "streak.card.paused") : Self.inRowCaption(shown))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            if best > 0 {
                Text(String(format: String(localized: "streak.hero.best %lld"), best))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// «дней подряд» under the big number: the plural phrase («11 дней
    /// подряд», «11 days in a row») without its leading number — a plural
    /// string must contain the number, so there is no separate key.
    static func inRowCaption(_ n: Int) -> String {
        let full = String(format: String(localized: "streak.card.days %lld"), n)
        guard let range = full.range(of: "\(n)", options: .anchored) else { return full }
        return full[range.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Two weeks

    private func twoWeeks(counted: Set<String>, frozen: Set<String>, today: String, now: Date) -> some View {
        let cal = SharedSnapshot.dayCalendar
        let start = cal.startOfDay(for: now)
        let keys: [(String, Date)] = (0..<14).reversed().compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: start) else { return nil }
            return (SharedSnapshot.dayKey(for: d, calendar: cal), d)
        }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        return VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "streak.twoWeeks.title"))
                .font(.subheadline.weight(.semibold))
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(keys, id: \.0) { key, date in
                    VStack(spacing: 4) {
                        Text(date, format: .dateTime.weekday(.narrow))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        dayDot(counted: counted.contains(key), frozen: frozen.contains(key), today: key == today)
                    }
                }
            }
            HStack(spacing: 14) {
                legend(color: .orange, symbol: "checkmark", text: String(localized: "streak.legend.counted"))
                legend(color: StreakBadgeView.freezeColor, symbol: "snowflake", text: String(localized: "streak.legend.frozen"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .akifiCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(localized: "streak.twoWeeks.a11y %lld %lld"),
                                   keys.filter { counted.contains($0.0) }.count,
                                   keys.filter { frozen.contains($0.0) }.count))
    }

    @ViewBuilder
    private func dayDot(counted: Bool, frozen: Bool, today: Bool) -> some View {
        ZStack {
            if counted {
                Circle().fill(Color.orange)
                Image(systemName: "checkmark").font(.caption.weight(.black)).foregroundStyle(.white)
            } else if frozen {
                Circle().fill(StreakBadgeView.freezeColor)
                Image(systemName: "snowflake").font(.caption.weight(.black)).foregroundStyle(.white)
            } else if today {
                Circle().strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            } else {
                Circle().fill(Color(.tertiarySystemFill))
            }
        }
        .frame(width: 30, height: 30)
    }

    private func legend(color: Color, symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2.weight(.black))
                .imageScale(.small)
                .foregroundStyle(.white)
                .frame(width: 14, height: 14)
                .background(color, in: Circle())
            Text(text)
        }
    }

    // MARK: - Freezes

    private func freezes(streak: AkiStreak, history: StreakHistory) -> some View {
        let left = StreakRules.daysPerFreeze - history.towardsFreeze
        let full = streak.freezes >= StreakRules.maxFreezes
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "streak.freezes.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(0..<StreakRules.maxFreezes, id: \.self) { i in
                        Image(systemName: "snowflake")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(i < streak.freezes ? StreakBadgeView.freezeColor : Color(.tertiaryLabel))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: String(localized: "streak.freezes.a11y %lld"), streak.freezes))
            }
            Text(String(localized: "streak.freezes.body"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !full {
                ProgressView(value: Double(history.towardsFreeze), total: Double(StreakRules.daysPerFreeze))
                    .tint(StreakBadgeView.freezeColor)
                Text(String(format: String(localized: "streak.freezes.next %lld"), left))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "streak.freezes.full"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .akifiCard()
    }

    // MARK: - «День без трат»

    @ViewBuilder
    private func noSpendCard(streak: AkiStreak, today: String, counted: Set<String>) -> some View {
        let markedToday = noSpend.days.contains(today)
        let user = dataStore.profile?.id
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "streak.noSpend.title"), systemImage: "leaf.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
            Text(String(localized: "streak.noSpend.body"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !streak.returnable.isEmpty {
                Button {
                    mark(streak.returnable, user: user)
                } label: {
                    Text(streak.returnable.count == 1
                         ? String(localized: "streak.action.returnOne")
                         : String(format: String(localized: "streak.action.returnMany %lld"), streak.returnable.count))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiPrimary)
                .disabled(busy)
                Text(String(localized: "streak.noSpend.backfill"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if markedToday {
                HStack {
                    Label(String(localized: "streak.line.noSpendToday"), systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.green)
                    Spacer()
                    Button(String(localized: "streak.noSpend.undo")) {
                        busy = true
                        Task {
                            await noSpend.unmark(today)
                            busy = false
                        }
                    }
                    .font(.footnote)
                    .disabled(busy)
                }
            } else if !counted.contains(today) {
                Button {
                    mark([today], user: user)
                } label: {
                    Text(String(localized: "streak.action.markToday"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)
                .disabled(busy)
            }
        }
        .akifiCard()
    }

    private func mark(_ days: [String], user: String?) {
        busy = true
        HapticManager.success()
        Task {
            for day in days { await noSpend.mark(day, userId: user) }
            busy = false
        }
    }

    // MARK: - Rules

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "streak.rules.title"))
                .font(.subheadline.weight(.semibold))
            ForEach(["streak.rules.count", "streak.rules.freeze", "streak.rules.return", "streak.rules.today"], id: \.self) { key in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "•").foregroundStyle(.secondary)
                    Text(String(localized: String.LocalizationValue(key)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .akifiCard()
    }
}
