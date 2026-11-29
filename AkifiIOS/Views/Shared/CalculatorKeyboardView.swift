import SwiftUI

/// The amount keypad of the forms (transaction, transfer, budget). «OK»
/// commits the expression («1500+250» → «1 750») and hands the result to
/// `onComplete` — a form then folds the keypad away. Key haptics go
/// through `HapticManager` (Settings → «Вибрация»).
struct CalculatorKeyboardView: View {
    @Bindable var state: CalculatorState
    var onComplete: ((Decimal) -> Void)?

    private let spacing: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            // Display
            VStack(alignment: .trailing, spacing: 4) {
                if state.hasExpression {
                    Text(CalculatorDisplay.grouped(state.expression))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(CalculatorDisplay.grouped(state.displayValue))
                    .font(.system(.largeTitle, design: .rounded, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            // Keyboard grid
            VStack(spacing: spacing) {
                // Row 1: C, ⌫, ÷, ×
                HStack(spacing: spacing) {
                    calcButton("C", style: .destructive, label: String(localized: "calculator.clear")) { state.handleClear() }
                    calcButton("⌫", style: .action, label: String(localized: "calculator.backspace")) { state.handleBackspace() }
                    calcButton("÷", style: .operator) { state.handleOperator(.divide) }
                    calcButton("×", style: .operator) { state.handleOperator(.multiply) }
                }

                // Row 2: 7, 8, 9, −
                HStack(spacing: spacing) {
                    calcButton("7", style: .digit) { state.handleDigit("7") }
                    calcButton("8", style: .digit) { state.handleDigit("8") }
                    calcButton("9", style: .digit) { state.handleDigit("9") }
                    calcButton("−", style: .operator) { state.handleOperator(.subtract) }
                }

                // Row 3: 4, 5, 6, +
                HStack(spacing: spacing) {
                    calcButton("4", style: .digit) { state.handleDigit("4") }
                    calcButton("5", style: .digit) { state.handleDigit("5") }
                    calcButton("6", style: .digit) { state.handleDigit("6") }
                    calcButton("+", style: .operator) { state.handleOperator(.add) }
                }

                // Row 4: 1, 2, 3, =
                HStack(spacing: spacing) {
                    calcButton("1", style: .digit) { state.handleDigit("1") }
                    calcButton("2", style: .digit) { state.handleDigit("2") }
                    calcButton("3", style: .digit) { state.handleDigit("3") }
                    calcButton("=", style: .equals) { state.handleEquals() }
                }

                // Row 5: 00, 0, comma, OK
                HStack(spacing: spacing) {
                    calcButton("00", style: .digit) { state.handleDigit("00") }
                    calcButton("0", style: .digit) { state.handleDigit("0") }
                    calcButton(",", style: .digit) { state.handleDecimal() }
                    calcButton("OK", style: .confirm) { commit() }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// «OK»: the expression's result becomes the amount. Nothing typed (or
    /// an expression that doesn't compute, «5÷0») keeps the keypad open.
    private func commit() {
        state.handleEquals()
        guard let result = state.getResult() else { return }
        onComplete?(result)
    }

    /// `label`: what VoiceOver says for a symbol key («C», «⌫»).
    private func calcButton(_ title: String, style: CalcButtonStyle, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            // One haptic per key, through the app's switch.
            HapticManager.play(style == .equals || style == .confirm ? .medium : .light)
            action()
        } label: {
            Text(title)
                .font(.system(style == .confirm ? .headline : .title3, design: .rounded, weight: style.fontWeight))
                .foregroundStyle(style.foregroundColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(style.backgroundColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(CalcButtonPressStyle())
        .accessibilityLabel(label.map { Text($0) } ?? Text(verbatim: title))
    }
}

/// The keypad folded after «OK»: the amount (in threes) on the keypad's
/// own plate; a tap opens the keypad again.
struct FoldedAmountRow: View {
    let text: String
    let onEdit: () -> Void

    var body: some View {
        let amount = CalculatorDisplay.grouped(text)
        Button(action: onEdit) {
            HStack(spacing: 12) {
                Image(systemName: "pencil")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Text(amount)
                    .font(.system(.largeTitle, design: .rounded, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "common.amount"))
        .accessibilityValue(amount)
        .accessibilityHint(String(localized: "calculator.edit.hint"))
    }
}

// MARK: - Button Styles

private enum CalcButtonStyle {
    case digit
    case `operator`
    case action
    case equals
    case confirm
    case destructive

    var backgroundColor: Color {
        switch self {
        case .digit: return Color(.tertiarySystemBackground)
        case .operator: return Color.accent.opacity(0.15)
        case .action: return Color(.tertiarySystemBackground)
        case .equals: return Color.accent.opacity(0.2)
        case .confirm: return Color.accent
        case .destructive: return Color.red.opacity(0.15)
        }
    }

    var foregroundColor: Color {
        switch self {
        case .digit: return .primary
        case .operator: return .accent
        case .action: return .secondary
        case .equals: return .accent
        case .confirm: return .white
        case .destructive: return .red
        }
    }

    var fontWeight: Font.Weight {
        switch self {
        case .confirm, .equals: return .semibold
        case .operator: return .medium
        default: return .regular
        }
    }
}

private struct CalcButtonPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
