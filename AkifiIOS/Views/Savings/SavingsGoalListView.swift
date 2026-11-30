import SwiftUI

struct SavingsGoalListView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = SavingsViewModel()
    /// Asked before deleting (the long-press menu deleted at once).
    @State private var pendingDelete: SavingsGoal?

    private var dataStore: DataStore { appViewModel.dataStore }

    var body: some View {
        Group {
            if AkifiLoadState.showsSkeleton(hasLoaded: viewModel.hasLoaded, hasData: !viewModel.goals.isEmpty) {
                // Before the first answer: rows in the list's shape (it
                // briefly read «Нет целей», then a spinner).
                List {
                    Section(String(localized: "savings.active")) {
                        ForEach(0..<3, id: \.self) { _ in
                            AkifiSkeletonRows(count: 1)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            } else if viewModel.goals.isEmpty {
                EmptyStateView(
                    title: String(localized: "savings.noGoals"),
                    systemImage: "target",
                    description: String(localized: "savings.noGoals.description"),
                    actionTitle: String(localized: "common.create")
                ) {
                    viewModel.showForm = true
                }
            } else {
                List {
                    if !viewModel.activeGoals.isEmpty {
                        Section(String(localized: "savings.active")) {
                            ForEach(viewModel.activeGoals) { goal in
                                goalLink(goal)
                            }
                        }
                    }

                    // Completed goals open too — their history and «Изменить»
                    // (they used to be inert rows).
                    if !viewModel.completedGoals.isEmpty {
                        Section(String(localized: "savings.completed")) {
                            ForEach(viewModel.completedGoals) { goal in
                                goalLink(goal)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .akifiFloatingButtonClearance()
            }
        }
        .refreshable {
            await viewModel.load()
        }
        .navigationTitle(String(localized: "savings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    viewModel.showForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "savings.newGoal"))
            }
        }
        .task {
            // Contributions with a linked account go through DataStore's
            // offline queue instead of a bare insert (Y10).
            viewModel.dataStore = appViewModel.dataStore
            await viewModel.load()
        }
        .alert(
            String(localized: "common.error"),
            isPresented: Binding(
                get: { viewModel.error != nil },
                set: { if !$0 { viewModel.error = nil } }
            )
        ) {
            Button(String(localized: "common.ok"), role: .cancel) {}
        } message: {
            Text(viewModel.error ?? "")
        }
        .confirmationDialog(
            String(localized: "savings.delete.title"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { goal in
            Button(String(localized: "common.delete"), role: .destructive) {
                Task {
                    await viewModel.deleteGoal(goal)
                    if viewModel.error == nil { HapticManager.medium() } else { HapticManager.error() }
                }
            }
        } message: { goal in
            Text(String(localized: "savings.delete.message \(goal.name)"))
        }
        .sheet(isPresented: $viewModel.showForm) {
            SavingsGoalFormView(accounts: dataStore.accounts) { draft in
                try await viewModel.createGoal(
                    name: draft.name, icon: draft.icon, color: draft.color,
                    targetAmount: draft.targetAmount, deadline: draft.deadline,
                    accountId: draft.accountId, interest: draft.interest
                )
                AchievementCenter.shared.requestCheck(dataStore: dataStore)
            }
        }
    }

    // MARK: - Rows

    private func goalLink(_ goal: SavingsGoal) -> some View {
        NavigationLink {
            SavingsGoalDetailView(
                goal: goal,
                contributions: viewModel.contributions[goal.id] ?? [],
                progress: viewModel.progress(for: goal),
                daysRemaining: goal.status == .completed ? nil : viewModel.daysRemaining(for: goal),
                onContribute: { amount, type, note, counterId in
                    try await contribute(to: goal, amount: amount, type: type, note: note, counterId: counterId)
                },
                accounts: dataStore.accounts,
                onEdit: { draft in
                    try await viewModel.updateGoal(goal, draft: draft)
                }
            )
            .task(id: goal.id) {
                await viewModel.loadContributions(for: goal.id)
            }
        } label: {
            SavingsGoalCardView(
                goal: goal,
                progress: viewModel.progress(for: goal),
                daysRemaining: goal.status == .completed ? nil : viewModel.daysRemaining(for: goal)
            )
            .opacity(goal.status == .completed ? 0.7 : 1)
        }
        .contextMenu {
            Button(role: .destructive) {
                pendingDelete = goal
            } label: {
                Label(String(localized: "common.delete"), systemImage: "trash")
            }
        }
    }

    /// Records the contribution; reaching the target gets the celebration
    /// (one overlay at a time, `AchievementCenter`).
    private func contribute(
        to goal: SavingsGoal,
        amount: Int64,
        type: ContributionType,
        note: String?,
        counterId: String?
    ) async throws {
        let accounts = appViewModel.dataStore.accounts
        let before = viewModel.goals.first { $0.id == goal.id }?.currentAmount ?? goal.currentAmount
        try await viewModel.addContribution(
            goalId: goal.id,
            amount: amount,
            type: type,
            note: note,
            linkedAccount: goal.accountId.flatMap { id in accounts.first { $0.id == id } },
            counterAccount: counterId.flatMap { id in accounts.first { $0.id == id } },
            currencyManager: appViewModel.currencyManager
        )
        if let updated = viewModel.goals.first(where: { $0.id == goal.id }),
           SavingsViewModel.reachedTarget(before: before, after: updated.currentAmount, target: updated.targetAmount) {
            AchievementCenter.shared.enqueue(.goalReached(goalId: updated.id, name: updated.name, icon: updated.icon))
        }
        AchievementCenter.shared.requestCheck(dataStore: dataStore)
    }
}
