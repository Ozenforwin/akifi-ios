import SwiftUI

// The pieces of the one-screen operation forms (`TransactionFormView`,
// `TransferFormView`), redesigned 2026-11-30 after Trata: «сейчас
// получается что её надо листать», then «у них всё равно компактнее, у нас
// нет переводов, доход зелёным, анимации смены карт, наши карты не
// наследуют картинки, + − × ÷ можно уменьшить».

// MARK: - Hand-over between the forms

/// What one form hands the other when the type switches between an
/// expense / income and a transfer: whatever was already typed.
struct OperationDraft: Equatable, Sendable {
    var amount: Decimal?
    /// The entry currency when the user picked one by hand.
    var currencyCode: String?
    var accountId: String?
    var date: Date
    var description: String
}

// MARK: - Type

/// «↗ Расход» / «↙ Доход» / «⇄ Перевод»: the chosen one shows its word,
/// the others only their arrows.
struct FormTypePills: View {
    let selection: TransactionType
    var types: [TransactionType] = [.expense, .income]
    let onSelect: (TransactionType) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(types, id: \.self) { type in
                pill(type)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
    }

    static func tint(_ type: TransactionType) -> Color {
        switch type {
        case .expense: .expense
        case .income: .income
        case .transfer: .accent
        }
    }

    private func pill(_ type: TransactionType) -> some View {
        let isSelected = selection == type
        let tint = Self.tint(type)
        let (title, icon): (String, String) = switch type {
        case .expense: (String(localized: "common.expense"), "arrow.up.right")
        case .income: (String(localized: "common.income"), "arrow.down.left")
        case .transfer: (String(localized: "transaction.transfer"), "arrow.left.arrow.right")
        }
        return Button {
            guard !isSelected else { return }
            HapticManager.selection()
            onSelect(type)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                if isSelected {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, isSelected ? 14 : 11)
            .frame(minWidth: 44, minHeight: 38)
            .background(Capsule().fill(tint.opacity(isSelected ? 0.16 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Amount

/// The big amount: «1 750 $» — green for an income — with the expression
/// above it while one is being typed («1500+250»). Digits roll into place
/// as they change (the system's numeric text transition, as in Clock and
/// Calculator) — up as the amount grows, down as it shrinks. A tap opens or
/// folds the keypad.
struct FormAmountDisplay: View {
    @Bindable var state: CalculatorState
    let currency: Currency
    var tint: Color = .primary
    var maxFontSize: CGFloat = 52
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var amountText: String {
        if state.hasExpression, let result = state.currentResult {
            return CalculatorDisplay.grouped(ReceiptMoney.fieldText(result))
        }
        return CalculatorDisplay.grouped(state.displayValue)
    }

    private var value: Double {
        NSDecimalNumber(decimal: state.currentResult ?? 0).doubleValue
    }

    private var isEmpty: Bool { state.expression.isEmpty && (state.currentResult ?? 0) == 0 }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                if state.hasExpression {
                    Text(CalculatorDisplay.grouped(state.expression))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Text(verbatim: "\(amountText)\u{00A0}\(currency.symbol)")
                    .font(.system(size: maxFontSize, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isEmpty ? AnyShapeStyle(Color.secondary.opacity(0.6)) : AnyShapeStyle(tint))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
                    .animation(reduceMotion ? nil : .snappy(duration: 0.32, extraBounce: 0.08), value: amountText)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "common.amount"))
        .accessibilityValue("\(amountText) \(currency.localizedName)")
        .accessibilityHint(String(localized: "calculator.edit.hint"))
    }
}

// MARK: - Keypad

/// Digits, the comma and ⌫ (hold to clear); the four operations in a slim
/// column — few people calculate here, the digits get the room. Without
/// operations (a transfer) three wide columns. The result shows live in
/// the amount; Save takes it.
struct FormAmountKeypad: View {
    @Bindable var state: CalculatorState
    var showsOperators = true

    private let spacing: CGFloat = 8
    private let keyHeight: CGFloat = 46
    private let operatorWidth: CGFloat = 48

    var body: some View {
        HStack(spacing: spacing) {
            VStack(spacing: spacing) {
                row([.digit("1"), .digit("2"), .digit("3")])
                row([.digit("4"), .digit("5"), .digit("6")])
                row([.digit("7"), .digit("8"), .digit("9")])
                row([.comma, .digit("0"), .backspace])
            }
            if showsOperators {
                VStack(spacing: spacing) {
                    button(.op(.add))
                    button(.op(.subtract))
                    button(.op(.multiply))
                    button(.op(.divide))
                }
                .frame(width: operatorWidth)
            }
        }
    }

    private enum Key: Hashable {
        case digit(String)
        case op(CalcOperator)
        case comma
        case backspace
    }

    private func row(_ keys: [Key]) -> some View {
        HStack(spacing: spacing) {
            ForEach(keys, id: \.self) { key in
                button(key)
            }
        }
    }

    @ViewBuilder
    private func button(_ key: Key) -> some View {
        let isOperator: Bool = { if case .op = key { return true }; return false }()
        let isAction = key == .comma || key == .backspace
        Button {
            HapticManager.play(.light)
            switch key {
            case .digit(let d): state.handleDigit(d)
            case .op(let op): state.handleOperator(op)
            case .comma: state.handleDecimal()
            case .backspace: state.handleBackspace()
            }
        } label: {
            Group {
                switch key {
                case .digit(let d):
                    Text(verbatim: d)
                case .op(let op):
                    Text(verbatim: op.symbol == "-" ? "−" : op.symbol)
                case .comma:
                    Text(verbatim: Locale.current.decimalSeparator ?? ",")
                case .backspace:
                    Image(systemName: "delete.left")
                }
            }
            .font(.system(isOperator ? .body : .title2, design: .rounded, weight: isOperator ? .semibold : .regular))
            .foregroundStyle(isOperator ? Color.secondary : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: keyHeight)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isOperator || isAction ? Color(.tertiarySystemFill) : Color(.secondarySystemGroupedBackground))
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(FormKeyPressStyle())
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                guard key == .backspace else { return }
                HapticManager.play(.medium)
                state.handleClear()
            }
        )
        .accessibilityLabel(accessibilityLabel(key))
    }

    private func accessibilityLabel(_ key: Key) -> Text {
        switch key {
        case .digit(let d): Text(verbatim: d)
        case .op(let op): Text(verbatim: op.symbol)
        case .comma: Text(verbatim: Locale.current.decimalSeparator ?? ",")
        case .backspace: Text(String(localized: "calculator.backspace"))
        }
    }
}

private struct FormKeyPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Account cards

/// A small card of an account as Home draws it — its cover photo, or its
/// colour and texture — with the icon, the name and the balance in the
/// account's own currency.
struct FormAccountCard: View {
    let account: Account
    let balance: String
    var isSelected = false
    var width: CGFloat = 132

    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.colorScheme) private var scheme

    private var cover: AccountCoverImage? {
        appViewModel.accountCovers.image(for: account.coverPath)
    }

    static let height: CGFloat = 64
    private static let radius: CGFloat = 16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let palette = cover == nil ? AccountCardPalette.forLook(account.cardLook, scheme: scheme) : .cover
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(verbatim: account.icon)
                    .font(.caption)
                    .frame(width: 22, height: 22)
                    .background(palette.iconTileFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(verbatim: account.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 4)
            Text(verbatim: balance)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(palette.primary)
        .padding(10)
        .frame(width: width, height: Self.height, alignment: .topLeading)
        .background {
            if let cover {
                AccountCoverBackdrop(cover: cover, uniformScrim: true, dim: account.coverDim)
                    .clipShape(shape)
            } else {
                AccountCardColorFill(look: account.cardLook, shape: shape)
            }
        }
        .overlay {
            shape.inset(by: -4)
                .strokeBorder(isSelected ? Color.accent : .clear, lineWidth: 2.5)
        }
        .shadow(color: .black.opacity(isSelected ? 0.12 : 0), radius: 8, y: 3)
        .task(id: account.coverPath) {
            await appViewModel.accountCovers.load(account.coverPath)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(account.name), \(balance)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The accounts as a carousel: the chosen card sits in the middle, full
/// size and ringed; the others shrink and fade toward the sides. A swipe
/// picks the card that stops in the middle, a tap glides the tapped one
/// there — with a tick of haptics either way.
struct FormAccountCarousel: View {
    let accounts: [Account]
    @Binding var selectedId: String?
    let balance: (Account) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var centeredId: String?
    @State private var width: CGFloat = 0

    private let cardWidth: CGFloat = 132

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(accounts) { account in
                    Button {
                        guard selectedId != account.id else { return }
                        HapticManager.selection()
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25)) {
                            selectedId = account.id
                            centeredId = account.id
                        }
                    } label: {
                        FormAccountCard(
                            account: account,
                            balance: balance(account),
                            isSelected: selectedId == account.id,
                            width: cardWidth
                        )
                    }
                    .buttonStyle(.plain)
                    .id(account.id)
                    .scrollTransition(.interactive.threshold(.centered)) { content, phase in
                        content
                            .scaleEffect(reduceMotion ? 1 : 1 - 0.12 * abs(phase.value), anchor: .center)
                            .opacity(1 - 0.35 * abs(phase.value))
                            .offset(y: reduceMotion ? 0 : 5 * abs(phase.value))
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $centeredId, anchor: .center)
        .contentMargins(.horizontal, max(16, (width - cardWidth) / 2), for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { centeredId = selectedId }
        .onChange(of: centeredId) { _, id in
            // A swipe stopped on another card: it is the account now.
            guard let id, id != selectedId else { return }
            HapticManager.selection()
            selectedId = id
        }
        .onChange(of: selectedId) { _, id in
            guard id != centeredId else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25)) { centeredId = id }
        }
    }
}

/// A transfer's effect on the two balances, in each account's currency.
/// Pure.
enum TransferFormNumbers {
    /// «Останется» (`incoming == false`) / «Станет» (`incoming == true`).
    static func after(balance: Decimal, moved: Decimal, incoming: Bool) -> Decimal {
        incoming ? balance + moved : balance - moved
    }
}

/// An account's balance in its own currency for the forms' cards — dots
/// while Home hides it.
@MainActor
enum FormAccountBalance {
    static func text(_ balance: Decimal?, account: Account, hidden: Set<String>, currencyManager: CurrencyManager) -> String {
        guard !hidden.contains(account.id), let balance else { return "•••" }
        let text = currencyManager.formatInCurrency(balance, currency: account.currencyCode)
        return balance < 0 ? CurrencyManager.signed(text, prefix: "-") : text
    }
}

// MARK: - Categories

/// One category in the strip: its emoji on a tinted circle; the chosen one
/// gets a ring in its colour.
struct FormCategoryCircle: View {
    let category: Category
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let color = Color(hex: category.color)
        Button(action: action) {
            Text(verbatim: category.icon)
                .font(.title3)
                .frame(width: 46, height: 46)
                .background(Circle().fill(color.opacity(isSelected ? 0.25 : 0.12)))
                .overlay(Circle().strokeBorder(isSelected ? color : .clear, lineWidth: 2.5))
                .scaleEffect(isSelected ? 1.06 : 1)
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// «Все»: the whole list of categories.
struct FormAllCategoriesButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.grid.2x2")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 46, height: 46)
                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "transaction.form.allCategories"))
    }
}

// MARK: - Spacing

/// A gap between two blocks of a form: at least `min`, growing with the
/// free height up to `max` — the blocks spread out on a tall screen instead
/// of leaving one hole over the keypad.
struct FormGap: View {
    var min: CGFloat = 8
    let max: CGFloat

    var body: some View {
        Spacer(minLength: min)
            .frame(maxHeight: max)
    }
}

// MARK: - Chips

/// A small capsule for the secondary choices (date, «Оплачено с»,
/// «Личная трата», the currency).
struct FormChipLabel: View {
    let systemImage: String?
    let title: String?
    var isOn = false
    var showsChevron = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
            }
            if let title {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(isOn ? Color.accent : Color.primary)
        .padding(.horizontal, title == nil ? 0 : 12)
        .frame(minWidth: 44, minHeight: 36)
        .background(Capsule().fill(isOn ? Color.accent.opacity(0.14) : Color(.secondarySystemGroupedBackground)))
        .contentShape(Capsule())
    }
}

// MARK: - Date shortcuts

/// «Сегодня» / «Вчера» / «Позавчера» keep the time of day already in the
/// form; the date chip shows nothing for today and «28 нояб.» otherwise.
/// Pure.
enum FormDateShortcut {
    /// `offset` days from `now`, at the time of day of `time`.
    static func date(dayOffset offset: Int, keepingTimeOf time: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
        let parts = calendar.dateComponents([.hour, .minute, .second], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0, of: day) ?? day
    }

    /// The chip's text: nil for today (the icon says it), the short day
    /// otherwise.
    static func chipTitle(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard !calendar.isDate(date, inSameDayAs: now) else { return nil }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "date.yesterday")
        }
        return AppDateFormatters.dayMonth.string(from: date)
    }
}

/// The date chip and its menu, shared by both forms.
struct FormDateMenu: View {
    @Binding var date: Date
    @Binding var showsPicker: Bool

    var body: some View {
        Menu {
            Button(String(localized: "date.today")) { setDay(0) }
            Button(String(localized: "date.yesterday")) { setDay(-1) }
            Button(String(localized: "transaction.form.date.dayBefore")) { setDay(-2) }
            Divider()
            Button {
                showsPicker = true
            } label: {
                Label(String(localized: "transaction.form.date.other"), systemImage: "calendar")
            }
        } label: {
            FormChipLabel(systemImage: "calendar", title: FormDateShortcut.chipTitle(for: date))
        }
        .accessibilityLabel(String(format: String(localized: "transaction.form.date.a11y %@"), AppDateFormatters.dayMonth.string(from: date)))
    }

    private func setDay(_ offset: Int) {
        HapticManager.selection()
        date = FormDateShortcut.date(dayOffset: offset, keepingTimeOf: date)
    }
}

/// The calendar and the time, for «Другая дата и время…» — a sheet just
/// as tall as they are (a full-height one was mostly empty).
struct FormDatePickerSheet: View {
    @Binding var date: Date
    var showsTime = true
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 470

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Text(showsTime ? String(localized: "transaction.dateTime") : String(localized: "common.date"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Spacer()
                    Button(String(localized: "common.done")) { dismiss() }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            DatePicker(String(localized: "common.date"), selection: $date, displayedComponents: [.date])
                .datePickerStyle(.graphical)
            if showsTime {
                DatePicker(String(localized: "transaction.form.time"), selection: $date, displayedComponents: [.hourAndMinute])
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }
}

/// The ✕ of the forms: closes, or asks first when something was typed.
struct FormCloseButton: View {
    let isDirty: Bool
    let dismiss: () -> Void
    @State private var asks = false

    var body: some View {
        Button {
            if isDirty { asks = true } else { dismiss() }
        } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(.secondarySystemGroupedBackground)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "common.cancel"))
        .confirmationDialog(
            String(localized: "form.discard.title"),
            isPresented: $asks,
            titleVisibility: .visible
        ) {
            Button(String(localized: "form.discard.confirm"), role: .destructive) { dismiss() }
            Button(String(localized: "form.discard.keepEditing"), role: .cancel) {}
        }
    }
}
