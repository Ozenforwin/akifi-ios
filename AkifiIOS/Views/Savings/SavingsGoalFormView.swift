import SwiftUI

struct SavingsGoalFormView: View {
    @Environment(\.dismiss) private var dismiss

    let accounts: [Account]
    let onSave: (GoalDraft) async throws -> Void
    let editingGoal: SavingsGoal?

    /// Everything the form collects (V7: the interest fields were collected
    /// and then dropped by a six-argument callback).
    struct GoalDraft: Equatable, Sendable {
        let name: String
        let icon: String
        let color: String
        let targetAmount: Int64
        let deadline: String?
        let accountId: String?
        let interest: SavingsViewModel.GoalInterest
    }

    @State private var name = ""
    @State private var targetAmountText = ""
    @State private var selectedIcon = "🎯"
    @State private var selectedColor = "#4ADE80"
    @State private var hasDeadline = false
    @State private var deadline = Date().addingTimeInterval(86400 * 90)
    @State private var selectedAccountId: String?
    @State private var interestRate = ""
    @State private var interestType = "annual"
    @State private var interestCompound = true
    @State private var showInterest = false
    @State private var isSaving = false
    @State private var saveError: String?

    private let icons = ["🎯", "🏠", "🚗", "✈️", "💻", "📱", "🎓", "💍", "🏥", "🎮",
                         "🏖️", "💰", "🎁", "📚", "🏋️", "🎵", "👶", "🐕", "💎", "🏦"]
    private let colors = ["#4ADE80", "#60A5FA", "#F472B6", "#FBBF24", "#A78BFA", "#FB923C",
                          "#34D399", "#F87171", "#38BDF8", "#C084FC", "#6366F1", "#EC4899",
                          "#14B8A6", "#EF4444", "#8B5CF6", "#06B6D4"]

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (DecimalInput.kopecks(targetAmountText) ?? 0) > 0
            && interestRateIsValid
    }

    /// Empty = no interest; otherwise 0…100 % (the DB CHECK).
    private var interestRateIsValid: Bool {
        let trimmed = interestRate.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        guard let rate = DecimalInput.parse(trimmed) else { return false }
        return rate >= 0 && rate <= 100
    }

    private var isEditing: Bool { editingGoal != nil }

    init(accounts: [Account], editingGoal: SavingsGoal? = nil, onSave: @escaping (GoalDraft) async throws -> Void) {
        self.accounts = accounts.moneyAccounts
        self.editingGoal = editingGoal
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "savings.goal")) {
                    TextField(String(localized: "common.name"), text: $name)
                    TextField(String(localized: "savings.targetAmount"), text: $targetAmountText)
                        .keyboardType(.decimalPad)
                }

                // Buttons with a selected state and 44 pt targets (they were
                // tap gestures on 30–40 pt shapes VoiceOver couldn't pick).
                Section(String(localized: "savings.icon")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(icons, id: \.self) { icon in
                            Button {
                                HapticManager.selection()
                                selectedIcon = icon
                            } label: {
                                Text(icon)
                                    .font(.title2)
                                    .frame(width: 44, height: 44)
                                    .background(selectedIcon == icon ? Color(hex: selectedColor).opacity(0.3) : .clear)
                                    .clipShape(Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedIcon == icon ? .isSelected : [])
                        }
                    }
                }

                Section(String(localized: "savings.color")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                            Button {
                                HapticManager.selection()
                                selectedColor = color
                            } label: {
                                Circle()
                                    .fill(Color(hex: color))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if selectedColor == color {
                                            Image(systemName: "checkmark")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "savings.color"))
                            .accessibilityValue(Text(verbatim: "\(index + 1)"))
                            .accessibilityAddTraits(selectedColor == color ? .isSelected : [])
                        }
                    }
                }

                Section(String(localized: "savings.deadline")) {
                    Toggle(String(localized: "savings.setDeadline"), isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker(String(localized: "common.date"), selection: $deadline, in: Date()..., displayedComponents: .date)
                    }
                }

                // Interest rate (collapsible)
                Section {
                    DisclosureGroup(String(localized: "savings.interest"), isExpanded: $showInterest) {
                        TextField(String(localized: "savings.interestRate"), text: $interestRate)
                            .keyboardType(.decimalPad)
                        Picker(String(localized: "savings.interestType"), selection: $interestType.withHaptic()) {
                            Text(String(localized: "savings.annual")).tag("annual")
                            Text(String(localized: "savings.monthly")).tag("monthly")
                        }
                        .pickerStyle(.segmented)
                        Toggle(String(localized: "savings.compound"), isOn: $interestCompound)
                    }
                }

                if !accounts.isEmpty {
                    Section(String(localized: "common.account")) {
                        Picker(String(localized: "savings.linkAccount"), selection: $selectedAccountId) {
                            Text(String(localized: "savings.notLinked")).tag(nil as String?)
                            ForEach(accounts) { account in
                                Text("\(account.icon) \(account.name)").tag(account.id as String?)
                            }
                        }
                    }
                }
            }
            // Editing: the goal's name («Редактировать цель» was cut off
            // between the toolbar buttons).
            .navigationTitle(editingGoal?.name ?? String(localized: "savings.newGoal"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? String(localized: "common.save") : String(localized: "common.create")) {
                        Task { await save() }
                    }
                    .disabled(!isValid || isSaving)
                }
            }
            .onAppear { prefill() }
            .errorAlert($saveError)
        }
    }

    private func prefill() {
        guard let goal = editingGoal else { return }
        name = goal.name
        targetAmountText = "\(goal.targetAmount.displayAmount)"
        selectedIcon = goal.icon
        selectedColor = goal.color
        selectedAccountId = goal.accountId
        if let dl = goal.deadline {
            hasDeadline = true
            deadline = AppDateFormatters.day(dl) ?? Date()
        }
        if let rate = goal.interestRate, rate > 0 {
            showInterest = true
            interestRate = "\(rate)"
            interestType = goal.interestType ?? "annual"
            interestCompound = goal.interestCompound ?? true
        }
    }

    private func save() async {
        // "1500,75" is 1500.75, not 1500 (`Decimal(string:)` stopped at the
        // comma) — V7.
        guard !isSaving, let amountCents = DecimalInput.kopecks(targetAmountText), amountCents > 0 else { return }
        isSaving = true
        defer { isSaving = false }
        let deadlineStr = hasDeadline ? AppDateFormatters.isoDate.string(from: deadline) : nil
        let rate = DecimalInput.parse(interestRate) ?? 0
        let draft = GoalDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            icon: selectedIcon,
            color: selectedColor,
            targetAmount: amountCents,
            deadline: deadlineStr,
            accountId: selectedAccountId,
            interest: SavingsViewModel.GoalInterest(
                rate: rate,
                type: interestType,
                compound: interestCompound
            )
        )
        do {
            try await onSave(draft)
        } catch {
            HapticManager.error()
            saveError = error.localizedDescription
            return
        }
        HapticManager.success()
        dismiss()
    }
}
