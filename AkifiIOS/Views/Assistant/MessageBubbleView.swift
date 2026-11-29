import SwiftUI
import UIKit

struct MessageBubbleView: View {
    let message: ChatMessage
    /// Ticked smart budgets (indices into the action's `budgets`).
    var selectedBudgets: Set<Int> = []
    /// This answer's action is being previewed or confirmed.
    var isActionBusy = false
    /// «Повторить» is available (no other question is pending).
    var canRetry = true
    var onAction: ((AssistantAction) -> Void)?
    var onRecommendedAction: ((RecommendedAction) -> Void)?
    var onThumbsUp: (() -> Void)?
    var onThumbsDown: (() -> Void)?
    var onToggleBudget: ((Int) -> Void)?
    var onRetry: (() -> Void)?

    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isUser: Bool { message.role == .user }

    private var smartBudgetAction: AssistantAction? {
        SmartBudgetSelection.action(in: message.actions)
    }

    private var proposedBudgets: [SmartBudgetItem] {
        SmartBudgetSelection.budgets(of: smartBudgetAction)
    }

    /// Fact line index → budget index, for the lines that get a checkbox.
    private var budgetRowByFact: [Int: Int] {
        let rows = SmartBudgetSelection.rows(facts: message.facts, budgets: proposedBudgets)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.factIndex, $0.budgetIndex) })
    }

    var body: some View {
        if isUser {
            userBubble
        } else {
            assistantBubble
        }
    }

    // MARK: - User Bubble

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack {
                Spacer(minLength: 80)
                Text(message.content)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if message.sendState != .sent {
                sendStateRow
            }
        }
    }

    /// Under a question that got no answer: why, and «Повторить» (below
    /// the reason at accessibility text sizes).
    private var sendStateRow: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return layout {
            Label {
                Text(sendStateText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: message.sendState == .stopped ? "stop.circle" : "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(message.sendState == .stopped ? Color.secondary : Color.expense)
            }
            .padding(.leading, 40)
            .frame(maxWidth: .infinity, alignment: .trailing)
            Button {
                onRetry?()
            } label: {
                Text(String(localized: "assistant.retry"))
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(Color.accent)
            .disabled(!canRetry)
        }
        .accessibilityElement(children: .combine)
    }

    private var sendStateText: String {
        switch message.sendState {
        case .sent: ""
        case .stopped: String(localized: "assistant.stopped")
        case .failed(let reason): reason
        }
    }

    // MARK: - Assistant Bubble

    private var assistantBubble: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Main text — block-based markdown rendering with proper spacing
            MarkdownBlockView(text: message.content)
                .textSelection(.enabled)

            // Facts
            if let facts = message.facts, !facts.isEmpty {
                factsSection(facts)
                    .padding(.top, 12)
            }

            // Evidence
            if let evidence = message.evidence, !evidence.isEmpty {
                EvidenceListView(evidence: evidence, confidence: message.confidence)
                    .padding(.top, 12)
            }

            // Explainability
            if let text = message.explainability, !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .italic()
                    .padding(.top, 8)
            }

            // An action runs once: after its result only the result shows.
            if let result = message.actionResult {
                actionResultView(result)
                    .padding(.top, 12)
            } else if let actions = message.actions?.filter({ $0.type.isExecutionAction }), !actions.isEmpty {
                actionButtons(actions)
                    .padding(.top, 12)
            }

            // Recommended navigation
            if let recommended = message.recommendedActions, !recommended.isEmpty {
                recommendedActions(recommended)
                    .padding(.top, 12)
            }

            footerRow
                .padding(.top, 6)
        }
        // The answer is content: a regular card on the grouped background.
        .akifiCard()
        .contextMenu {
            Button {
                copyAnswer()
            } label: {
                Label(String(localized: "assistant.copy"), systemImage: "doc.on.doc")
            }
        }
    }

    // MARK: - Facts

    @ViewBuilder
    private func factsSection(_ facts: [String]) -> some View {
        let checkboxRows = budgetRowByFact
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if let budgetIndex = checkboxRows[index] {
                    budgetCheckbox(fact, budgetIndex: budgetIndex)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\u{2022}")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(fact)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        factMetric(fact)
                    }
                }
            }
        }
    }

    private func budgetCheckbox(_ fact: String, budgetIndex: Int) -> some View {
        let isOn = selectedBudgets.contains(budgetIndex)
        return Button {
            HapticManager.selection()
            onToggleBudget?(budgetIndex)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundStyle(isOn ? Color.accent : Color.secondary)
                    .accessibilityHidden(true)
                Text(fact)
                    .font(.subheadline)
                    .foregroundStyle(isOn ? .primary : .secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(message.actionResult != nil || isActionBusy)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A bar for a level, an arrow for a change — coloured only when the
    /// line says whether it is good or bad news (`AssistantFactMetric`).
    @ViewBuilder
    private func factMetric(_ fact: String) -> some View {
        switch AssistantFactMetric.classify(fact) {
        case .level(let percent, let tone):
            ProgressView(value: percent, total: 100)
                .tint(color(for: tone))
                .frame(width: 60)
                .accessibilityHidden(true)
        case .change(_, let isUp, let tone) where tone != .neutral:
            Image(systemName: isUp ? "arrow.up.right" : "arrow.down.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(color(for: tone))
                .accessibilityHidden(true)
        default:
            EmptyView()
        }
    }

    private func color(for tone: AssistantFactMetric.Tone) -> Color {
        switch tone {
        case .good: .income
        case .warning: .warning
        case .bad: .expense
        case .neutral: .accent
        }
    }

    // MARK: - Action Buttons

    /// Executable actions: full-width glass capsules (system bordered
    /// capsules before iOS 26) in the accent colour. While the action is
    /// being previewed or confirmed the button shows progress and is off.
    private func actionButtons(_ actions: [AssistantAction]) -> some View {
        VStack(spacing: 8) {
            ForEach(actions) { action in
                Button {
                    onAction?(action)
                } label: {
                    Label {
                        Text(actionTitle(action))
                    } icon: {
                        if isActionBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "play.circle.fill")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.akifiSecondary)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(Color.accent)
                .disabled(isActionBusy || nothingTicked(action))
            }
        }
    }

    private func actionTitle(_ action: AssistantAction) -> String {
        guard action.type == .smartBudgetCreate, !proposedBudgets.isEmpty else { return action.label }
        let selection: Set<Int>? = budgetRowByFact.isEmpty ? nil : selectedBudgets
        let count = SmartBudgetSelection.count(budgets: proposedBudgets, selected: selection)
        return String(localized: "assistant.createBudgets \(count)")
    }

    private func nothingTicked(_ action: AssistantAction) -> Bool {
        action.type == .smartBudgetCreate && !budgetRowByFact.isEmpty && selectedBudgets.isEmpty
    }

    // MARK: - Recommended Actions

    /// Navigation suggestions: glass capsules in a row, stacked when they
    /// don't fit (no sideways scrolling inside the answer card).
    private func recommendedActions(_ recommended: [RecommendedAction]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                recommendedButtons(recommended)
            }
            VStack(alignment: .leading, spacing: 8) {
                recommendedButtons(recommended)
            }
        }
    }

    private func recommendedButtons(_ recommended: [RecommendedAction]) -> some View {
        ForEach(recommended) { rec in
            Button {
                onRecommendedAction?(rec)
            } label: {
                Label(rec.label, systemImage: "arrow.right.circle")
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.akifiSecondary)
            .buttonBorderShape(.capsule)
        }
    }

    // MARK: - Action Result

    private func actionResultView(_ result: ChatMessage.ActionResultState) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.subheadline)
                .accessibilityHidden(true)
            Text(result.message)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(result.success ? Color.income : Color.expense)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Footer: feedback and copy

    private var footerRow: some View {
        HStack(spacing: 4) {
            if message.requestId != nil {
                feedbackControls
            }
            Spacer(minLength: 0)
            Button {
                copyAnswer()
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? String(localized: "assistant.copied") : String(localized: "assistant.copy"))
            // 44 pt target; keep the symbol's visual edge on the card's text edge.
            .padding(.trailing, -12)
        }
    }

    @ViewBuilder
    private var feedbackControls: some View {
        if let feedback = message.feedback {
            HStack(spacing: 6) {
                Image(systemName: feedback > 0 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(String(localized: "feedback.thanks"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        } else {
            HStack(spacing: 4) {
                Button { onThumbsUp?() } label: {
                    Image(systemName: "hand.thumbsup")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "feedback.helpful"))

                Button { onThumbsDown?() } label: {
                    Image(systemName: "hand.thumbsdown")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "feedback.notHelpful"))
            }
            // 44 pt targets; keep the first symbol's visual edge on the text edge.
            .padding(.leading, -12)
        }
    }

    // MARK: - Copy

    private func copyAnswer() {
        UIPasteboard.general.string = AssistantCopyText.plain(message.content)
        HapticManager.light()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "assistant.copied"))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
