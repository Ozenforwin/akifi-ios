import SwiftUI

/// Embeddable "who owes whom" card for a shared account.
///
/// Displays:
/// - A segmented period picker
/// - One row per member with their net delta, colour-coded
/// - A list of settlement suggestions with "Mark as settled" buttons
/// - An empty state when there are no transactions in the selected period
struct AccountSettlementCardView: View {
    let sharedAccountId: String
    let currency: String
    /// Owned by the parent (`SharedAccountDetailView`) so the period
    /// picker and the transactions list stay in lockstep, and the
    /// parent can paint a "pending settlement" badge on rows while
    /// `viewModel.suggestions` is non-empty for the same period.
    @Bindable var viewModel: SettlementViewModel
    @Environment(AppViewModel.self) private var appViewModel

    private var dataStore: DataStore { appViewModel.dataStore }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(String(localized: "settlement.title"), systemImage: "scalemass.fill")
                    .font(.headline)
                Spacer()
                periodMenu
            }

            // Member rows in their real shape until the first answer: the
            // empty defaults read as «Нечего делить», and a spinner
            // replaced the numbers on every reload (device feedback
            // 2026-11-29). A reload keeps what is on screen.
            if AkifiLoadState.showsSkeleton(hasLoaded: viewModel.hasLoaded, hasData: false) {
                balancesSkeleton
            } else if viewModel.reliability == .unavailable {
                // M7: no server, no settlement history — any number would be
                // a guess that ignores closed debts.
                SettlementOfflineNote()
            } else if viewModel.balances.isEmpty {
                // Nothing to settle in this period — skip history too,
                // since past settlements without their source transactions
                // are orphans (e.g. user marked a debt done, then deleted
                // all the expenses). Showing them with no context is just
                // noise.
                emptyState
            } else {
                if viewModel.reliability == .approximate {
                    SettlementOfflineNote()
                }
                balancesList
                if !viewModel.suggestions.isEmpty {
                    Divider().padding(.vertical, 4)
                    suggestionsList
                }
                if !viewModel.pastSettlementsForCurrentPeriod.isEmpty {
                    Divider().padding(.vertical, 4)
                    historyList
                }
            }

            if let err = viewModel.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        // The standard content card — no border, no shadow (design §3).
        .akifiCard()
        .task(id: sharedAccountId) {
            await viewModel.load(
                sharedAccountId: sharedAccountId,
                dataStore: dataStore,
                currencyManager: cm
            )
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(String(localized: "settlement.empty.title"))
                    .font(.subheadline.weight(.medium))
                Text(String(localized: "settlement.empty.body"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Orphan settlements: rows in `settlements` whose source
            // transactions were deleted. We surface a warning + a
            // one-tap cleanup so the records don't interfere with
            // future-period calculations if the user re-adds expenses.
            if !viewModel.pastSettlementsForCurrentPeriodIgnoredOrphans.isEmpty {
                orphanCleanupBanner
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var orphanCleanupBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
                Text(String(localized: "settlement.orphans.warning \(viewModel.pastSettlementsForCurrentPeriodIgnoredOrphans.count)"))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                HapticManager.medium()
                Task {
                    await viewModel.cleanOrphanSettlements(
                        sharedAccountId: sharedAccountId,
                        dataStore: dataStore,
                        currencyManager: cm
                    )
                }
            } label: {
                // Same size and shape as the screen's other buttons
                // («Отметить как рассчитались», «Погасить») — device
                // feedback 2026-11-28: three hand-drawn sizes looked odd.
                Label(String(localized: "settlement.orphans.cleanup"), systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.akifiSecondary)
            .controlSize(.large)
            .tint(.orange)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.25), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var periodMenu: some View {
        Menu {
            Picker(selection: Binding(
                get: { viewModel.selectedPeriod },
                set: { newValue in
                    HapticManager.selection()
                    viewModel.selectedPeriod = newValue
                    Task {
                        await viewModel.load(
                            sharedAccountId: sharedAccountId,
                            dataStore: dataStore,
                            currencyManager: cm
                        )
                    }
                }
            )) {
                Text(String(localized: "settlement.period.thisMonth")).tag(SettlementPeriod.thisMonth)
                Text(String(localized: "settlement.period.lastMonth")).tag(SettlementPeriod.lastMonth)
                Text(String(localized: "settlement.period.quarter")).tag(SettlementPeriod.quarter)
                Text(String(localized: "settlement.period.ytd")).tag(SettlementPeriod.ytd)
            } label: {
                EmptyView()
            }
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(periodLabel(viewModel.selectedPeriod))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(Capsule())
        }
    }

    private func periodLabel(_ p: SettlementPeriod) -> String {
        switch p {
        case .thisMonth: return String(localized: "settlement.period.thisMonth")
        case .lastMonth: return String(localized: "settlement.period.lastMonth")
        case .quarter: return String(localized: "settlement.period.quarter")
        case .ytd: return String(localized: "settlement.period.ytd")
        case .custom: return String(localized: "settlement.period.thisMonth")
        }
    }

    @ViewBuilder
    private var balancesList: some View {
        VStack(spacing: 6) {
            ForEach(Array(viewModel.balances.enumerated()), id: \.element.id) { index, b in
                HStack(spacing: 12) {
                    memberAvatar(for: b.userId, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name(for: b.userId))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(deltaCaption(for: b))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(deltaLabel(for: b))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(deltaColor(for: b))
                }
                .padding(.vertical, 6)
                if index < viewModel.balances.count - 1 {
                    Divider().opacity(0.5)
                }
            }
        }
    }

    /// Two member rows like `balancesList`'s, redacted.
    private var balancesSkeleton: some View {
        VStack(spacing: 6) {
            ForEach(0..<2, id: \.self) { index in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(localized: "common.you"))
                            .font(.subheadline.weight(.medium))
                        Text(index == 0
                             ? String(localized: "settlement.balance.positive")
                             : String(localized: "settlement.balance.negative"))
                            .font(.caption2)
                    }
                    Spacer()
                    Text(cm.formatAmount(Decimal(1_000)))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .padding(.vertical, 6)
                if index == 0 {
                    Divider().opacity(0.5)
                }
            }
        }
        .akifiSkeleton(true)
    }

    @ViewBuilder
    private var suggestionsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "settlement.suggestionsHeader"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            ForEach(viewModel.suggestions) { s in
                VStack(alignment: .leading, spacing: 10) {
                    // Row 1: From-avatar → To-avatar + amount on the right.
                    // Names are dropped here on purpose — at typical member-name
                    // widths they always wrapped or got truncated. Avatars carry
                    // the photo or two-letter initials, which is enough.
                    // VoiceOver still reads the route via accessibilityLabel.
                    HStack(spacing: 10) {
                        memberAvatar(for: s.fromUserId, size: 36)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                        memberAvatar(for: s.toUserId, size: 36)
                        Spacer()
                        Text(cm.formatAmount(s.amount.displayAmount))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.accent)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        "\(name(for: s.fromUserId)) → \(name(for: s.toUserId)), \(cm.formatAmount(s.amount.displayAmount))"
                    )

                    Button {
                        // A second tap while the first write is running is
                        // ignored here and in the view model (it wrote two
                        // settlements — UX audit 2026-11-29).
                        guard !viewModel.isRecordingSettlement else { return }
                        HapticManager.medium()
                        Task {
                            await viewModel.markSettled(
                                suggestion: s,
                                sharedAccountId: sharedAccountId,
                                currency: currency,
                                dataStore: dataStore,
                                currencyManager: cm
                            )
                            if viewModel.errorMessage == nil {
                                HapticManager.success()
                            } else {
                                HapticManager.error()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if viewModel.isRecordingSettlement {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "checkmark")
                            }
                            Text(String(localized: "settlement.markSettled"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.akifiPrimary)
                    .controlSize(.large)
                    .disabled(viewModel.isRecordingSettlement)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: CardStyle.Size.compact.cornerRadius, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
            }
        }
    }

    /// Closed settlements for the current period. Swipe a row → Cancel
    /// deletes the settlement row in DB, which reopens the debt on next
    /// load. Only the user who created the settlement can delete (RLS).
    @ViewBuilder
    private var historyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "settlement.historyHeader"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            ForEach(viewModel.pastSettlementsForCurrentPeriod) { s in
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.income.opacity(0.15))
                            .frame(width: 22, height: 22)
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.income)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                    Text(name(for: s.fromUserId))
                        .font(.subheadline)
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(name(for: s.toUserId))
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer()
                    Text(cm.formatAmount(s.amount.displayAmount))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        HapticManager.light()
                        Task {
                            await viewModel.cancelSettlement(
                                s,
                                sharedAccountId: sharedAccountId,
                                dataStore: dataStore,
                                currencyManager: cm
                            )
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(Circle())
                            // A 44 pt target around the small glyph.
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isRecordingSettlement)
                    .accessibilityLabel(String(localized: "settlement.cancelSettled"))
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Helpers

    private func name(for userId: String) -> String {
        if let profile = dataStore.profilesMap[userId], let name = profile.fullName, !name.isEmpty {
            return name
        }
        if userId == dataStore.profile?.id {
            return dataStore.profile?.fullName ?? String(localized: "common.you")
        }
        return String(userId.prefix(6))
    }

    /// Small circular badge — photo when we have one, otherwise initials
    /// over a tinted background. Mirrors the treatment used in
    /// `TransactionRowView` so members read consistently across the app.
    @ViewBuilder
    private func memberAvatar(for userId: String, size: CGFloat = 28) -> some View {
        let profile = dataStore.profilesMap[userId]
        ZStack {
            if let urlStr = profile?.avatarUrl, let url = URL(string: urlStr) {
                CachedAsyncImage(url: url) {
                    initialsBubble(for: userId, size: size)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                initialsBubble(for: userId, size: size)
            }
        }
        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1))
    }

    @ViewBuilder
    private func initialsBubble(for userId: String, size: CGFloat) -> some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color.accent.opacity(0.45), Color.accent.opacity(0.25)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay {
                Text(initials(for: userId))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    // Text style, capped so two letters stay inside the circle.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
    }

    /// Up to 2 uppercase letters — first letter of the first name +
    /// first letter of the last name. Falls back to the single first
    /// letter when there is no surname, and "?" when there is no name.
    private func initials(for userId: String) -> String {
        let profile = dataStore.profilesMap[userId]
        let name = profile?.fullName?.trimmingCharacters(in: .whitespaces) ?? ""
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        if letters.isEmpty { return "?" }
        return letters.joined().uppercased()
    }

    /// Sub-ruble deltas are rounding noise (see `settlementEpsilon`) — treat
    /// them as even so the card never shows "+0,03 ₽ вложил больше доли".
    private func isEven(_ b: SettlementCalculator.MemberBalance) -> Bool {
        abs(b.delta) < SettlementCalculator.settlementEpsilon
    }

    /// Verbal companion under the name — "вложил больше доли" / "должен
    /// доплатить" / "всё ровно". Kept concise; amounts live on the right.
    private func deltaCaption(for b: SettlementCalculator.MemberBalance) -> String {
        if isEven(b) { return String(localized: "settlement.balance.even") }
        if b.delta > 0 { return String(localized: "settlement.balance.positive") }
        return String(localized: "settlement.balance.negative")
    }

    /// Compact signed amount — "+1 346,29 ₽" or "−1 346,29 ₽".
    /// Long explainer text ("вложил больше доли") was cramping the card
    /// at member-name-widths; color-coded signed amount + header
    /// "Предлагаем свести" conveys the same info without wrapping.
    private func deltaLabel(for b: SettlementCalculator.MemberBalance) -> String {
        if isEven(b) {
            return String(localized: "settlement.balance.even")
        }
        let amount = cm.formatAmount(abs(b.delta).displayAmount)
        let sign = b.delta > 0 ? "+" : "−"
        return "\(sign)\(amount)"
    }

    private func deltaColor(for b: SettlementCalculator.MemberBalance) -> Color {
        if isEven(b) { return .secondary }
        if b.delta > 0 { return .income }
        return .expense
    }
}

/// «Приблизительно, нет связи» — the settlement numbers are an offline
/// estimate and nothing can be recorded until the server answers (M7).
struct SettlementOfflineNote: View {
    var body: some View {
        Label(String(localized: "settlement.offline.approximate"), systemImage: "wifi.slash")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}
