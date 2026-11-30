import SwiftUI

/// Flat MVP view of the financial skill tree. Groups nodes by `Track` and
/// shows lock/unlock status.
///
/// TODO (Phase 5 — "Skill Tree v2"):
/// - Canvas-based graph visualization with edges drawn between prerequisites
/// - Zoom/pan gesture
/// - Unlock animation when a new node is reached
/// - Progress ring on each node (e.g. streak30 at 22/30 days)
/// - Tap to deep-link into the relevant feature (budget, goal, streak)
///
/// For now this file is deliberately simple — a sectioned grid with lock
/// chrome. The engine is the source of truth.
struct SkillTreeView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var selectedNode: SkillNode?
    /// Savings goals live outside DataStore — loaded here so the goal
    /// nodes can unlock (they got `goals: []` and never did).
    @State private var goals: [SavingsGoal] = []
    /// The goals' fetch came back (or failed).
    @State private var goalsLoaded = false
    @ScaledMetric(relativeTo: .title2) private var nodeSize: CGFloat = 52

    private var dataStore: DataStore { appViewModel.dataStore }

    var body: some View {
        // Everything else is in memory; only the nodes the goals could
        // still unlock (and the count) wait for them — as placeholders,
        // not as «locked» that flips a moment later.
        let awaiting = goalsLoaded ? [] : SkillTreeEngine.nodesAwaitingGoals(engineInput)
        ScrollView {
            VStack(spacing: 24) {
                header(isCounting: !awaiting.isEmpty)
                ForEach(SkillNode.Track.allCases, id: \.self) { track in
                    trackSection(track: track, awaiting: awaiting)
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .background(Color(.systemGroupedBackground))
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "skills.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Read-only and non-critical: without goals the goal nodes just
            // stay locked, as before.
            if let loaded = try? await SavingsGoalRepository().fetchAll() {
                goals = loaded
            }
            goalsLoaded = true
        }
        .sheet(item: $selectedNode) { node in
            SkillNodeDetailSheet(node: node, isUnlocked: unlockedIds.contains(node.id))
                .presentationDetents([.medium])
        }
    }

    private var engineInput: SkillTreeEngine.Input {
        SkillTreeEngine.Input(
            transactions: dataStore.transactions,
            accounts: dataStore.accounts,
            categories: dataStore.categories,
            budgets: dataStore.budgets,
            subscriptions: dataStore.subscriptions,
            goals: goals,
            currentStreak: StreakTracker.currentStreak(from: dataStore.transactions),
            hasExportedReport: SkillTreeFlags.hasExportedPDF
        )
    }

    private var unlockedIds: Set<SkillNodeID> {
        // Engine call is cheap — <50 nodes, pure work — so no caching needed.
        // When this grows we can @State-cache + invalidate on data changes.
        return SkillTreeEngine.unlockedNodes(engineInput)
    }

    /// `isCounting`: the goals may still add to the count.
    private func header(isCounting: Bool) -> some View {
        let unlocked = unlockedIds.count
        let total = SkillNode.all.count
        let progress = total > 0 ? Double(unlocked) / Double(total) : 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(String(localized: "skills.header.title"))
                    .font(.headline)
                Spacer()
                Text("\(unlocked) / \(total)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .akifiSkeleton(isCounting)
            }
            // Redaction leaves a bar's fill as is: an empty track instead.
            ProgressView(value: isCounting ? 0 : progress)
                .tint(Color.accent)
                .akifiSkeleton(isCounting)
            Text(String(localized: "skills.header.subtitle"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .akifiCard()
    }

    private func trackSection(track: SkillNode.Track, awaiting: Set<SkillNodeID>) -> some View {
        let nodes = SkillNode.all.filter { $0.track == track }
        return VStack(alignment: .leading, spacing: 8) {
            Text(track.title)
                .font(.headline)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                      spacing: 12) {
                ForEach(nodes) { node in
                    Button {
                        selectedNode = node
                        HapticManager.light()
                    } label: {
                        nodeCard(node)
                    }
                    .buttonStyle(.plain)
                    .akifiSkeleton(awaiting.contains(node.id))
                }
            }
        }
    }

    private func nodeCard(_ node: SkillNode) -> some View {
        let unlocked = unlockedIds.contains(node.id)
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(unlocked ? Color.accent.opacity(0.15) : Color(.tertiarySystemFill))
                if unlocked {
                    Text(node.icon)
                        .font(.title2)
                } else {
                    Image(systemName: "lock.fill")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: nodeSize, height: nodeSize)
            Text(node.localizedTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(unlocked ? .primary : .secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity)
        .akifiCard(.compact, padding: 10)
        .opacity(unlocked ? 1 : 0.7)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Loading

extension SkillTreeEngine {
    /// While the savings goals load: the nodes they could still unlock —
    /// locked without goals, unlocked with one that meets every goal rule.
    /// Goals only ever add unlocks, so every other node already shows its
    /// final state.
    static func nodesAwaitingGoals(_ input: Input) -> Set<SkillNodeID> {
        let anyGoal = SavingsGoal(
            id: "skeleton", userId: "", name: "", icon: "", color: "",
            targetAmount: 1, currentAmount: 1, status: .completed
        )
        let withGoal = Input(
            transactions: input.transactions, accounts: input.accounts,
            categories: input.categories, budgets: input.budgets,
            subscriptions: input.subscriptions, goals: input.goals + [anyGoal],
            currentStreak: input.currentStreak, hasExportedReport: input.hasExportedReport
        )
        return unlockedNodes(withGoal).subtracting(unlockedNodes(input))
    }
}

// MARK: - Detail sheet

private struct SkillNodeDetailSheet: View {
    let node: SkillNode
    let isUnlocked: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(isUnlocked ? Color.accent.opacity(0.15) : Color(.tertiarySystemFill))
                if isUnlocked {
                    Text(node.icon).font(.largeTitle)
                } else {
                    Image(systemName: "lock.fill")
                        .font(.title.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 88, height: 88)
            .padding(.top, 28)
            .accessibilityHidden(true)

            Text(node.localizedTitle)
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Text(node.localizedDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if !isUnlocked && !node.prerequisites.isEmpty {
                let byId = SkillNode.byId
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "skills.prerequisites"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(node.prerequisites, id: \.self) { prereq in
                        if let p = byId[prereq] {
                            HStack(spacing: 6) {
                                Text(p.icon).font(.caption)
                                Text(p.localizedTitle).font(.caption)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 24)
            }

            Spacer()
        }
    }
}
