#if DEBUG
import Foundation
import UIKit

/// The budget form's screenshot stage (`-AkifiUIHarnessSweep budgetForm` /
/// `budgetEdit`). DEBUG only; fixture data, no network.
///
/// - Older history: the fixture's operations reach back 41 days; these add
///   groceries, coffee and taxis from 42 to 100 days ago, so the form has a
///   last period and a three-period average to suggest (`BudgetSuggestion`).
/// - `-AkifiUIHarnessSheetScroll <points>` scrolls the form inside the
///   sheet (`-AkifiUIHarnessScroll` scrolls the largest list — the tab
///   behind the sheet).
enum UIHarnessBudgetForm {
    private static let prefix = "harness-budget-history-"

    /// Seeds the history before the sheet is raised, then scrolls the sheet
    /// once it has settled.
    @MainActor
    static func stage(_ store: DataStore) async {
        seedHistory(store)
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-AkifiUIHarnessSheetScroll"),
              index + 1 < arguments.count,
              let offset = Double(arguments[index + 1]) else { return }
        try? await Task.sleep(for: .seconds(2.5))
        // A list sizes its content as it scrolls: step until the offset
        // (or the end) is reached.
        for _ in 0..<5 {
            scrollPresentedSheet(by: CGFloat(offset))
            try? await Task.sleep(for: .seconds(0.3))
        }
    }

    @MainActor
    static func seedHistory(_ store: DataStore) {
        guard !store.transactions.contains(where: { $0.id.hasPrefix(prefix) }) else { return }
        let calendar = Calendar.current
        var extra: [Transaction] = []
        for (index, daysBack) in stride(from: 42, through: 100, by: 3).enumerated() {
            let day = AppDateFormatters.isoDate.string(
                from: calendar.date(byAdding: .day, value: -daysBack, to: Date()) ?? Date()
            )
            let rows: [(category: String, amount: Int64)] = [
                ("demo-cat-1", 2_600_00 + Int64(index % 4) * 350_00),
                ("demo-cat-3", 450_00),
                ("demo-cat-2", index.isMultiple(of: 2) ? 900_00 : 0),
            ]
            for (row, item) in rows.enumerated() where item.amount > 0 {
                extra.append(Transaction(
                    id: "\(prefix)\(daysBack)-\(row)", userId: "demo", accountId: "demo-acc-1",
                    amount: item.amount, currency: "RUB", description: nil,
                    categoryId: item.category, type: .expense, date: day,
                    merchantName: nil, merchantFuzzy: nil, transferGroupId: nil,
                    status: nil, createdAt: day, updatedAt: nil
                ))
            }
        }
        store.transactions = (store.transactions + extra).sorted { $0.date > $1.date }
        store.rebuildCaches()
    }

    /// Scrolls the largest scroll view of the top-most presented controller.
    @MainActor
    private static func scrollPresentedSheet(by offset: CGFloat) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow),
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        var candidates: [UIScrollView] = []
        func collect(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height {
                candidates.append(scroll)
            }
            view.subviews.forEach(collect)
        }
        collect(top.view)
        guard let target = candidates.max(by: { $0.bounds.height < $1.bounds.height }) else { return }
        let maxY = target.contentSize.height - target.bounds.height + target.adjustedContentInset.bottom
        let y = min(offset - target.adjustedContentInset.top, maxY)
        target.setContentOffset(CGPoint(x: 0, y: y), animated: false)
    }
}
#endif
