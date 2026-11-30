import SwiftUI

struct AchievementsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = AchievementsViewModel()
    /// What the phone measures now (`AchievementEvaluator`) — the rings
    /// were frozen at the last value a retired client wrote.
    @State private var localValues: [AchievementEvaluator.Metric: Double] = [:]
    @State private var selected: Achievement?

    /// Filter chips: words (they were emoji only — 🚀 🔥 📊 …).
    private let categories: [AchievementCategory?] = [nil] + AchievementCategory.allCases

    private var dataStore: DataStore { appViewModel.dataStore }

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
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                        ForEach(AchievementsViewModel.skeletonBadges) { badge in
                            AchievementBadgeView(achievement: badge, isUnlocked: false, progress: 0)
                        }
                    }
                    .akifiSkeleton(true)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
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
            goals: goals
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

/// What a badge is for: the condition (`localizedDescription`), progress
/// while locked, the date once unlocked. A locked badge used to explain
/// nothing.
struct AchievementDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let achievement: Achievement
    let isUnlocked: Bool
    let progress: Double
    let unlockedAt: String?

    @ScaledMetric(relativeTo: .largeTitle) private var medalSize: CGFloat = 88

    private var isHiddenSecret: Bool { achievement.isSecret && !isUnlocked }

    private var tierColor: Color {
        switch achievement.tier {
        case .bronze: Color(hex: "#D97706")
        case .silver: Color(hex: "#9CA3AF")
        case .gold: Color(hex: "#FBBF24")
        case .diamond: Color(hex: "#22D3EE")
        }
    }

    private var unlockedDate: String? {
        guard let unlockedAt, let date = AppDateFormatters.parseTimestamp(unlockedAt) else { return nil }
        return AppDateFormatters.displayDate.string(from: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(isUnlocked ? tierColor.opacity(0.15) : Color(.tertiarySystemFill))
                        if isUnlocked {
                            Circle().strokeBorder(tierColor, lineWidth: 2)
                            Text(achievement.icon)
                                .font(.largeTitle)
                        } else {
                            Image(systemName: achievement.isSecret ? "questionmark" : "lock.fill")
                                .font(.title)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: medalSize, height: medalSize)
                    .accessibilityHidden(true)

                    Text(isHiddenSecret ? "???" : achievement.localizedName)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)

                    Text(isHiddenSecret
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
                            ProgressView(value: progress)
                                .tint(tierColor)
                            Text(String(localized: "achievements.detail.progress \(Int((progress * 100).rounded(.down)))"))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }

                    Text(String(localized: "achievements.detail.points \(achievement.points)"))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tierColor)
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
    }
}
