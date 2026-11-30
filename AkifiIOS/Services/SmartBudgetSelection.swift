import Foundation

/// The checkboxes of a «умные бюджеты» answer (`smart_budget_create`): which
/// proposed budget each «→» fact line stands for, and the action that
/// creates only the ticked ones.
///
/// Contract with `assistant-action`: a preview may carry `action_payload`;
/// the server previews and stores exactly that payload, and the confirm
/// executes the stored one. Without it the server takes the message's own
/// payload — every proposed budget. So the client sends a payload only when
/// the user unticked something.
enum SmartBudgetSelection {

    /// A proposed budget and the fact line that shows it.
    struct Row: Equatable, Sendable {
        let factIndex: Int
        let budgetIndex: Int
    }

    /// The budgets an action proposes (empty for any other action).
    static func budgets(of action: AssistantAction?) -> [SmartBudgetItem] {
        guard let action, action.type == .smartBudgetCreate else { return [] }
        return action.payload?.budgets ?? []
    }

    /// The smart-budget action of a message, if it has one.
    static func action(in actions: [AssistantAction]?) -> AssistantAction? {
        actions?.first { $0.type == .smartBudgetCreate }
    }

    /// Pairs each proposed budget with its fact line. The server writes one
    /// «→» line per budget, in the payload's order (plus a total without an
    /// arrow); when the counts differ, lines are matched by the category
    /// name they start with. Empty when not every budget finds its line —
    /// then nothing is selectable and the button creates all of them.
    static func rows(facts: [String]?, budgets: [SmartBudgetItem]) -> [Row] {
        guard let facts, !budgets.isEmpty else { return [] }
        let arrowLines = facts.indices.filter { facts[$0].contains("→") }

        if arrowLines.count == budgets.count {
            return zip(arrowLines, budgets.indices).map { Row(factIndex: $0, budgetIndex: $1) }
        }

        var used = Set<Int>()
        var rows: [Row] = []
        for (budgetIndex, budget) in budgets.enumerated() {
            guard let name = budget.categoryName?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
                  let factIndex = arrowLines.first(where: { !used.contains($0) && startsWithName(facts[$0], name) })
            else { return [] }
            used.insert(factIndex)
            rows.append(Row(factIndex: factIndex, budgetIndex: budgetIndex))
        }
        return rows
    }

    /// Everything is ticked until the user unticks it.
    static func defaultSelection(_ budgets: [SmartBudgetItem]) -> Set<Int> {
        Set(budgets.indices)
    }

    /// How many budgets the button creates.
    static func count(budgets: [SmartBudgetItem], selected: Set<Int>?) -> Int {
        guard let selected else { return budgets.count }
        return selected.intersection(budgets.indices).count
    }

    /// The payload to send with the preview: only the ticked budgets, or
    /// nil when every budget stays (the server's own payload is used then).
    static func payloadOverride(for action: AssistantAction, selected: Set<Int>?) -> ActionPayload? {
        let budgets = budgets(of: action)
        guard !budgets.isEmpty, let selected else { return nil }
        let kept = budgets.indices.filter { selected.contains($0) }.map { budgets[$0] }
        guard kept.count < budgets.count else { return nil }
        return ActionPayload(
            txIds: nil, category: nil, merchant: nil, minAmount: nil,
            amount: nil, type: nil, categoryId: nil, accountId: nil,
            description: nil, date: nil,
            budgetId: nil, categoryIds: nil, accountIds: nil,
            periodType: nil, budgetType: nil,
            goalId: nil, goalName: nil, targetAmount: nil,
            budgets: kept
        )
    }

    /// The action as the user narrowed it: the payload holds only the ticked
    /// budgets and the label says how many («Создать 2 бюджета»), so the
    /// confirmation sheet doesn't promise the original count.
    static func narrowed(_ action: AssistantAction, selected: Set<Int>?) -> AssistantAction {
        guard let override = payloadOverride(for: action, selected: selected) else { return action }
        let count = override.budgets?.count ?? 0
        return AssistantAction(
            type: action.type,
            label: String(localized: "assistant.createBudgets \(count)"),
            payload: override
        )
    }

    private static func startsWithName(_ fact: String, _ name: String) -> Bool {
        let line = fact.trimmingCharacters(in: .whitespaces).lowercased()
        let name = name.lowercased()
        return line.hasPrefix(name + ":") || line.hasPrefix("«" + name + "»")
    }
}
