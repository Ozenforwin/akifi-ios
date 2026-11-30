import Foundation

/// What a budget's money went on, by category — the budget screen's «По
/// категориям» (budgets redesign 2026-11-29). Pure.
///
/// Categories with the same name are one category (a partner's «Продукты»
/// is a different row with the same name — `BudgetMath.CategoryMatcher` and
/// the reports merge them the same way). Amounts are converted into the
/// budget's currency like `BudgetMath.spentAmount` (ADR-001).
enum BudgetCategoryBreakdown {
    struct Slice: Equatable, Identifiable {
        /// Grouping key: the normalized name, or `uncategorizedId`.
        let id: String
        /// nil = no category (or one this phone can't see).
        let name: String?
        let icon: String?
        let color: String?
        let spent: Int64
        /// Of `Breakdown.total`, 0…1.
        let share: Double
        let operationCount: Int
    }

    struct Breakdown: Equatable {
        /// Largest first.
        let top: [Slice]
        /// Folded under «Ещё N».
        let rest: [Slice]
        let total: Int64

        var restSpent: Int64 { rest.reduce(0) { $0 + $1.spent } }
        var isEmpty: Bool { top.isEmpty }
    }

    static let uncategorizedId = "__uncategorized__"

    /// The section is shown for a budget over several categories or all of
    /// them — one category has nothing to break down.
    static func spansSeveralCategories(_ budget: Budget) -> Bool {
        (budget.categoryIds ?? []).count != 1
    }

    /// - Parameters:
    ///   - serverCategories: names the server sent for the budget's own
    ///     categories (a partner can't load the owner's, RLS).
    ///   - limit: how many to show before «Ещё N»; a single leftover is
    ///     shown rather than folded («Ещё 1» would hide one row behind one).
    static func make(
        rows: [Transaction],
        categories: [Category],
        serverCategories: [ServerBudgetMetrics.CategoryRef] = [],
        budgetCurrency: String,
        currencyContext: BudgetMath.CurrencyContext,
        limit: Int = 5
    ) -> Breakdown {
        struct Label { let name: String; let icon: String?; let color: String? }
        var labels: [String: Label] = [:]
        for ref in serverCategories {
            labels[ref.id.lowercased()] = Label(name: ref.name, icon: ref.icon, color: nil)
        }
        // Local rows win (they carry a colour).
        for category in categories {
            labels[category.id.lowercased()] = Label(name: category.name, icon: category.icon, color: category.color)
        }

        struct Bucket { var label: Label?; var spent: Int64 = 0; var count = 0; var order: Int }
        var buckets: [String: Bucket] = [:]
        for tx in rows {
            let label = tx.categoryId.flatMap { labels[$0.lowercased()] }
            let key = label.map { normalized($0.name) } ?? uncategorizedId
            var bucket = buckets[key] ?? Bucket(label: label, order: buckets.count)
            bucket.spent += TransactionMath.amountInBase(
                tx,
                accountsById: currencyContext.accountsById,
                fxRates: currencyContext.fxRates,
                baseCode: budgetCurrency
            )
            bucket.count += 1
            buckets[key] = bucket
        }

        let total = buckets.values.reduce(Int64(0)) { $0 + max(0, $1.spent) }
        let slices = buckets
            .filter { $0.value.spent > 0 }
            .sorted { a, b in
                if a.value.spent != b.value.spent { return a.value.spent > b.value.spent }
                return a.value.order < b.value.order
            }
            .map { key, bucket in
                Slice(
                    id: key,
                    name: bucket.label?.name,
                    icon: bucket.label?.icon,
                    color: bucket.label?.color,
                    spent: bucket.spent,
                    share: total > 0 ? Double(bucket.spent) / Double(total) : 0,
                    operationCount: bucket.count
                )
            }

        guard slices.count > limit + 1 else {
            return Breakdown(top: slices, rest: [], total: total)
        }
        return Breakdown(top: Array(slices.prefix(limit)), rest: Array(slices.dropFirst(limit)), total: total)
    }

    private static func normalized(_ name: String) -> String {
        name.lowercased().trimmingCharacters(in: .whitespaces)
    }
}
