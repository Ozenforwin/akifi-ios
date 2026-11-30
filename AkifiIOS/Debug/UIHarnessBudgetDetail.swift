#if DEBUG
import UIKit

/// DEBUG-only budgets for the budget screen's screenshots
/// (`-AkifiUIHarnessSweep budgetDetail`). Without a flag the screen opens the
/// list's first budget; `-AkifiUIHarnessBudgetDetail <kind>` opens one built
/// here instead (not in the store, so the screen keeps these numbers):
/// - `all` — every category, 60 000 ₽: «По категориям»;
/// - `over` — 3 000 ₽ on «Coffee»: «Перерасход»;
/// - `shared` — two members, the server counting 1 200 ₽ the phone can't
///   date, its last fetch failed: the members card and both notes.
/// `-AkifiUIHarnessScroll <points>` scrolls the screen down after it opens.
@MainActor
enum UIHarnessBudgetDetail {
    static var requested: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-AkifiUIHarnessBudgetDetail"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func item(in store: DataStore) -> (budget: Budget, resolved: ResolvedBudgetMetrics)? {
        switch requested {
        case "all":
            return local(Budget(id: "harness-all", userId: "demo", budgetName: "Все расходы", amount: 60_000_00,
                                billingPeriod: .monthly, currency: "RUB"), store: store)
        case "over":
            return local(Budget(id: "harness-over", userId: "demo", budgetName: "Кофе", amount: 3_000_00,
                                billingPeriod: .monthly, categoryIds: ["demo-cat-3"], currency: "RUB"), store: store)
        case "shared":
            return shared(store: store)
        default:
            return BudgetsViewModel().sortedBudgets(dataStore: store).first
        }
    }

    /// Scrolls the top presented screen's list (the sheet, not the tab
    /// under it) by `-AkifiUIHarnessScroll`.
    static func scrollIfRequested() async {
        guard let offset = UIHarness.scrollOffset else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow),
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        var lists: [UIScrollView] = []
        func collect(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { lists.append(scroll) }
            view.subviews.forEach(collect)
        }
        collect(top.view)
        guard let list = lists.max(by: { $0.bounds.height < $1.bounds.height }) else { return }
        let y = min(list.contentOffset.y + offset,
                    list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
        list.setContentOffset(CGPoint(x: 0, y: y), animated: false)
    }

    private static func local(_ budget: Budget, store: DataStore) -> (Budget, ResolvedBudgetMetrics) {
        let metrics = BudgetMath.compute(
            budget: budget, transactions: store.transactions, subscriptions: store.subscriptions,
            categories: store.categories, currencyContext: store.currencyContext
        )
        return (budget, ResolvedBudgetMetrics(budget: budget, metrics: metrics, source: .local,
                                              isPartial: false, server: nil, spentToday: 0))
    }

    private static func shared(store: DataStore) -> (Budget, ResolvedBudgetMetrics)? {
        let budget = Budget(id: "harness-shared", userId: "demo", budgetName: "Продукты на двоих", amount: 45_000_00,
                            billingPeriod: .monthly, categoryIds: ["demo-cat-1", "demo-cat-3"], rolloverEnabled: true,
                            currency: "RUB")
        let period = BudgetMath.currentPeriod(for: budget)
        let mine = BudgetMath.spentAmount(budget: budget, transactions: store.transactions, period: period,
                                          categories: store.categories, currencyContext: store.currencyContext)
        let rows = BudgetMath.matchingTransactions(budget: budget, transactions: store.transactions, period: period,
                                                   categories: store.categories)
        let partner: Int64 = 1_200_00
        let carry: Int64 = 2_500_00
        let local = BudgetMath.assemble(limit: budget.amount, carryIn: carry, spent: mine + partner,
                                        subscriptionCommitted: 1_098_00, period: period, today: Date())
        let df = AppDateFormatters.isoDate
        let json = """
        {"budget_id":"\(budget.id)","currency":"RUB","period_start":"\(df.string(from: period.start))",
         "period_end":"\(df.string(from: period.end))","total_days":\(local.totalDays),"elapsed_days":\(local.elapsedDays),
         "remaining_days":\(local.remainingDays),"limit":\(budget.amount),"carry_in":\(carry),
         "effective_limit":\(local.effectiveLimit),"spent":\(local.spent),"remaining":\(local.remaining),
         "subscription_committed":\(local.subscriptionCommitted),"free_remaining":\(local.freeRemaining),
         "safe_to_spend_daily":\(local.safeToSpendDaily),"utilization":\(local.utilization),"pace_ratio":\(local.paceRatio),
         "tx_count":\(rows.count + 2),"member_ids":["demo","partner"],
         "by_member":[{"user_id":"demo","spent":\(mine),"tx_count":\(rows.count)},{"user_id":"partner","spent":\(partner),"tx_count":2}]}
        """
        guard let server = try? JSONDecoder().decode(ServerBudgetMetrics.self, from: Data(json.utf8)) else { return nil }
        return (budget, ResolvedBudgetMetrics(budget: budget, metrics: BudgetMath.metrics(fromServer: server),
                                              source: .serverAdjusted, isPartial: true, server: server, spentToday: 0))
    }
}
#endif
