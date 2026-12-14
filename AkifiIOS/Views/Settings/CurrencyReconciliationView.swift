import SwiftUI

/// Phase 4 of ADR-001 — lets the user audit legacy transactions where the
/// stored `currency` label does not match the owning account's currency.
///
/// The Phase 1 backfill left these rows with `amount_native = amount`,
/// which is the safest interpretation ("the number is already in the
/// account's currency"). For users coming from the Telegram Mini App that
/// assumption is often wrong — the label was a display tag, not the unit
/// the number was stored in. This screen surfaces each suspicious row and
/// lets the user pick the correct interpretation, which then rewrites
/// `amount_native` + `foreign_*` accordingly.
///
/// The screen is the ONLY path in the app that can mutate `amount_native`
/// on a legacy row without re-entering the transaction from scratch.
struct CurrencyReconciliationView: View {
    @Environment(AppViewModel.self) private var appViewModel

    @State private var isLoading = false
    @State private var errorMessage: String?

    /// Cache of historical / pair-extracted FX rates keyed by transaction.id.
    /// Populated lazily in `.task` on mount. A `nil` value (vs. missing key)
    /// means "attempted but no quote available" — the row falls back to the
    /// current rate with a visible warning.
    @State private var resolvedRates: [String: ResolvedRate] = [:]
    /// `resolveRates` finished. Before it every row would preview — and a
    /// tap would save — today's rate instead of the pair / historical one.
    @State private var ratesResolved = false

    private let exchangeService = ExchangeRateService()

    private var suspiciousRows: [SuspiciousRow] {
        let accounts = Dictionary(
            uniqueKeysWithValues: appViewModel.dataStore.allAccounts.map { ($0.id, $0) }
        )
        return appViewModel.dataStore.transactions.compactMap { tx in
            guard let accId = tx.accountId,
                  let account = accounts[accId],
                  let label = tx.currency, !label.isEmpty,
                  tx.foreignCurrency == nil,
                  label.lowercased() != account.currency.lowercased()
            else { return nil }
            return SuspiciousRow(transaction: tx, account: account)
        }
        .sorted { $0.transaction.rawDateTime > $1.transaction.rawDateTime }
    }

    /// For each suspicious row, try to find a better-than-today FX rate.
    /// Priority:
    ///   1. Paired leg in the same `auto_transfer_group_id` on an account
    ///      in the target currency — bit-exact, the TMA wrote it when the
    ///      transaction happened.
    ///   2. Historical quote (`fx-historical`) on the transaction's date — close to
    ///      the market rate that day.
    ///   3. (Fallback handled by the row: today's rate from CurrencyManager
    ///      with an "approximate" warning badge.)
    private func resolveRates(for rows: [SuspiciousRow]) async {
        let accountsById = Dictionary(
            uniqueKeysWithValues: appViewModel.dataStore.allAccounts.map { ($0.id, $0) }
        )
        var out: [String: ResolvedRate] = [:]
        for row in rows {
            let tx = row.transaction
            let label = (tx.currency ?? "").uppercased()
            let accountCcy = row.account.currency.uppercased()

            // 1) Pair-extracted — walk the auto-transfer group, find a leg
            //    on an account already in the target (account) currency.
            if let groupId = tx.autoTransferGroupId,
               let pair = appViewModel.dataStore.transactions.first(where: {
                   $0.autoTransferGroupId == groupId
                       && $0.id != tx.id
                       && $0.transferGroupId != nil
                       && ($0.accountId.flatMap { accountsById[$0]?.currency.uppercased() } == accountCcy)
               }),
               tx.amountNative != 0 {
                // `pair.amountNative` is already in the target currency.
                // rate = pair_target_amount / broken_foreign_amount.
                let pairAmount = Decimal(pair.amountNative) / 100
                let brokenAmount = Decimal(tx.amountNative) / 100
                if brokenAmount > 0 {
                    let rate = pairAmount / brokenAmount
                    out[tx.id] = ResolvedRate(rate: rate, source: .pair, date: row.transaction.date)
                    continue
                }
            }

            // 2) Historical quote (edge function `fx-historical`, S4).
            // `tx.date` already IS the user's local day — passed through as
            // the string, no Date round trip (UTC midnight read back in a
            // UTC−5 zone used to ask for the previous day).
            if let quote = await exchangeService.fetchHistoricalRate(
                    from: label, to: accountCcy, day: String(tx.date.prefix(10))) {
                out[tx.id] = ResolvedRate(rate: Decimal(quote), source: .historical, date: tx.date)
                continue
            }

            // 3) No resolved rate — the row will fall back to today's rate.
        }
        resolvedRates = out
    }

    /// Pushed from Settings: Home's stack provides the bar and the back
    /// button (the old nested `NavigationStack` and its Done — same as
    /// Back — are gone).
    var body: some View {
        List {
            if suspiciousRows.isEmpty && !appViewModel.isInitialLoadComplete {
                // The rows come from the app's first load: no «всё в
                // порядке» before it is in.
                Section {
                    AkifiSkeletonRows(count: 3)
                }
            } else if suspiciousRows.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(String(localized: "currencyReconciliation.empty.title"), systemImage: "checkmark.seal.fill")
                            .foregroundStyle(Color.income)
                    } description: {
                        Text(String(localized: "currencyReconciliation.empty.subtitle"))
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    Text(String(localized: "currencyReconciliation.intro"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(suspiciousRows) { row in
                    ReconciliationRow(
                        row: row,
                        resolved: resolvedRates[row.transaction.id],
                        ratesPending: !ratesResolved
                    ) { decision in
                        await applyDecision(row: row, decision: decision)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
        }
        .listStyle(.insetGrouped)
        .akifiFloatingButtonClearance()
        .navigationTitle(String(localized: "currencyReconciliation.title"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isLoading)
        .overlay {
            if isLoading {
                ProgressView().controlSize(.large)
            }
        }
        // Again once the first load brings the rows (opened before it).
        .task(id: appViewModel.isInitialLoadComplete) {
            ratesResolved = false
            await resolveRates(for: suspiciousRows)
            if !Task.isCancelled { ratesResolved = true }
        }
    }

    private func applyDecision(row: SuspiciousRow, decision: ReconciliationDecision) async {
        isLoading = true
        defer { isLoading = false }

        do {
            switch decision {
            case .keepAsAccountCurrency:
                // The stored number was already correct — just clear the
                // misleading label so the row stops surfacing here.
                try await appViewModel.dataStore.updateTransaction(
                    id: row.transaction.id,
                    UpdateTransactionInput(currency: row.account.currency.uppercased())
                )
            case .reinterpretAsLabel:
                // The resolved rate isn't known yet: saving now would
                // freeze today's rate in (the option is inert until then).
                guard ratesResolved else { return }
                // The stored number was in `label` currency, not the
                // account's. Convert to account currency and record foreign_*.
                //
                // Rate priority:
                //   - Pair-extracted (bit-exact): use the rate TMA wrote
                //     when the transaction happened.
                //   - Historical quote (`fx-historical`) for `tx.date`.
                //   - Fallback: today's `CurrencyManager.rates` — less
                //     accurate for old rows, but keeps the flow unblocked
                //     when the API is unreachable.
                let cm = appViewModel.currencyManager
                let labelCode = Currency(code: row.transaction.currency?.uppercased() ?? "") ?? .rub
                let accountCode = row.account.currencyCode
                let originalAmount = row.transaction.amountNative.displayAmount
                let resolved = resolvedRates[row.transaction.id]
                let converted: Decimal
                if let rate = resolved?.rate {
                    converted = originalAmount * rate
                } else {
                    // Today's rate: only a real quote may be frozen into
                    // `amount_native` (M5) — never the hard-coded fallback
                    // table, never a missing code read as 1.0.
                    let rates = await cm.ratesForWrite([labelCode.code, accountCode.code])
                    do {
                        converted = try TransactionMath.convertForStorage(
                            originalAmount, from: labelCode.code, to: accountCode.code, rates: rates
                        )
                    } catch {
                        errorMessage = String(localized: "currencyReconciliation.error.rateMissing")
                        return
                    }
                }
                // Safety: refuse to save a 1:1 conversion between different
                // currencies — that's what produced the original bug in
                // the first place.
                guard !(labelCode != accountCode && converted == originalAmount) else {
                    errorMessage = String(localized: "currencyReconciliation.error.rateMissing")
                    return
                }
                let fx: Decimal? = originalAmount != 0
                    ? converted / originalAmount
                    : nil
                try await appViewModel.dataStore.updateTransaction(
                    id: row.transaction.id,
                    UpdateTransactionInput(
                        amount: converted,
                        amount_native: converted,
                        currency: accountCode.code.uppercased(),
                        foreign_amount: originalAmount,
                        foreign_currency: labelCode.code.uppercased(),
                        fx_rate: fx
                    )
                )
            case .delete:
                await appViewModel.dataStore.deleteTransaction(row.transaction)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Today's rate `from` → `to` from USD-pivot `rates` for the PREVIEW;
    /// nil when either side is missing or zero — never a guessed 1.0 (V9).
    /// The save path converts with fresh write rates (M5).
    nonisolated static func fallbackRate(from: String, to: String, rates: [String: Double]) -> Decimal? {
        let src = from.uppercased(), dst = to.uppercased()
        guard src != dst else { return 1 }
        guard let fromRate = rates[src], fromRate != 0, fromRate.isFinite,
              let toRate = rates[dst], toRate != 0, toRate.isFinite else { return nil }
        return Decimal(toRate) / Decimal(fromRate)
    }
}

private struct SuspiciousRow: Identifiable {
    let transaction: Transaction
    let account: Account
    var id: String { transaction.id }
}

/// FX rate resolved for a specific reconciliation row, with provenance so
/// the UI can show "bit-exact pair rate" vs. "historical quote" vs.
/// "approximate" (the default when neither is available).
struct ResolvedRate: Sendable {
    enum Source: Sendable {
        case pair          // extracted from an auto-transfer partner leg
        case historical    // fx-historical quote for the tx's date
    }
    let rate: Decimal
    let source: Source
    let date: String
}

private enum ReconciliationDecision {
    case keepAsAccountCurrency
    case reinterpretAsLabel
    case delete
}

private struct ReconciliationRow: View {
    let row: SuspiciousRow
    let resolved: ResolvedRate?
    /// The rate lookup still runs: the converted preview is a placeholder.
    let ratesPending: Bool
    let onDecision: (ReconciliationDecision) async -> Void

    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.iconSet) private var iconSet
    @State private var isActing = false

    private var labelCode: CurrencyCode? {
        guard let raw = row.transaction.currency else { return nil }
        return Currency(code: raw.uppercased())
    }

    /// Human-readable provenance for the FX rate used. Nil = "today's
    /// live rate" (the fallback) — the UI surfaces an "approximate"
    /// warning for that case.
    private var rateProvenance: (label: String, isApproximate: Bool) {
        guard let resolved else {
            return (String(localized: "currencyReconciliation.rate.approximate"), true)
        }
        switch resolved.source {
        case .pair:
            return (String(localized: "currencyReconciliation.rate.pair"), false)
        case .historical:
            let dateLabel = resolved.date
            return (String(format: String(localized: "currencyReconciliation.rate.historical %@"), dateLabel), false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.transaction.description ?? String(localized: "transaction.untitled"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text("\(iconSet.title(row.account.icon, row.account.name))  ·  \(row.transaction.date)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 16) {
                keepOption
                reinterpretOption
            }

            Button(role: .destructive) {
                Task {
                    isActing = true
                    await onDecision(.delete)
                    isActing = false
                }
            } label: {
                Label(String(localized: "currencyReconciliation.delete"), systemImage: "trash")
                    .font(.caption)
            }
            .disabled(isActing)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var keepOption: some View {
        let amount = row.transaction.amountNative.displayAmount
        Button {
            Task {
                isActing = true
                await onDecision(.keepAsAccountCurrency)
                isActing = false
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "currencyReconciliation.keep.title"))
                    .font(.caption.weight(.semibold))
                Text(TransactionFormView.formatRawAmount(amount, currency: row.account.currencyCode))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.income.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isActing)
    }

    @ViewBuilder
    private var reinterpretOption: some View {
        let cm = appViewModel.currencyManager
        let amount = row.transaction.amountNative.displayAmount
        let accountCode = row.account.currencyCode
        if let labelCode {
            // Same priority as `applyDecision`: resolved rate > today's
            // rate. The preview number must match what actually gets
            // saved.
            let rate: Decimal? = resolved?.rate
                ?? CurrencyReconciliationView.fallbackRate(from: labelCode.code, to: accountCode.code, rates: cm.rates)
            let converted = rate.map { amount * $0 }
            let provenance = rateProvenance

            Button {
                Task {
                    isActing = true
                    await onDecision(.reinterpretAsLabel)
                    isActing = false
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "currencyReconciliation.reinterpret.title"))
                        .font(.caption.weight(.semibold))
                    Text(TransactionFormView.formatRawAmount(amount, currency: labelCode))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(converted.map { "≈ \(TransactionFormView.formatRawAmount($0, currency: accountCode))" } ?? "≈ —")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(provenance.label)
                        .font(.caption2)
                        .foregroundStyle(provenance.isApproximate ? Color.warning : .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isActing || ratesPending)
            .akifiSkeleton(ratesPending)
        }
    }
}
