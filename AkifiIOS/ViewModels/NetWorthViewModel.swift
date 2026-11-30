import Foundation
import Observation

/// Observable facade over the net-worth feature. Owns the three collections
/// (assets, liabilities, snapshots), the current `Breakdown`, and the
/// CRUD + snapshot-capture operations exposed to the UI.
///
/// Created once by `NetWorthDashboardView` (via `@State`) — any sub-view
/// that needs CRUD should call methods on this VM, not directly on the
/// repos, so the local arrays stay in sync without a full reload.
@MainActor
@Observable
final class NetWorthViewModel {
    var assets: [Asset] = []
    var liabilities: [Liability] = []
    var snapshots: [NetWorthSnapshot] = []
    var breakdown: NetWorthCalculator.Breakdown?
    /// Open «Долги» (set by the dashboard from `DebtsStore`): owed-to-me
    /// counts as an asset, I-owe as a liability (contract §A7.6).
    var debtEntries: [DebtEntry] = []

    /// Lightweight FIRE summary for the dashboard tease card. Populated
    /// alongside `breakdown` whenever `recomputeBreakdown` runs and the
    /// caller passes a transactions/subscriptions snapshot. `hasEnoughData
    /// == false` means the dashboard hides the row.
    var fireSnippet: FIRESnippet?

    var isLoading = false
    var errorMessage: String?
    /// The first load came back (or failed). Until then `breakdown` is nil
    /// and the lists are empty: the screens show placeholders, not «0 ₽»
    /// and «Добавьте актив».
    private(set) var hasLoaded = false

    private let assetRepo = AssetRepository()
    private let liabilityRepo = LiabilityRepository()
    private let snapshotRepo = NetWorthSnapshotRepository()

    /// The last `load` got assets, liabilities AND snapshots.
    @ObservationIgnored private(set) var hasLoadedAllCollections = false

    /// A snapshot is the stored net worth of the day — the history chart
    /// and the server-side digests read it back. Writing one from partial
    /// data (debts failed to load → net worth too high; balances still from
    /// the offline cache) overwrites the day with a wrong number. Capture
    /// only when every input is fresh (Y8): all three collections loaded
    /// AND `DataStore` has completed a server refresh of accounts and
    /// transactions in this session.
    static func canCaptureSnapshot(allFetchesSucceeded: Bool, dataStore: DataStore) -> Bool {
        allFetchesSucceeded && dataStore.lastCompleteLoadAt != nil
    }

    /// A stored snapshot's net worth in today's base currency, for the
    /// history chart (V9). Snapshots keep the currency they were taken in;
    /// after the user switched the base from ₽ to $ the chart plotted
    /// 1 000 000 (₽) next to 11 000 ($) — a "99 % drop". Converted at
    /// today's rates (no historical ones are stored); nil when a rate is
    /// missing, so the point is left out instead of drawn at 1:1.
    nonisolated static func chartNetWorth(
        of snapshot: NetWorthSnapshot,
        baseCurrency: String,
        rates: [String: Decimal]
    ) -> Int64? {
        let from = snapshot.currency.uppercased()
        let to = baseCurrency.uppercased()
        guard from != to else { return snapshot.netWorth }
        guard let fromRate = rates[from], fromRate != 0,
              let toRate = rates[to], toRate != 0 else { return nil }
        return NetWorthCalculator.convert(amount: snapshot.netWorth, from: from, to: to, rates: rates)
    }

    /// Fetches assets + liabilities + snapshots in parallel, recomputes
    /// the breakdown, and (if today's snapshot is missing) automatically
    /// captures it. Failures are non-fatal — the VM surfaces the last
    /// error via `errorMessage` but keeps whatever partial state loaded.
    func load(dataStore: DataStore, currencyManager: CurrencyManager) async {
        isLoading = true
        errorMessage = nil

        async let assetsFetch = assetRepo.fetchAll()
        async let liabilitiesFetch = liabilityRepo.fetchAll()
        async let snapshotsFetch = snapshotRepo.fetchForUser(limit: 365)

        var allFetched = true
        do { assets = try await assetsFetch }
        catch { allFetched = false; errorMessage = error.localizedDescription; AppLogger.data.warning("assets: \(error.localizedDescription)") }

        do { liabilities = try await liabilitiesFetch }
        catch { allFetched = false; errorMessage = error.localizedDescription; AppLogger.data.warning("liabilities: \(error.localizedDescription)") }

        do { snapshots = try await snapshotsFetch }
        catch { allFetched = false; errorMessage = error.localizedDescription; AppLogger.data.warning("snapshots: \(error.localizedDescription)") }
        hasLoadedAllCollections = allFetched

        // Recompute breakdown locally — always in the user's base currency
        // (dataCurrency), not the display currency, so stored snapshots
        // remain consistent even if the user toggles display currencies.
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
        // Shown now — the snapshot write below doesn't hold the screen.
        hasLoaded = true

        // Auto-capture today's snapshot if we don't have one yet. Skipped
        // silently on failure so a broken write doesn't block the dashboard.
        let today = NetWorthSnapshotRepository.dateFormatter.string(from: Date())
        // Today's row in ANOTHER currency (the base was just switched) is
        // re-captured in the current one.
        let alreadyCapturedToday = snapshots.contains {
            $0.snapshotDate == today
                && $0.currency.uppercased() == currencyManager.dataCurrency.code.uppercased()
        }
        if !alreadyCapturedToday,
           Self.canCaptureSnapshot(allFetchesSucceeded: allFetched, dataStore: dataStore),
           let breakdown {
            let base = currencyManager.dataCurrency.code
            do {
                let snap = try await snapshotRepo.upsertToday(
                    accountsTotal: breakdown.accountsTotal,
                    assetsTotal: breakdown.assetsTotal,
                    liabilitiesTotal: breakdown.liabilitiesTotal,
                    netWorth: breakdown.netWorth,
                    currency: base
                )
                // Replace today's row (re-captured in a new currency) or
                // prepend, so the chart picks it up without a refetch.
                if let idx = snapshots.firstIndex(where: { $0.snapshotDate == snap.snapshotDate }) {
                    snapshots[idx] = snap
                } else {
                    snapshots.insert(snap, at: 0)
                }
            } catch {
                AppLogger.data.warning("snapshot upsert failed: \(error.localizedDescription)")
            }
        }

        isLoading = false
    }

    /// Manually capture a fresh snapshot (used by a future "refresh" button
    /// + triggered on significant changes). Idempotent — overwrites today's
    /// existing row if present.
    func captureSnapshot(dataStore: DataStore, currencyManager: CurrencyManager) async {
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
        guard Self.canCaptureSnapshot(allFetchesSucceeded: hasLoadedAllCollections, dataStore: dataStore),
              let breakdown else { return }
        let base = currencyManager.dataCurrency.code
        do {
            let snap = try await snapshotRepo.upsertToday(
                accountsTotal: breakdown.accountsTotal,
                assetsTotal: breakdown.assetsTotal,
                liabilitiesTotal: breakdown.liabilitiesTotal,
                netWorth: breakdown.netWorth,
                currency: base
            )
            // Replace today's row if it already existed, else prepend.
            if let idx = snapshots.firstIndex(where: { $0.snapshotDate == snap.snapshotDate }) {
                snapshots[idx] = snap
            } else {
                snapshots.insert(snap, at: 0)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Asset CRUD

    /// CRUD methods are `throws` so the calling form (AssetFormView) can
    /// catch a backend reject — RLS, FK failures, NOT NULL violations —
    /// and show the message in an alert instead of dismissing silently.
    /// A successful path still publishes through `assets` / `breakdown`
    /// for the dashboard to react.
    func createAsset(_ input: CreateAssetInput,
                     dataStore: DataStore,
                     currencyManager: CurrencyManager) async throws {
        let asset = try await assetRepo.create(input)
        assets.insert(asset, at: 0)
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    func updateAsset(id: String, _ input: UpdateAssetInput,
                     dataStore: DataStore,
                     currencyManager: CurrencyManager) async throws {
        try await assetRepo.update(id: id, input)
        // Refetch that one row — simpler than reconstructing locally
        // given PATCH requests don't echo the full row.
        assets = try await assetRepo.fetchAll()
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    func deleteAsset(id: String,
                     dataStore: DataStore,
                     currencyManager: CurrencyManager) async throws {
        try await assetRepo.delete(id: id)
        assets.removeAll { $0.id == id }
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    // MARK: - Liability CRUD

    /// `throws` like the asset CRUD (V4): the form shows the error and
    /// stays open. These used to write `errorMessage`, which no screen
    /// shows — the form closed with a "success" haptic and the debt never
    /// appeared.
    func createLiability(_ input: CreateLiabilityInput,
                         dataStore: DataStore,
                         currencyManager: CurrencyManager) async throws {
        let liab = try await liabilityRepo.create(input)
        liabilities.insert(liab, at: 0)
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    func updateLiability(id: String, _ input: UpdateLiabilityInput,
                         dataStore: DataStore,
                         currencyManager: CurrencyManager) async throws {
        try await liabilityRepo.update(id: id, input)
        liabilities = try await liabilityRepo.fetchAll()
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    func deleteLiability(id: String,
                         dataStore: DataStore,
                         currencyManager: CurrencyManager) async throws {
        try await liabilityRepo.delete(id: id)
        liabilities.removeAll { $0.id == id }
        recomputeBreakdown(dataStore: dataStore, currencyManager: currencyManager)
    }

    // MARK: - Private helpers

    /// Rebuilds `breakdown` from the current `assets`, `liabilities`, and
    /// account balances in `dataStore`. Called after every mutation so
    /// the dashboard re-renders without a network round-trip.
    func recomputeBreakdown(dataStore: DataStore, currencyManager: CurrencyManager) {
        // `dataStore.balance(for:)` already returns the balance normalized
        // into base currency (see DataStore.rebuildCaches). Pass the base
        // currency as the "from" side so the calculator's per-account FX
        // step becomes a no-op and doesn't double-convert.
        let baseCode = currencyManager.dataCurrency.code
        let accountBalances: [(accountCurrency: String, amount: Int64)] = dataStore.accounts.map {
            (baseCode, dataStore.balance(for: $0))
        }

        // CurrencyManager.rates uses Double for historical reasons; convert
        // to Decimal at the boundary so the calculator stays precision-safe.
        let rates: [String: Decimal] = currencyManager.rates.reduce(into: [:]) { acc, pair in
            acc[pair.key] = Decimal(pair.value)
        }

        breakdown = NetWorthCalculator.compute(
            accountBalances: accountBalances,
            assets: assets,
            liabilities: liabilities,
            fxRates: rates,
            baseCurrency: currencyManager.dataCurrency,
            debtBalances: DebtMath.netWorthBalances(debtEntries)
        )

        // FIRE snippet for the dashboard tease — quick savings-rate
        // sweep + projection at "invest 100% of net" baseline. The
        // dedicated FIRE screen owns the slider; this is purely a teaser.
        let accountsById = dataStore.currencyContext.accountsById
        let rate = SavingsRateCalculator.compute(
            transactions: dataStore.transactions,
            subscriptions: dataStore.subscriptions,
            accountsById: accountsById,
            fxRates: rates,
            baseCode: baseCode
        )
        let hasEnough = rate.sampleMonths >= 2 && rate.avgMonthlyExpense > 0
        if hasEnough, let breakdown {
            // Investable-only NW (matches FIREViewModel default).
            let investableCategories: Set<AssetCategory> = [.investment, .crypto, .cash]
            var nw = breakdown.accountsTotal
            for (category, amount) in breakdown.byAssetCategory where investableCategories.contains(category) {
                nw += amount
            }
            nw -= breakdown.liabilitiesTotal
            let projection = FIREProjector.project(
                currentNetWorth: nw,
                monthlyContribution: max(rate.avgMonthlyNet, 0),
                monthlyExpenses: rate.avgMonthlyExpense + rate.monthlySubscriptionCost
            )
            fireSnippet = FIRESnippet(
                yearsToFIRE: projection.yearsToFIRE,
                confidence: rate.confidence,
                hasEnoughData: true
            )
        } else {
            fireSnippet = FIRESnippet(
                yearsToFIRE: nil,
                confidence: rate.confidence,
                hasEnoughData: false
            )
        }
    }
}
