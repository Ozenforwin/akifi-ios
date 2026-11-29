import SwiftUI

/// «Долги» — every person who owes me or whom I owe, one debt account each
/// (contract §A). System list, insetGrouped; content stays content.
struct DebtsListView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var showAddPerson = false
    @State private var showClosed = false

    private var dataStore: DataStore { appViewModel.dataStore }
    private var debts: DebtsStore { appViewModel.debts }
    private var cm: CurrencyManager { appViewModel.currencyManager }

    var body: some View {
        let entries = debts.entries(dataStore: dataStore)
        let open = entries.filter(\.isOpen)
        let closed = entries.filter(\.isClosed)
        let totals = DebtMath.totals(entries)
        // Before the first summary (and the session's first load) an empty
        // list means «not loaded yet», not «no debts»: rows in their real
        // shape, redacted — it was a spinner, and a pull on an empty list
        // brought the spinner back over «Нет долгов».
        let isSkeleton = AkifiLoadState.showsSkeleton(
            hasLoaded: debts.hasLoaded && appViewModel.isInitialLoadComplete,
            hasData: !entries.isEmpty
        )

        List {
            if isSkeleton {
                Section {
                    DebtTotalsRow(total: DebtsSummary.Total(currency: "RUB", owedToMe: 2_000_00, iOwe: 1_000_00, openCount: 3),
                                  showsCurrency: false)
                        .akifiSkeleton(true)
                }
                Section {
                    ForEach(DebtsStore.skeletonEntries) { entry in
                        DebtRow(entry: entry)
                            .akifiSkeleton(true)
                    }
                }
            }

            if !totals.isEmpty {
                Section {
                    ForEach(totals, id: \.currency) { total in
                        DebtTotalsRow(total: total, showsCurrency: totals.count > 1)
                    }
                } footer: {
                    if debts.isOffline {
                        Label(String(localized: "debts.offline"), systemImage: "wifi.slash")
                    }
                }
            }

            if !open.isEmpty {
                Section(String(localized: "debts.section.open")) {
                    ForEach(open) { entry in
                        NavigationLink {
                            DebtDetailView(accountId: entry.accountId)
                        } label: {
                            DebtRow(entry: entry)
                        }
                    }
                }
            }

            if !closed.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showClosed) {
                        ForEach(closed) { entry in
                            NavigationLink {
                                DebtDetailView(accountId: entry.accountId)
                            } label: {
                                DebtRow(entry: entry)
                            }
                        }
                    } label: {
                        Text(String(localized: "debts.section.closed \(closed.count)"))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if entries.isEmpty && !isSkeleton {
                EmptyStateView(
                    title: String(localized: "debts.empty.title"),
                    systemImage: "person.2",
                    description: String(localized: "debts.empty.body"),
                    actionTitle: String(localized: "debts.addPerson")
                ) {
                    showAddPerson = true
                }
            }
        }
        .navigationTitle(String(localized: "debts.title"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAddPerson = true
                } label: {
                    Label(String(localized: "debts.addPerson"), systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddPerson) {
            DebtFormSheet(mode: .create(initial: nil))
        }
        .task {
            await debts.refresh(dataStore: dataStore)
        }
        .refreshable {
            await dataStore.loadAll()
            await debts.refresh(dataStore: dataStore)
        }
    }
}

/// «Мне должны» / «Я должен» for one currency.
struct DebtTotalsRow: View {
    let total: DebtsSummary.Total
    let showsCurrency: Bool
    @Environment(AppViewModel.self) private var appViewModel

    var body: some View {
        let cm = appViewModel.currencyManager
        HStack(alignment: .top) {
            column(
                title: String(localized: "debts.totals.owedToMe"),
                value: DebtFormat.amount(total.owedToMe, currency: total.currency, cm: cm),
                color: total.owedToMe > 0 ? .income : .secondary
            )
            Spacer(minLength: 12)
            column(
                title: String(localized: "debts.totals.iOwe"),
                value: DebtFormat.amount(total.iOwe, currency: total.currency, cm: cm),
                color: total.iOwe > 0 ? .expense : .secondary
            )
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func column(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(showsCurrency ? "\(title) · \(total.currency)" : title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
    }
}

/// The «Долги» content card for Home (below the accounts) and Net Worth:
/// one line «мне должны / я должен» in the display currency. Plain grouped
/// content background, 20 pt continuous corners, no shadow (liquid-glass.md).
struct DebtsSummaryCard: View {
    @Environment(AppViewModel.self) private var appViewModel
    @ScaledMetric(relativeTo: .body) private var iconTileSize: CGFloat = 36

    /// «Долги» tint on Home (teal — not a money-direction colour).
    static let tint = Color(hex: "#0D9488")

    var body: some View {
        let dataStore = appViewModel.dataStore
        let cm = appViewModel.currencyManager
        let entries = appViewModel.debts.entries(dataStore: dataStore)
        let open = entries.filter(\.isOpen)
        let converted = DebtMath.convertedTotals(DebtMath.totals(entries), to: cm.selectedCurrency.code, rates: cm.rates)
        let overdue = open.filter(\.isOverdue).count

        // Same anatomy as the other Home cards (shared account, deposits):
        // tinted icon tile, subheadline title, caption subtitle, chevron,
        // `.akifiCard()`.
        HStack(spacing: 12) {
            Image(systemName: "person.line.dotted.person.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Self.tint)
                .frame(width: iconTileSize, height: iconTileSize)
                .background(Self.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(String(localized: "debts.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if overdue > 0 {
                        Text(String(localized: "debts.overdue.count \(overdue)"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.warning)
                    }
                }
                if open.isEmpty {
                    Text(String(localized: "debts.card.empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { owedText(converted.owedToMe, cm); oweText(converted.iOwe, cm) }
                        VStack(alignment: .leading, spacing: 2) { owedText(converted.owedToMe, cm); oweText(converted.iOwe, cm) }
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .akifiCard()
        .contentShape(RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func owedText(_ value: Int64, _ cm: CurrencyManager) -> some View {
        Text(String(localized: "debts.card.owedToMe \(cm.formatInCurrency(Decimal(value) / 100, currency: cm.selectedCurrency))"))
            .font(.caption.monospacedDigit())
            .foregroundStyle(value > 0 ? Color.income : .secondary)
    }

    private func oweText(_ value: Int64, _ cm: CurrencyManager) -> some View {
        Text(String(localized: "debts.card.iOwe \(cm.formatInCurrency(Decimal(value) / 100, currency: cm.selectedCurrency))"))
            .font(.caption.monospacedDigit())
            .foregroundStyle(value > 0 ? Color.expense : .secondary)
    }
}

/// Home entry point: the card, linking to the «Долги» screen. Refreshes the
/// summary whenever the store finishes a full load.
struct DebtsHomeEntry: View {
    @Environment(AppViewModel.self) private var appViewModel

    var body: some View {
        NavigationLink {
            DebtsListView()
        } label: {
            DebtsSummaryCard()
        }
        .buttonStyle(.plain)
        // Re-asks the server when a debt appears or disappears (the store's
        // load timestamps are not observable).
        .task(id: appViewModel.dataStore.debtAccounts.map(\.id)) {
            await appViewModel.debts.refresh(dataStore: appViewModel.dataStore, maxAge: 120)
        }
    }
}
