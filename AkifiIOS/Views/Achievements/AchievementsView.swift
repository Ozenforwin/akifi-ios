import SwiftUI

struct AchievementsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = AchievementsViewModel()
    /// What the phone measures now (`AchievementEvaluator`) — the rings
    /// were frozen at the last value a retired client wrote.
    @State private var localValues: [AchievementEvaluator.Metric: Double] = [:]
    @State private var selected: Achievement?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Filter chips: words (they were emoji only — 🚀 🔥 📊 …).
    private let categories: [AchievementCategory?] = [nil] + AchievementCategory.allCases

    private var dataStore: DataStore { appViewModel.dataStore }

    /// Three badges a row; two at accessibility text sizes, where three
    /// names don't fit.
    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
            count: dynamicTypeSize.isAccessibilitySize ? 2 : 3
        )
    }

    var body: some View {
        let isSkeleton = !viewModel.hasLoaded
        ScrollView {
            VStack(spacing: 16) {
                // Level card — a skeleton until the first load: its
                // defaults read as «Уровень 1 · Новичок · 0 очков».
                levelCard
                    .akifiSkeleton(isSkeleton)

                // Skill tree entry point
                NavigationLink {
                    SkillTreeView()
                } label: {
                    skillTreeCard
                }
                .buttonStyle(.plain)

                // Category filter
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { category in
                            FilterChip(
                                title: category.map(AchievementCategoryLabel.title) ?? String(localized: "common.all"),
                                isSelected: viewModel.selectedCategory == category
                            ) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.selectedCategory = category
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.horizontal, -16)

                // Achievement grid — each badge opens what it takes.
                if isSkeleton {
                    LazyVGrid(columns: gridColumns, spacing: 18) {
                        ForEach(AchievementsViewModel.skeletonBadges) { badge in
                            AchievementBadgeView(achievement: badge, isUnlocked: false, progress: 0)
                        }
                    }
                    .akifiSkeleton(true)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 18) {
                        ForEach(viewModel.filteredAchievements) { achievement in
                            Button {
                                selected = achievement
                            } label: {
                                AchievementBadgeView(
                                    achievement: achievement,
                                    isUnlocked: viewModel.isUnlocked(achievement),
                                    progress: progress(for: achievement)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(String(localized: "achievements.badge.hint"))
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .background(Color(.systemGroupedBackground))
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "achievements.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load()
            await measure()
            AchievementCenter.shared.requestCheck(dataStore: dataStore)
        }
        .refreshable {
            await viewModel.load()
            await measure()
        }
        // A new unlock was just shown — the grid catches up.
        .onChange(of: AchievementCenter.shared.current?.id) { _, id in
            guard id?.hasPrefix("achievement-") == true else { return }
            Task { await viewModel.load() }
        }
        .sheet(item: $selected) { achievement in
            AchievementDetailSheet(
                achievement: achievement,
                isUnlocked: viewModel.isUnlocked(achievement),
                progress: progress(for: achievement),
                unlockedAt: viewModel.unlockedAt(achievement)
            )
            .presentationDetents([.medium, .large])
        }
    }

    private func progress(for achievement: Achievement) -> Double {
        AchievementEvaluator.displayProgress(
            stored: viewModel.progress(for: achievement),
            local: AchievementEvaluator.progress(of: achievement, values: localValues)
        )
    }

    private func measure() async {
        let goals = (try? await SavingsGoalRepository().fetchAll()) ?? []
        let userId = (try? await SupabaseManager.shared.currentUserId()) ?? dataStore.profile?.id ?? ""
        localValues = AchievementEvaluator.measure(AchievementEvaluator.Input(
            userId: userId,
            transactions: dataStore.transactions,
            accounts: dataStore.accounts,
            budgets: dataStore.budgets,
            goals: goals,
            noSpendDays: NoSpendDaysStore.shared.days
        ))
    }

    // MARK: - Skill Tree Card

    private var skillTreeCard: some View {
        HStack(spacing: 14) {
            SettingsIconTile(systemName: "tree.fill", color: .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "skills.entry.title"))
                    .font(.body.weight(.semibold))
                Text(String(localized: "skills.entry.subtitle"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .akifiCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Level Card

    private var levelCard: some View {
        let info = viewModel.levelInfo

        return VStack(spacing: 16) {
            HStack(alignment: .top) {
                // Level number with gradient
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "achievements.level"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(2)

                    Text("\(info.level)")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.accent)
                }
                .accessibilityElement(children: .combine)

                Spacer()

                // Stats
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(Color.tierGold)
                            .accessibilityHidden(true)
                        Text("\(info.currentXP)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                        Text(String(localized: "achievement.points"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)

                    HStack(spacing: 4) {
                        Image(systemName: "trophy.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accent)
                            .accessibilityHidden(true)
                        Text("\(viewModel.unlockedCount)/\(viewModel.achievements.count)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                    }
                }
            }

            // Level name
            Text(info.name)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Progress bar
            VStack(spacing: 4) {
                ProgressView(value: min(max(info.progress, 0), 1))
                    .tint(Color.accent)

                HStack {
                    Text("\(info.currentXP) XP")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Text("\(info.nextLevelXP) XP")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .akifiCard()
    }
}

// MARK: - Badge detail

/// What a badge is for: the badge large (it tilts into place and a shine
/// crosses it — once, and again on a tap; still under Reduce Motion), its
/// rank among the four tier shapes, the condition (`localizedDescription`),
/// progress while locked, the date once unlocked.
struct AchievementDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let achievement: Achievement
    let isUnlocked: Bool
    let progress: Double
    let unlockedAt: String?

    @ScaledMetric(relativeTo: .largeTitle) private var badgeSize: CGFloat = 148
    /// Each change plays the entrance once more.
    @State private var plays = 0

    /// The entrance, as keyframes: tilted and a little small, then it
    /// springs flat while a shine crosses it.
    private struct Entrance {
        var tilt: Double = 0
        var scale: CGFloat = 1
        var shine: CGFloat = -1
    }

    private var isHiddenSecret: Bool { achievement.isSecret && !isUnlocked }
    private var art: AchievementArt { AchievementArt(achievement) }

    private var unlockedDate: String? {
        guard let unlockedAt, let date = AppDateFormatters.parseTimestamp(unlockedAt) else { return nil }
        return AppDateFormatters.displayDate.string(from: date)
    }

    /// «3/7» beside the bar — only for a series; a one-off has the percent.
    private var countLabel: String? {
        guard (achievement.conditionValue ?? 0) > 1 else { return nil }
        return AchievementArt.progressLabel(
            progress: progress,
            conditionType: achievement.conditionType,
            conditionValue: achievement.conditionValue
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    KeyframeAnimator(initialValue: Entrance(), trigger: plays) { entrance in
                        AchievementBadgeArt(
                            art: art,
                            look: isUnlocked ? .unlocked : (isHiddenSecret ? .hiddenSecret : .locked),
                            size: min(badgeSize, 200),
                            shinePhase: isUnlocked ? entrance.shine : nil
                        )
                        .rotation3DEffect(.degrees(entrance.tilt), axis: (x: 0.15, y: 1, z: 0), perspective: 0.55)
                        .scaleEffect(entrance.scale)
                    } keyframes: { _ in
                        KeyframeTrack(\.tilt) {
                            LinearKeyframe(-26, duration: 0.001)
                            SpringKeyframe(0, duration: 1.1, spring: Spring(response: 0.75, dampingRatio: 0.58))
                        }
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(0.9, duration: 0.001)
                            SpringKeyframe(1, duration: 0.9, spring: Spring(response: 0.6, dampingRatio: 0.7))
                        }
                        KeyframeTrack(\.shine) {
                            LinearKeyframe(-1, duration: 0.3)
                            CubicKeyframe(1, duration: 0.95)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { present() }

                    AchievementTierLadder(tier: achievement.tier, isUnlocked: isUnlocked)
                        .padding(.bottom, 2)

                    Text(verbatim: isHiddenSecret ? "???" : achievement.localizedName)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)

                    Text(verbatim: isHiddenSecret
                         ? String(localized: "achievements.detail.secret")
                         : (achievement.localizedDescription ?? ""))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    if isUnlocked {
                        if let unlockedDate {
                            Label(String(localized: "achievements.detail.unlockedOn \(unlockedDate)"), systemImage: "checkmark.seal.fill")
                                .font(.subheadline)
                                .foregroundStyle(Color.income)
                        }
                    } else if !isHiddenSecret {
                        VStack(spacing: 6) {
                            AchievementProgressBar(value: progress, tint: art.body.mid.color)
                                .frame(height: 6)
                            HStack {
                                if let countLabel {
                                    Text(verbatim: countLabel)
                                        .fontWeight(.semibold)
                                }
                                Spacer(minLength: 8)
                                Text(String(localized: "achievements.detail.progress \(AchievementArt.percent(progress))"))
                            }
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 300)
                        .accessibilityElement(children: .combine)
                    }

                    Label {
                        Text(String(localized: "achievements.detail.points \(achievement.points)"))
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "star.fill")
                            .foregroundStyle(Color.tierGold)
                    }
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) { dismiss() }
                }
            }
        }
        .onAppear { present() }
    }

    /// The badge tilts in and settles; an earned one gets a shine. Nothing
    /// moves under Reduce Motion.
    private func present() {
        guard !reduceMotion else { return }
        plays += 1
    }
}
