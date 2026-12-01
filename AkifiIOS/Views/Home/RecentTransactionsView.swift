import SwiftUI

struct RecentTransactionsView: View {
    @Environment(AppViewModel.self) private var appViewModel
    let transactions: [Transaction]
    let categories: [Category]
    /// The account Home shows (nil: all): rows don't repeat its name and
    /// the day totals are its own.
    var scopeAccountId: String?
    var onEdit: ((Transaction) -> Void)?
    var onDelete: ((Transaction) -> Void)?

    /// Rendered height of every row, by transaction id. The list sits inside
    /// Home's scroll view with its own scrolling off, so it needs an explicit
    /// height; measuring the rows (instead of a fixed 88 pt per row) keeps
    /// the last rows from being cut off at large Dynamic Type sizes.
    @State private var rowHeights: [String: CGFloat] = [:]
    /// The content height: the last row's bottom below the list's top.
    @State private var contentBottom: CGFloat = 0
    @State private var probe = ListHeightProbe()

    /// The list's height: its measured content; until the end marker has
    /// been laid out (it must be on screen to be measured), a generous
    /// guess that fits every row.
    nonisolated static func fittedHeight(measured: CGFloat, rows: Int, groups: Int) -> CGFloat {
        let guess = CGFloat(rows) * 84 + CGFloat(groups) * 72 + 40
        // Nothing measured yet reads as ~0: a list that short would never
        // lay its rows out to be measured.
        guard measured > 40, measured < guess * 3 else { return guess }
        return measured.rounded(.up)
    }

    nonisolated static let maxRows = 10
    nonisolated static let sectionInset: CGFloat = 16
    /// Height assumed for a row / a day heading until measured.
    nonisolated static let estimatedRowHeight: CGFloat = 64
    nonisolated static let estimatedHeaderHeight: CGFloat = 40

    nonisolated static func headerKey(_ day: String) -> String { "day:" + day }

    /// Height of the non-scrolling list: every measured row and day heading
    /// (the estimates until measured). Rows sit edge to edge in their day's
    /// card — no insets between them.
    nonisolated static func listHeight(
        rowIds: [String],
        headerIds: [String] = [],
        measured: [String: CGFloat],
        estimate: CGFloat = estimatedRowHeight,
        headerEstimate: CGFloat = estimatedHeaderHeight
    ) -> CGFloat {
        let rows = rowIds.reduce(0) { $0 + (measured[$1] ?? estimate) }
        let headers = headerIds.reduce(0) { $0 + (measured[$1] ?? headerEstimate) }
        return rows + headers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "home.recentTransactions"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if transactions.isEmpty {
                // Аки instead of a tray symbol (Vladimir, UX audit 2026-11-29).
                EmptyStateView(
                    title: String(localized: "home.noTransactions"),
                    systemImage: "tray",
                    description: String(localized: "home.addFirstTransaction")
                )
                .akifiCard()
            } else {
                let rows = Array(transactions.prefix(Self.maxRows))
                let groups = TransactionDayGrouping.groups(rows)
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.transactions) { transaction in
                                TransactionRowView(
                                    transaction: transaction,
                                    category: categories.first { $0.id == transaction.categoryId },
                                    showsAccount: scopeAccountId == nil
                                )
                                // Where the content ends (the last row's
                                // bottom): the list doesn't scroll — Home
                                // does — so its frame is exactly this tall.
                                // The end of the content, on screen (see
                                // `ListHeightProbe`).
                                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
                                    guard transaction.id == rows.last?.id else { return }
                                    probe.bottom = bottom
                                    probe.settle { contentBottom = $0 }
                                }
                                .transactionSectionRow(
                                    onTap: { onEdit?(transaction) },
                                    onEdit: onEdit.map { edit in { edit(transaction) } },
                                    onDelete: onDelete.map { delete in { delete(transaction) } }
                                )
                            }
                        } header: {
                            TransactionDayHeader(
                                title: TransactionDayGrouping.title(for: group.day),
                                total: appViewModel.dataStore.dayTotalText(group.transactions, scopeAccountId: scopeAccountId, currencyManager: appViewModel.currencyManager)
                            )
                            .transactionSectionHeader()
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                    probe.top = top
                    probe.settle { contentBottom = $0 }
                }
                // Other rows (another account, a new operation): the old
                // height is wrong, and a list that is too short never lays
                // out — so never measures — its last rows; they came in
                // jerks, cut off (device, 2026-11-29). Back to the generous
                // guess, every row is built at once, then measured.
                .onChange(of: rows.map(\.id)) { _, _ in
                    contentBottom = 0
                    probe.reset()
                    probe.settle { contentBottom = $0 }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(.compact)
                // The system rounds a section only when it is inset: keep a
                // margin and widen the list by as much, so the cards line
                // up with Home's other cards.
                .contentMargins(.horizontal, Self.sectionInset, for: .scrollContent)
                .contentMargins(.top, 0, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .frame(height: Self.fittedHeight(
                    measured: contentBottom + 2,
                    rows: rows.count,
                    groups: groups.count
                ))
                .padding(.horizontal, -Self.sectionInset)
            }
        }
    }
}

/// Measures the non-scrolling list's content height from two screen
/// positions — the list's top and its last row's bottom — WITHOUT touching
/// view state while Home scrolls. Both positions change on every frame of a
/// scroll; writing them to `@State` re-rendered every row every frame (the
/// stutter on «Семейный», 2026-11-29). They live here, unobserved; the
/// height is reported only once the two have stopped moving and their
/// difference is a new value.
@MainActor
final class ListHeightProbe {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    private var reported: CGFloat = -1
    /// One wait per burst of moves (a scroll), not a task per frame.
    private var pending: Task<Void, Never>?
    private var lastMove: ContinuousClock.Instant = .now
    private var report: ((CGFloat) -> Void)?

    /// Quiet for this long: the positions have stopped moving.
    nonisolated static let quietPeriod: Duration = .milliseconds(60)

    /// The rows changed: whatever was reported no longer stands.
    func reset() {
        // The positions stay: the list's top hasn't moved, and if the new
        // rows end where the old ones did, no new reading will come.
        pending?.cancel()
        pending = nil
        reported = -1
    }

    func settle(_ report: @escaping (CGFloat) -> Void) {
        lastMove = .now
        self.report = report
        guard pending == nil else { return }
        pending = Task { [weak self] in
            // Waits until nothing moved for a quiet period.
            while true {
                try? await Task.sleep(for: Self.quietPeriod)
                guard !Task.isCancelled, let self else { return }
                if ContinuousClock.now - self.lastMove >= Self.quietPeriod { break }
            }
            guard let self else { return }
            self.pending = nil
            // Not measured since a reset: nothing to report yet.
            guard self.bottom > 0 else { return }
            let height = (self.bottom - self.top).rounded(.up)
            guard height != self.reported else { return }
            self.reported = height
            self.report?(height)
        }
    }
}
