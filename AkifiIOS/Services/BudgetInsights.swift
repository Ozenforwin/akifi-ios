import Foundation

/// A budget's period in plain words — what the card and the budget screen
/// say beyond «spent of limit» (budgets redesign 2026-11-29: «более
/// информативным и удобным»). Pure; the numbers come from `BudgetMetrics`
/// (server or `BudgetMath`), nothing is recomputed from rows here.
enum BudgetInsights {
    /// Where today falls in the period, 0…1. The card's marker: a bar past
    /// it is spending ahead of plan.
    static func elapsedFraction(_ metrics: BudgetMetrics) -> Double {
        guard metrics.totalDays > 0 else { return 0 }
        return min(max(Double(metrics.elapsedDays) / Double(metrics.totalDays), 0), 1)
    }

    /// The plan for today: the limit spread evenly over the period.
    static func plannedByToday(_ metrics: BudgetMetrics) -> Int64 {
        Int64((Double(metrics.effectiveLimit) * elapsedFraction(metrics)).rounded())
    }

    /// What the period ends at if spending goes on at today's pace; nil
    /// before there is a pace to go by (day one, or nothing spent).
    static func projectedSpend(_ metrics: BudgetMetrics) -> Int64? {
        guard metrics.totalDays > 0, metrics.elapsedDays > 0, metrics.spent > 0 else { return nil }
        return Int64((Double(metrics.spent) / Double(metrics.elapsedDays) * Double(metrics.totalDays)).rounded())
    }

    /// How far that projection runs over the limit — only while the budget
    /// still has money left (over the limit already says it all).
    static func projectedOverrun(_ metrics: BudgetMetrics) -> Int64? {
        guard metrics.remaining > 0, metrics.effectiveLimit > 0,
              let projected = projectedSpend(metrics), projected > metrics.effectiveLimit else { return nil }
        return projected - metrics.effectiveLimit
    }

    /// Spending ahead of the plan for today (positive), or behind it.
    static func aheadOfPlan(_ metrics: BudgetMetrics) -> Int64 {
        metrics.spent - plannedByToday(metrics)
    }
}
