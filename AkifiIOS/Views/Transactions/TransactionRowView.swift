import SwiftUI

/// One operation in a list (1.6.1 redesign, Vladimir: «переработай
/// карточки транзакций… локаничными, понятными»). Two lines, the same for
/// every kind of row:
///
///     [tile]  Доставка                    −1 716 ₽
///             Ужин · из IBT BANK · 21:04   81 000 ₫
///
/// - The day is the group's heading (`TransactionDayGrouping`), so the row
///   carries only the time.
/// - An expense reads in the primary colour, an income green with «+», a
///   transfer grey without a sign — red stays the colour of overspending.
/// - The account is named only when the list mixes accounts
///   (`showsAccount`); the partner's avatar only on someone else's row.
/// - Status (waiting for the network, not saved, the shared account's
///   settlement) is an icon at the start of the second line, never a pill
///   laid over the row.
///
/// The row draws no card: the list puts the day's rows on one
/// (`TransactionGroupPosition`, `transactionListRow`).
struct TransactionRowView: View {
    @Environment(AppViewModel.self) private var appViewModel
    let transaction: Transaction
    let category: Category?
    var account: Account?
    /// The list mixes accounts: name the row's account on its second line.
    var showsAccount: Bool = true
    /// A status the list knows about (the shared account's settlement).
    var mark: TransactionRowMark?

    @ScaledMetric(relativeTo: .body) private var scaledIconSize: CGFloat = 40
    @ScaledMetric(relativeTo: .caption2) private var badgeSize: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Accessibility text sizes stack the amount under the title.
    private var stacksLines: Bool { dynamicTypeSize.isAccessibilitySize }
    private var iconSize: CGFloat { stacksLines ? min(scaledIconSize, 52) : scaledIconSize }

    private var isTransfer: Bool { transaction.isTransfer }
    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    var body: some View {
        HStack(alignment: stacksLines ? .top : .center, spacing: 12) {
            tile
            if stacksLines {
                VStack(alignment: .leading, spacing: 3) {
                    title.lineLimit(3)
                    amount
                    subtitle.lineLimit(3)
                    if let original = originalAmountText { originalAmount(original) }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        title.lineLimit(1)
                        Spacer(minLength: 4)
                        amount
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        subtitle.lineLimit(1)
                        Spacer(minLength: 4)
                        if let original = originalAmountText { originalAmount(original) }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Parts

    private var tile: some View {
        ZStack(alignment: .bottomTrailing) {
            if isTransfer {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tileColor.opacity(0.14))
                    .frame(width: iconSize, height: iconSize)
                    .overlay {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: iconSize * 0.4, weight: .semibold))
                            .foregroundStyle(Color.transfer)
                    }
                    .accessibilityHidden(true)
            } else {
                EntityIconTile(
                    category?.icon ?? "📦", ink: .colored(tileColor, wash: 0.12),
                    side: iconSize, font: .system(size: iconSize * 0.5), radius: 11
                )
            }

            if let partner {
                partnerBadge(partner)
                    .offset(x: 3, y: 3)
            }
        }
    }

    private var title: some View {
        Text(titleText)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
    }

    private var amount: some View {
        Text(formattedAmount)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(amountColor)
            .lineLimit(1)
            .layoutPriority(1)
    }

    private var subtitle: some View {
        HStack(spacing: 4) {
            if let status {
                Image(systemName: status.icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.tint)
                    .accessibilityLabel(status.label)
                if let text = status.visibleText {
                    Text(text)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(status.tint)
                        .layoutPriority(1)
                    if !subtitleParts.isEmpty {
                        Text(verbatim: "·").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            Text(subtitleParts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func originalAmount(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(1)
    }

    private func partnerBadge(_ creator: Profile) -> some View {
        ZStack {
            if let avatarUrl = creator.avatarUrl, let url = URL(string: avatarUrl) {
                CachedAsyncImage(url: url) {
                    initialsCircle(creator)
                }
                .frame(width: badgeSize, height: badgeSize)
                .clipShape(Circle())
            } else {
                initialsCircle(creator)
            }
        }
        .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
        .accessibilityLabel(String(format: String(localized: "tx.row.by"), creator.fullName ?? ""))
    }

    private func initialsCircle(_ creator: Profile) -> some View {
        Circle()
            .fill(Color(.systemGray3))
            .frame(width: badgeSize, height: badgeSize)
            .overlay {
                Text(String((creator.fullName ?? "?").prefix(1)).uppercased())
                    .font(.system(size: badgeSize * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
    }

    // MARK: - Content

    private var tileColor: Color {
        isTransfer ? Color.transfer : Color(hex: category?.color ?? "#94A3B8")
    }

    private var titleText: String {
        if isTransfer { return transferDirectionText ?? String(localized: "transaction.transfer") }
        return category?.name ?? String(localized: "transaction.noCategory")
    }

    /// Note · «из IBT BANK» · account · time — whatever applies.
    private var subtitleParts: [String] {
        var parts: [String] = []
        if let note = noteText { parts.append(note) }
        if let source = paymentSourceName {
            parts.append(String(format: String(localized: "tx.row.from"), source))
        }
        if showsAccount, !isTransfer, let name = resolvedAccount?.name { parts.append(name) }
        if let time = timeText { parts.append(time) }
        return parts
    }

    /// The description, unless it only repeats the title.
    private var noteText: String? {
        guard let note = transaction.description?.trimmingCharacters(in: .whitespacesAndNewlines),
              !note.isEmpty,
              note.caseInsensitiveCompare(titleText) != .orderedSame else { return nil }
        return note
    }

    private var timeText: String? {
        guard let createdAt = transaction.createdAt,
              let date = AppDateFormatters.parseTimestamp(createdAt) else { return nil }
        return AppDateFormatters.shortTime.string(from: date)
    }

    private var status: TransactionRowMark? {
        if transaction.status == "pending" {
            return TransactionRowMark(icon: "clock.arrow.circlepath", tint: .orange,
                                      label: String(localized: "tx.pendingSync"),
                                      visibleText: String(localized: "tx.row.waitingNetwork"))
        }
        if transaction.isUnsynced {
            return TransactionRowMark(icon: "exclamationmark.icloud.fill", tint: .red,
                                      label: String(localized: "tx.unsynced"),
                                      visibleText: String(localized: "tx.unsynced"))
        }
        return mark
    }

    /// Someone else's row on a shared account: their avatar on the tile.
    private var partner: Profile? {
        guard transaction.userId != dataStore.profile?.id, isOnSharedAccount else { return nil }
        return dataStore.profilesMap[transaction.userId]
    }

    /// More than one member in `account_members` (B7); until membership is
    /// known, the legacy signal — another user has rows on the account.
    private var isOnSharedAccount: Bool {
        guard let accId = transaction.accountId else { return false }
        let viewerId = dataStore.profile?.id
        if let shared = dataStore.accountMembership.isShared(accId, viewerId: viewerId) {
            return shared
        }
        guard dataStore.profilesMap.count > 1 else { return false }
        return dataStore.derivedCache.transactionIndex(for: dataStore).accountsWithOtherAuthors.contains(accId)
    }

    private var resolvedAccount: Account? {
        if let account { return account }
        return dataStore.account(withId: transaction.accountId)
    }

    /// The personal account that paid a shared expense («Оплачено с»); only
    /// on the expense itself (its legs are hidden next to it).
    private var paymentSourceName: String? {
        guard let sourceId = transaction.paymentSourceAccountId,
              sourceId != transaction.accountId,
              let source = dataStore.account(withId: sourceId) else { return nil }
        return source.name
    }

    private var amountColor: Color {
        if isTransfer { return .secondary }
        return transaction.type == .income ? Color.income : .primary
    }

    /// «IBT BANK → Семейный»; a half when the other leg isn't visible.
    private var transferDirectionText: String? {
        let currentName = resolvedAccount?.name ?? "?"
        if let pair = dataStore.derivedCache.transactionIndex(for: dataStore).transferPartner(of: transaction),
           let pairAccount = dataStore.account(withId: pair.accountId) {
            // Legs are stored positive as expense / income; only a legacy
            // `.transfer` row carries the direction in its sign (M9).
            let outgoing = transaction.movesMoneyOut
            return outgoing ? "\(currentName) → \(pairAccount.name)" : "\(pairAccount.name) → \(currentName)"
        }
        return transaction.movesMoneyOut ? "\(currentName) →" : "→ \(currentName)"
    }

    /// Every row in the display currency (multi-currency aware — see
    /// `displayValue`), «−» for an expense, «+» for an income, no sign for
    /// a transfer; none either for an amount that reads as zero.
    private var formattedAmount: String {
        let text = cm.formatInCurrency(Self.displayValue(of: transaction, dataStore: dataStore, currencyManager: cm), currency: cm.selectedCurrency)
        if isTransfer { return text }
        return CurrencyManager.signed(text, prefix: transaction.type == .income ? "+" : "-")
    }

    /// What was actually paid, when it isn't the display currency: the
    /// amount typed in another currency, else the account's own.
    private var originalAmountText: String? {
        let display = cm.selectedCurrency.code
        if let typed = transaction.foreignAmount,
           let code = transaction.foreignCurrency.flatMap({ Currency(code: $0) }) {
            return code.code == display ? nil : cm.formatInCurrency(abs(typed), currency: code)
        }
        guard let code = resolvedAccount.flatMap({ Currency(code: $0.currency) }), code.code != display else { return nil }
        return cm.formatInCurrency(abs(transaction.amountNative.displayAmount), currency: code)
    }

    /// Absolute amount of `tx` in the display currency:
    ///   1. `foreignAmount` + `foreignCurrency` — what the user typed —
    ///      converted into the display currency;
    ///   2. otherwise `amountNative` (ADR-001: in the account's currency),
    ///      normalized to base like the detail screen and converted for
    ///      display. The legacy `currency` label is NOT used (M8).
    static func displayValue(of tx: Transaction, dataStore: DataStore, currencyManager cm: CurrencyManager) -> Decimal {
        if let fAmount = tx.foreignAmount,
           let fCcyRaw = tx.foreignCurrency,
           let fCode = Currency(code: fCcyRaw.uppercased()) {
            return convert(abs(fAmount), from: fCode, to: cm.selectedCurrency, rates: cm.rates)
        }
        return cm.convert(abs(dataStore.amountInBaseDisplay(tx)))
    }

    private static func convert(_ amount: Decimal, from: CurrencyCode, to: CurrencyCode, rates: [String: Double]) -> Decimal {
        if from == to { return amount }
        guard let fromRate = rates[from.code], fromRate > 0,
              let toRate = rates[to.code], toRate > 0 else {
            return amount
        }
        return amount / Decimal(fromRate) * Decimal(toRate)
    }
}

/// A status at the start of a row's second line: an icon (with its spoken
/// label) and, when it needs words, a short text.
struct TransactionRowMark: Equatable {
    let icon: String
    let tint: Color
    let label: String
    var visibleText: String?
}

// MARK: - Day card

/// Where a row sits in its day's card — which corners round, whether a
/// hairline separates it from the next.
enum TransactionGroupPosition: Equatable {
    case single, first, middle, last

    static func at(_ index: Int, of count: Int) -> TransactionGroupPosition {
        if count <= 1 { return .single }
        if index == 0 { return .first }
        return index == count - 1 ? .last : .middle
    }

    func shape(radius: CGFloat = 18) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: roundsTop ? radius : 0,
            bottomLeadingRadius: roundsBottom ? radius : 0,
            bottomTrailingRadius: roundsBottom ? radius : 0,
            topTrailingRadius: roundsTop ? radius : 0,
            style: .continuous
        )
    }

    var roundsTop: Bool { self == .single || self == .first }
    var roundsBottom: Bool { self == .single || self == .last }
    var hasDivider: Bool { self == .first || self == .middle }
}

/// The day card behind one row: corners where the card starts / ends, a
/// hairline under the row up to the text (past the tile).
struct TransactionGroupBackground: View {
    let position: TransactionGroupPosition
    static let radius: CGFloat = 18
    /// Row padding + tile + spacing: the divider starts under the text.
    static let dividerInset: CGFloat = 14 + 40 + 12

    var body: some View {
        let r = Self.radius
        UnevenRoundedRectangle(
            topLeadingRadius: position.roundsTop ? r : 0,
            bottomLeadingRadius: position.roundsBottom ? r : 0,
            bottomTrailingRadius: position.roundsBottom ? r : 0,
            topTrailingRadius: position.roundsTop ? r : 0,
            style: .continuous
        )
        .fill(Color(.secondarySystemGroupedBackground))
        .overlay(alignment: .bottom) {
            if position.hasDivider {
                Rectangle()
                    .fill(Color(.separator).opacity(0.6))
                    .frame(height: 0.5)
                    .padding(.leading, Self.dividerInset)
            }
        }
    }
}

/// «Пятница, 27 ноября            −2 895 ₽» above a day's card.
struct TransactionDayHeader: View {
    let title: String
    let total: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // `Color(.label)`: inside a section header `.primary` is the
            // header's grey.
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(.label))
            Spacer(minLength: 8)
            if let total {
                Text(total)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A transaction row in a `List`, drawn as part of its day's card.
    func transactionListRow(_ position: TransactionGroupPosition, horizontalInset: CGFloat = 16) -> some View {
        self
            .listRowInsets(EdgeInsets(top: 0, leading: horizontalInset, bottom: 0, trailing: horizontalInset))
            .listRowSeparator(.hidden)
            .listRowBackground(
                TransactionGroupBackground(position: position)
                    .padding(.horizontal, horizontalInset)
            )
    }
}

extension View {
    /// A day's heading in a `List`, as a plain row above its card.
    func transactionDayHeaderRow(horizontalInset: CGFloat = 20, onHeight: ((CGFloat) -> Void)? = nil) -> some View {
        self
            .padding(EdgeInsets(top: 16, leading: horizontalInset, bottom: 6, trailing: horizontalInset))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight?($0) }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// A row of a day `Section` in an inset-grouped `List`: the system draws
    /// the day's card and the swipe exactly as in Mail — the row lifts off
    /// as its own rounded plate, the actions are round buttons, it never
    /// fights the scroll and closes on any touch. (A hand-made swipe did
    /// both wrong, 2026-11-29.) No custom row background: the lift only
    /// happens to the system's own.
    ///
    /// A tappable row is a `Button`, so the system highlights it while it
    /// is pressed (it used to be a tap gesture with no feedback). The row
    /// sets its own colours, so the button's tint never shows.
    ///
    /// A full swipe deletes, as in Mail — `onDelete` must make the row go
    /// at once and offer the undo (`UndoToastCenter.delete`).
    func transactionSectionRow(
        onTap: (() -> Void)? = nil,
        onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) -> some View {
        Group {
            if let onTap {
                Button(action: onTap) {
                    self.contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
            } else {
                self.contentShape(Rectangle())
            }
        }
        .listRowInsets(EdgeInsets())
        .alignmentGuide(.listRowSeparatorLeading) { _ in TransactionGroupBackground.dividerInset }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let onDelete {
                Button(role: .destructive) {
                    HapticManager.medium()
                    onDelete()
                } label: {
                    Label(String(localized: "common.delete"), systemImage: "trash.fill")
                }
                .tint(.red)
            }
        }
        .swipeActions(edge: .leading) {
            if let onEdit {
                Button {
                    HapticManager.light()
                    onEdit()
                } label: {
                    Label(String(localized: "common.edit"), systemImage: "pencil")
                }
                .tint(Color.accent)
            }
        }
    }

    /// A day heading as the header of its `Section`.
    func transactionSectionHeader() -> some View {
        self.listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 4))
    }
}

// MARK: - Delete with undo

extension TransactionRowView {
    /// «Кафе 300 ₽» — the row in the «Удалено · Отменить» toast: its note,
    /// else its category (a transfer: «Перевод»), and the amount as the
    /// list shows it.
    @MainActor
    static func undoLabel(for tx: Transaction, category: Category?, dataStore: DataStore, currencyManager cm: CurrencyManager) -> String {
        let note = tx.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title: String
        if tx.isTransfer {
            title = String(localized: "transaction.transfer")
        } else if !note.isEmpty {
            title = note
        } else {
            title = category?.name ?? String(localized: "transaction.noCategory")
        }
        let amount = cm.formatInCurrency(displayValue(of: tx, dataStore: dataStore, currencyManager: cm), currency: cm.selectedCurrency)
        return UndoToastSchedule.label(title: title, amount: amount)
    }
}

extension UndoToastCenter {
    /// A list's swipe-delete: the row goes at once, «Удалено · Отменить»
    /// shows, the server delete follows when the toast is gone.
    func deleteRow(_ transaction: Transaction, dataStore: DataStore, currencyManager: CurrencyManager) {
        delete(
            transaction,
            label: TransactionRowView.undoLabel(
                for: transaction,
                category: dataStore.category(for: transaction),
                dataStore: dataStore,
                currencyManager: currencyManager
            ),
            dataStore: dataStore
        )
    }
}

extension DataStore {
    /// «−4 196 ₽» / «+120 000 ₽» for a day's rows as the totals count them
    /// in `scopeAccountId` (nil: every account); nil when it nets to zero.
    func dayTotalText(_ rows: [Transaction], scopeAccountId: String?, currencyManager cm: CurrencyManager) -> String? {
        // Summed from the amounts the rows show (a row typed in another
        // currency reads at today's rate), so the heading equals its rows.
        var net: Decimal = 0
        for tx in rows {
            guard let counted = totalsRole(of: tx, scopeAccountId: scopeAccountId) else { continue }
            let value = TransactionRowView.displayValue(of: tx, dataStore: self, currencyManager: cm)
            net += counted.direction == .income ? value : -value
        }
        let text = cm.formatTotal(abs(net), currency: cm.selectedCurrency)
        guard CurrencyManager.showsNonZero(text) else { return nil }
        return CurrencyManager.signed(text, prefix: net < 0 ? "-" : "+")
    }
}
