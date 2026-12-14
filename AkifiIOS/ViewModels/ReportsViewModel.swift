import Foundation

@Observable @MainActor
final class ReportsViewModel {

    // MARK: - State

    var selectedMonth: Date = {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
    }()
    var selectedSegment: ReportSegment = .expense
    var periodMode: PeriodMode = .month

    /// Accounts switched OFF by the user. Empty = every account counts.
    ///
    /// Modelled as an exclusion set rather than a selection because the
    /// actual ask is «everything except that one card» — with a selection
    /// set, adding an account would silently drop it out of every report.
    var excludedAccountIds: Set<String> = []

    /// Categories switched OFF, by id. The filter UI works on names (the
    /// report groups by name, and the same name can exist under several
    /// ids), so toggling «Подарки» excludes every id carrying that name.
    var excludedCategoryIds: Set<String> = []

    /// Sentinel id for rows with no category — lets «Без категории» be
    /// filtered like any other entry.
    static let uncategorizedId = "uncategorized"

    /// Oldest transaction the user has. The pager refuses to step past the
    /// period containing it: walking back into empty 2025 meant paging all
    /// the way forward again to get home.
    var earliestDataDate: Date?

    func includesAccount(_ accountId: String?) -> Bool {
        guard let accountId else { return true }
        return !excludedAccountIds.contains(accountId)
    }

    func includesCategory(_ categoryId: String?) -> Bool {
        !excludedCategoryIds.contains(categoryId ?? Self.uncategorizedId)
    }

    /// A single remaining account — used to label the filter chip and to
    /// pick the PDF's currency. nil when several (or none) are active.
    func soleIncludedAccount(from accounts: [Account]) -> Account? {
        let included = accounts.filter { includesAccount($0.id) }
        return included.count == 1 ? included.first : nil
    }

    /// Custom period bounds (used when `periodMode == .custom`).
    /// Defaults: current month start … today.
    var customStart: Date = {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
    }()
    var customEnd: Date = Calendar.current.startOfDay(for: Date())

    /// What the report shows. Transfers are a separate world from the
    /// category breakdown (no categories — directions between accounts),
    /// hence a dedicated enum instead of overloading `CategoryType`.
    enum ReportSegment: CaseIterable {
        case expense, income, transfers
    }

    /// Bridge for the category-breakdown internals (and the detail sheet),
    /// which only distinguish expense vs income. Never read on the
    /// transfers segment.
    var selectedType: CategoryType { selectedSegment == .income ? .income : .expense }

    enum PeriodMode: CaseIterable {
        case month, quarter, year, custom

        var label: String {
            switch self {
            case .month: String(localized: "filter.month")
            case .quarter: String(localized: "report.quarter")
            case .year: String(localized: "report.year")
            case .custom: String(localized: "report.period.custom")
            }
        }
    }

    /// Applies a user-picked custom range: normalizes to start-of-day and
    /// swaps the bounds if they were entered backwards.
    func setCustomRange(start: Date, end: Date) {
        let cal = Calendar.current
        let s = cal.startOfDay(for: start)
        let e = cal.startOfDay(for: end)
        customStart = min(s, e)
        customEnd = max(s, e)
        periodMode = .custom
    }

    // MARK: - Period Navigation

    func nextPeriod(now: Date = Date()) {
        if let next = nextPeriodDate(now: now) {
            selectedMonth = next
        }
    }

    func previousPeriod() {
        guard periodStep != nil, canGoPrevious else { return }
        selectedMonth = prevPeriodDate()
    }

    /// Start of the period `selectedMonth` falls into under the current
    /// mode. The pager steps from here, not from `selectedMonth` itself:
    /// after month navigation `selectedMonth` can be any month (say
    /// September), and September + 3 months lay in the future, so the
    /// "next" button vanished even though Q4 — which holds today — was next.
    private var currentPeriodStart: Date {
        periodBounds(for: selectedMonth).start
    }

    /// False once the previous period lies entirely before the user's
    /// oldest transaction — there is nothing to show back there, and
    /// walking in means paging all the way back out.
    var canGoPrevious: Bool {
        guard periodStep != nil else { return false }
        guard let earliest = earliestDataDate else { return true }
        let prevEnd = periodBounds(for: prevPeriodDate()).end
        return prevEnd >= Calendar.current.startOfDay(for: earliest)
    }

    /// Start/end of the period `date` falls into, under the current mode.
    func periodBounds(for date: Date) -> (start: Date, end: Date) {
        let cal = Calendar.current
        switch periodMode {
        case .month:
            let start = cal.date(from: cal.dateComponents([.year, .month], from: date))!
            let end = cal.date(byAdding: DateComponents(month: 1, day: -1), to: start)!
            return (start, end)
        case .quarter:
            let month = cal.component(.month, from: date)
            var comps = cal.dateComponents([.year], from: date)
            comps.month = ((month - 1) / 3) * 3 + 1
            comps.day = 1
            let start = cal.date(from: comps)!
            let end = cal.date(byAdding: DateComponents(month: 3, day: -1), to: start)!
            return (start, end)
        case .year:
            let start = cal.date(from: cal.dateComponents([.year], from: date))!
            let end = cal.date(byAdding: DateComponents(year: 1, day: -1), to: start)!
            return (start, end)
        case .custom:
            return (customStart, customEnd)
        }
    }

    /// nil for `.custom` — a free-form range has no natural pager step.
    private var periodStep: (component: Calendar.Component, value: Int)? {
        switch periodMode {
        case .month: (.month, 1)
        case .quarter: (.month, 3)
        case .year: (.year, 1)
        case .custom: nil
        }
    }

    /// Same-length window ending the day before `customStart` — the
    /// "previous period" for PDF comparison when the mode is `.custom`.
    func previousCustomRange() -> (start: Date, end: Date) {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: customStart, to: customEnd).day ?? 0
        let prevEnd = cal.date(byAdding: .day, value: -1, to: customStart)!
        let prevStart = cal.date(byAdding: .day, value: -days, to: prevEnd)!
        return (prevStart, prevEnd)
    }

    // Keep old names for backward compat
    func nextMonth() { nextPeriod() }
    func previousMonth() { previousPeriod() }

    // MARK: - Period Labels

    func periodLabel(_ date: Date) -> String {
        switch periodMode {
        case .month:
            return Self.monthLabelFormatter.string(from: date).capitalizedFirstLetter
        case .quarter:
            let cal = Calendar.current
            let month = cal.component(.month, from: date)
            let quarter = (month - 1) / 3 + 1
            let year = cal.component(.year, from: date)
            return "Q\(quarter) \(year)"
        case .year:
            let cal = Calendar.current
            let year = cal.component(.year, from: date)
            return "\(year)"
        case .custom:
            // The passed date is ignored — the label always describes the
            // stored custom range.
            let cal = Calendar.current
            let sameYear = cal.component(.year, from: customStart) == cal.component(.year, from: customEnd)
            let startFmt = sameYear ? Self.rangeDayFormatter : Self.rangeDayYearFormatter
            return "\(startFmt.string(from: customStart)) – \(Self.rangeDayYearFormatter.string(from: customEnd))"
        }
    }

    func prevPeriodDate() -> Date {
        guard let step = periodStep else { return customStart }
        let cal = Calendar.current
        return cal.date(byAdding: step.component, value: -step.value, to: currentPeriodStart)!
    }

    /// Start of the next period, or nil when that period has not begun yet.
    func nextPeriodDate(now: Date = Date()) -> Date? {
        guard let step = periodStep else { return nil }
        let cal = Calendar.current
        let next = cal.date(byAdding: step.component, value: step.value, to: currentPeriodStart)
        guard let next, next <= now else { return nil }
        return next
    }

    // MARK: - Private formatters

    private static var txDateFormatter: DateFormatter { AppDateFormatters.isoDate }

    /// Parses a stored `yyyy-MM-dd` transaction date (local day).
    static func parseDate(_ raw: String) -> Date? {
        txDateFormatter.date(from: String(raw.prefix(10)))
    }

    private static var monthLabelFormatter: DateFormatter { AppDateFormatters.monthYear }
    private static var shortMonthLabelFormatter: DateFormatter { AppDateFormatters.shortMonthYear }
    private static var rangeDayFormatter: DateFormatter { AppDateFormatters.dayMonth }
    private static var rangeDayYearFormatter: DateFormatter { AppDateFormatters.dayMonthYear }

    // MARK: - Filtered transactions (respects periodMode)

    func monthTransactions(from all: [Transaction]) -> [Transaction] {
        all.filter { tx in
            guard includesAccount(tx.accountId), includesCategory(tx.categoryId) else { return false }
            guard let txDate = Self.txDateFormatter.date(from: tx.date) else { return false }
            return isInSelectedPeriod(txDate)
        }
    }

    /// The pure period predicate, shared by the category path (which also
    /// filters by account) and the transfers path (which must NOT pre-filter
    /// by account — a direction matches when EITHER leg touches the account).
    func isInSelectedPeriod(_ txDate: Date) -> Bool {
        let calendar = Calendar.current
        switch periodMode {
        case .month:
            let sel = calendar.dateComponents([.year, .month], from: selectedMonth)
            let txC = calendar.dateComponents([.year, .month], from: txDate)
            return txC.year == sel.year && txC.month == sel.month

        case .quarter:
            let selYear = calendar.component(.year, from: selectedMonth)
            let selMonth = calendar.component(.month, from: selectedMonth)
            let selQuarter = (selMonth - 1) / 3
            let txYear = calendar.component(.year, from: txDate)
            let txMonth = calendar.component(.month, from: txDate)
            let txQuarter = (txMonth - 1) / 3
            return txYear == selYear && txQuarter == selQuarter

        case .year:
            let selYear = calendar.component(.year, from: selectedMonth)
            let txYear = calendar.component(.year, from: txDate)
            return txYear == selYear

        case .custom:
            // tx dates parse to midnight; bounds are start-of-day → both
            // boundaries are inclusive.
            return txDate >= customStart && txDate <= customEnd
        }
    }

    // MARK: - Computed: totals

    // ADR-001: totals are summed across accounts that may be in different
    // currencies, so each amount_native must be FX-normalized into the
    // user's base currency before aggregation. Using `tx.amount` directly
    // let VND/USD rows appear at nominal value.
    //
    // Settings → «Итоги»: «Обзор» is every account together, so a transfer
    // between them never counts — a loan does when «Долги в итогах» is on.
    func monthIncome(from transactions: [Transaction], dataStore: DataStore) -> Int64 {
        transactions
            .filter { dataStore.totalsRole(of: $0, scopeAccountId: nil)?.direction == .income }
            .reduce(Int64(0)) { $0 + abs(dataStore.amountInBase($1)) }
    }

    func monthExpense(from transactions: [Transaction], dataStore: DataStore) -> Int64 {
        transactions
            .filter { dataStore.totalsRole(of: $0, scopeAccountId: nil)?.direction == .expense }
            .reduce(Int64(0)) { $0 + abs(dataStore.amountInBase($1)) }
    }

    func monthCashflow(from transactions: [Transaction], dataStore: DataStore) -> Int64 {
        monthIncome(from: transactions, dataStore: dataStore)
            - monthExpense(from: transactions, dataStore: dataStore)
    }

    // MARK: - Computed: category breakdown

    struct CategoryBreakdownItem: Identifiable, Sendable {
        var id: String { category.id }
        let category: Category
        let amount: Int64
        let percentage: Double
        let txCount: Int
    }

    func categoryBreakdown(
        from transactions: [Transaction],
        categories: [Category],
        dataStore: DataStore
    ) -> [CategoryBreakdownItem] {
        let monthTxs = monthTransactions(from: transactions)
        // Settings → «Итоги»: a counted loan is the «Долги» slice (every
        // account together — a transfer between them never counts).
        let wanted: TotalsRole.Direction = selectedType == .income ? .income : .expense
        var sliceById: [String: String] = [:]
        let filtered = monthTxs.filter { tx in
            guard let slice = TotalsSlice.id(of: tx, role: dataStore.totalsRole(of: tx, scopeAccountId: nil), wanted: wanted) else { return false }
            sliceById[tx.id] = slice
            return true
        }

        let total = filtered.reduce(Int64(0)) { $0 + abs(dataStore.amountInBase($1)) }
        guard total > 0 else { return [] }

        let categoryIndex = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let fallbackCategory = Category(
            id: "uncategorized",
            userId: "",
            accountId: nil,
            name: String(localized: "transaction.noCategory"),
            icon: "💰",
            color: "#94A3B8",
            type: selectedType,
            isActive: true,
            createdAt: nil
        )

        // Group by display name (not ID) to merge same-name categories
        // from shared accounts (e.g. both users have "Кофе" with different IDs).
        var byNameAmount: [String: Int64] = [:]
        var byNameCount: [String: Int] = [:]
        var byNameCategory: [String: Category] = [:]

        for tx in filtered {
            let slice = sliceById[tx.id] ?? ""
            let cat: Category
            if TotalsSlice.isSynthetic(slice) {
                cat = Category(
                    id: slice, userId: "", accountId: nil,
                    name: TotalsSlice.name(slice), icon: TotalsSlice.icon(slice), color: TotalsSlice.color(slice),
                    type: selectedType, isActive: true, createdAt: nil
                )
            } else {
                cat = tx.categoryId.flatMap { categoryIndex[$0] } ?? fallbackCategory
            }
            // A user category named «Долги» stays apart from the loans slice.
            let key = TotalsSlice.isSynthetic(slice) ? slice : cat.name
            byNameAmount[key, default: 0] += abs(dataStore.amountInBase(tx))
            byNameCount[key, default: 0] += 1
            if byNameCategory[key] == nil { byNameCategory[key] = cat }
        }

        return byNameAmount.compactMap { name, amount in
            guard let cat = byNameCategory[name] else { return nil }
            let percentage = Double(amount) / Double(total) * 100.0
            let count = byNameCount[name, default: 0]
            return CategoryBreakdownItem(
                category: cat,
                amount: amount,
                percentage: percentage,
                txCount: count
            )
        }
        .sorted { $0.amount > $1.amount }
    }

    /// The transactions behind one slice of the category breakdown.
    ///
    /// Mirrors `categoryBreakdown`'s filters exactly — same period, same
    /// account, same transaction type. The type check is the load-bearing
    /// one: categories are grouped by NAME, and an expense category can
    /// share its name with an income one ("Подарки"). Without it the
    /// Income drill-down lists expenses rendered with a "+" and green,
    /// contradicting the header total that correctly excluded them.
    func transactions(
        inCategoryNamed name: String,
        from transactions: [Transaction],
        categories: [Category],
        categoryId: String? = nil,
        dataStore: DataStore? = nil
    ) -> [Transaction] {
        // The «Долги» slice of Settings → «Итоги»: the loans it counted.
        if let categoryId, TotalsSlice.isSynthetic(categoryId), let dataStore {
            let wanted: TotalsRole.Direction = selectedType == .income ? .income : .expense
            return monthTransactions(from: transactions).filter { tx in
                TotalsSlice.id(of: tx, role: dataStore.totalsRole(of: tx, scopeAccountId: nil), wanted: wanted) == categoryId
            }
        }
        let categoryIndex = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fallbackName = String(localized: "transaction.noCategory")
        return monthTransactions(from: transactions).filter { tx in
            guard !tx.isTransfer,
                  (selectedType == .expense && tx.type == .expense) ||
                  (selectedType == .income && tx.type == .income)
            else { return false }
            let resolved = tx.categoryId.flatMap { categoryIndex[$0] }
            return (resolved?.name ?? fallbackName) == name
        }
    }

    // MARK: - Computed: transfer breakdown (directions between accounts)

    struct TransferBreakdownItem: Identifiable, Sendable {
        var id: String { directionKey }
        let directionKey: String        // "\(fromId ?? "ext")→\(toId ?? "ext")"
        let fromAccountId: String?      // nil = external / not visible (RLS)
        let toAccountId: String?
        let fromLabel: String           // "💳 Тинькофф" or localized "external"
        let toLabel: String
        let fromIcon: String            // account emoji for the donut label
        let colorHex: String            // deterministic palette color
        let amount: Int64               // FX-normalized, base currency kopecks
        let percentage: Double
        let txCount: Int                // transfer operations (groups), not legs
    }

    /// Groups the period's transfers into directions «Счёт А → Счёт Б».
    ///
    /// Legs sharing a `transferGroupId` collapse into ONE operation; the
    /// expense leg is canonical (its account is the source, its amount is
    /// what the user sent — correct for cross-currency pairs). A missing
    /// pair leg (partner's account hidden by RLS, or legacy solo rows)
    /// becomes an "external" endpoint. A→B and B→A stay separate.
    func transferBreakdown(from transactions: [Transaction], dataStore: DataStore) -> [TransferBreakdownItem] {
        let periodTransfers = transactions.filter { tx in
            guard tx.isTransfer else { return false }
            guard let d = Self.txDateFormatter.date(from: tx.date) else { return false }
            return isInSelectedPeriod(d)
        }
        guard !periodTransfers.isEmpty else { return [] }

        var groups: [String: [Transaction]] = [:]
        var solos: [Transaction] = []
        for tx in periodTransfers {
            if let gid = tx.transferGroupId {
                groups[gid, default: []].append(tx)
            } else {
                solos.append(tx)
            }
        }

        struct Direction {
            let from: String?
            let to: String?
            let amount: Int64
        }
        var directions: [Direction] = []

        for legs in groups.values {
            // Legacy legs may carry type == .transfer with the sign encoding
            // the direction (see TransactionRowView.transferDirectionText).
            let outLeg = legs.first { $0.type == .expense || ($0.type == .transfer && $0.amountNative < 0) }
            let inLeg = legs.first { $0.type == .income || ($0.type == .transfer && $0.amountNative > 0) }
            if let out = outLeg {
                directions.append(Direction(
                    from: out.accountId,
                    to: inLeg?.accountId,
                    amount: abs(dataStore.amountInBase(out))
                ))
            } else if let inc = inLeg {
                directions.append(Direction(
                    from: nil,
                    to: inc.accountId,
                    amount: abs(dataStore.amountInBase(inc))
                ))
            }
        }
        for tx in solos {
            let amount = dataStore.amountInBase(tx)
            // A leg whose pair is hidden is still an expense/income row
            // stored positive — its type, not its sign, says which way (M9).
            if tx.movesMoneyOut {
                directions.append(Direction(from: tx.accountId, to: nil, amount: abs(amount)))
            } else {
                directions.append(Direction(from: nil, to: tx.accountId, amount: abs(amount)))
            }
        }

        // Account filter: a direction drops out as soon as one of its known
        // endpoints is switched off — an excluded account should not have
        // its movements surface through the other leg either.
        let visible = excludedAccountIds.isEmpty
            ? directions
            : directions.filter { includesAccount($0.from) && includesAccount($0.to) }

        var amountByKey: [String: Int64] = [:]
        var countByKey: [String: Int] = [:]
        var endpointsByKey: [String: (from: String?, to: String?)] = [:]
        for d in visible {
            let key = "\(d.from ?? "ext")→\(d.to ?? "ext")"
            amountByKey[key, default: 0] += d.amount
            countByKey[key, default: 0] += 1
            if endpointsByKey[key] == nil { endpointsByKey[key] = (d.from, d.to) }
        }

        let total = amountByKey.values.reduce(Int64(0), +)
        guard total > 0 else { return [] }

        let accountsById = dataStore.currencyContext.accountsById
        let externalLabel = String(localized: "report.transfers.externalAccount")

        func label(for accountId: String?) -> String {
            guard let accountId, let acc = accountsById[accountId] else { return externalLabel }
            return IconSet.stored.title(acc.icon, acc.name)
        }

        return amountByKey.map { key, amount in
            let endpoints = endpointsByKey[key] ?? (nil, nil)
            let fromIcon = endpoints.from.flatMap { accountsById[$0]?.icon } ?? "↔️"
            return TransferBreakdownItem(
                directionKey: key,
                fromAccountId: endpoints.from,
                toAccountId: endpoints.to,
                fromLabel: label(for: endpoints.from),
                toLabel: label(for: endpoints.to),
                fromIcon: fromIcon,
                colorHex: Self.directionColor(for: key),
                amount: amount,
                percentage: Double(amount) / Double(total) * 100.0,
                txCount: countByKey[key, default: 0]
            )
        }
        .sorted { $0.amount > $1.amount }
    }

    private static let directionPalette = [
        "#60A5FA", "#4ADE80", "#F472B6", "#FBBF24",
        "#A78BFA", "#FB923C", "#F87171", "#34D399"
    ]

    /// Deterministic color per direction — djb2 over the key, NOT Swift's
    /// seeded `hashValue` (which changes across launches).
    static func directionColor(for key: String) -> String {
        var hash: UInt64 = 5381
        for byte in key.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        return directionPalette[Int(hash % UInt64(directionPalette.count))]
    }

    // MARK: - Computed: daily balance trend

    struct DailyBalancePoint: Identifiable, Sendable {
        let id = UUID()
        let date: Date
        let balance: Double
    }

    func dailyBalanceTrend(from transactions: [Transaction], dataStore: DataStore) -> [DailyBalancePoint] {
        let calendar = Calendar.current

        let comps = calendar.dateComponents([.year, .month], from: selectedMonth)
        guard let monthStart = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else {
            return []
        }

        var dailyNet: [Int: Int64] = [:]

        for tx in transactions {
            // Settings → «Итоги»: a counted loan moves the line too.
            guard let counted = dataStore.totalsRole(of: tx, scopeAccountId: nil) else { continue }
            guard let txDate = Self.txDateFormatter.date(from: tx.date) else { continue }
            let day = calendar.component(.day, from: txDate)

            let amount = abs(dataStore.amountInBase(tx))
            let signed: Int64 = counted.direction == .income ? amount : -amount
            dailyNet[day, default: 0] += signed
        }

        var cumulative: Double = 0
        var result: [DailyBalancePoint] = []

        for day in range {
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) else { continue }
            let net = dailyNet[day, default: 0]
            cumulative += Double(net) / 100.0
            result.append(DailyBalancePoint(date: date, balance: cumulative))
        }

        return result
    }

    // MARK: - Months list

    var months: [Date] {
        let calendar = Calendar.current
        let now = Date()
        let currentComps = calendar.dateComponents([.year, .month], from: now)
        guard let currentMonthStart = calendar.date(from: currentComps) else { return [] }

        return (0..<12).reversed().compactMap { offset in
            calendar.date(byAdding: .month, value: -offset, to: currentMonthStart)
        }
    }

    // MARK: - Labels

    func monthLabel(_ date: Date) -> String {
        Self.monthLabelFormatter.string(from: date).capitalizedFirstLetter
    }

    func shortMonthLabel(_ date: Date) -> String {
        Self.shortMonthLabelFormatter.string(from: date).capitalizedFirstLetter
    }
}

// MARK: - String helper

private extension String {
    var capitalizedFirstLetter: String {
        guard let first = self.first else { return self }
        return String(first).uppercased() + self.dropFirst()
    }
}
