// «What I have and what I owe» — the `overview` tool.
import { daysBetween, monthsUntil } from './dates.ts';
import { money, percent } from './money.ts';
import type { FinanceData } from './types.ts';

export type Section = 'accounts' | 'net_worth' | 'debts' | 'goals' | 'budgets' | 'subscriptions';
export const SECTIONS: Section[] = ['accounts', 'net_worth', 'debts', 'goals', 'budgets', 'subscriptions'];

type Json = Record<string, unknown>;

/** What a subscription costs per month, in main units of `amount`. */
export function monthlyCost(amount: number, period: string): number {
  switch (period) {
    case 'weekly': return amount * 52 / 12;
    case 'quarterly': return amount / 3;
    case 'yearly': return amount / 12;
    default: return amount;
  }
}

export function overview(data: FinanceData, sections: Section[]): Json {
  const base = (v: number) => money(v, data.currency, data.lang);
  const own = (v: number, currency: string) => money(v, currency, data.lang);
  const both = (native: number, currency: string, inBase: number): Json => ({
    amount: own(native, currency),
    ...(currency !== data.currency ? { in_display_currency: base(inBase) } : {}),
  });
  const sum = (values: number[]) => values.reduce((a, b) => a + b, 0);
  const accountsTotal = sum(data.accounts.map((a) => a.balanceBase));
  const owedToMe = data.debts.filter((d) => d.balance > 0);
  const iOwe = data.debts.filter((d) => d.balance < 0);

  const out: Json = {};
  for (const section of sections) {
    switch (section) {
      case 'accounts':
        out.accounts = {
          total: base(accountsTotal),
          list: data.accounts.map((a) => ({
            name: a.name,
            ...both(a.balance, a.currency, a.balanceBase),
            ...(a.isShared ? { shared: true } : {}),
          })),
        };
        break;
      case 'net_worth': {
        const assets = sum(data.assets.map((a) => a.valueBase));
        const loans = sum(data.liabilities.map((a) => a.valueBase));
        const plus = sum(owedToMe.map((d) => d.balanceBase));
        const minus = -sum(iOwe.map((d) => d.balanceBase));
        out.net_worth = {
          total: base(accountsTotal + assets + plus - loans - minus),
          on_accounts: base(accountsTotal),
          assets: base(assets),
          owed_to_user: base(plus),
          loans: base(loans),
          user_owes_people: base(minus),
          asset_list: data.assets.map((a) => ({ name: a.name, kind: a.kind, ...both(a.value, a.currency, a.valueBase) })),
          loan_list: data.liabilities.map((a) => ({ name: a.name, kind: a.kind, ...both(a.value, a.currency, a.valueBase) })),
        };
        break;
      }
      case 'debts': {
        const line = (d: FinanceData['debts'][number]) => ({
          person: d.person,
          ...both(Math.abs(d.balance), d.currency, Math.abs(d.balanceBase)),
          ...(d.dueDate ? { due: d.dueDate, ...(d.dueDate < data.today ? { overdue: true } : {}) } : {}),
          ...(d.note ? { note: d.note } : {}),
        });
        out.debts = {
          owed_to_user: { total: base(sum(owedToMe.map((d) => d.balanceBase))), list: owedToMe.map(line) },
          user_owes: { total: base(-sum(iOwe.map((d) => d.balanceBase))), list: iOwe.map(line) },
        };
        break;
      }
      case 'goals':
        out.goals = data.goals.map((g) => {
          const left = Math.max(0, g.target - g.saved);
          const months = g.deadline && g.deadline >= data.today ? monthsUntil(data.today, g.deadline) : 0;
          return {
            name: g.name,
            saved: own(g.saved, g.currency),
            target: own(g.target, g.currency),
            left: own(left, g.currency),
            percent: percent(g.saved, g.target),
            ...(g.deadline
              ? g.deadline < data.today
                ? { deadline: g.deadline, deadline_passed: true }
                : {
                  deadline: g.deadline,
                  days_left: daysBetween(data.today, g.deadline) - 1,
                  needed_per_month: own(left / Math.max(1, months), g.currency),
                }
              : {}),
          };
        });
        break;
      case 'budgets':
        out.budgets = data.budgets.map((b) => ({
          name: b.name,
          limit: own(b.limit, b.currency),
          spent: own(b.spent, b.currency),
          left: own(b.remaining, b.currency),
          ...(b.spent > b.limit ? { exceeded_by: own(b.spent - b.limit, b.currency) } : {}),
          used_percent: b.utilization,
          period: { from: b.periodStart, to: b.periodEnd, days_left: b.daysLeft },
          can_spend_per_day: own(b.safePerDay, b.currency),
          categories: b.categories.length > 0 ? b.categories : 'all',
          ...(b.isMine ? {} : { shared_by_partner: true }),
        }));
        break;
      case 'subscriptions':
        out.subscriptions = {
          total_per_month: base(sum(data.subscriptions.map((s) => monthlyCost(s.amountBase, s.period)))),
          list: data.subscriptions.map((s) => ({
            name: s.name, amount: own(s.amount, s.currency), period: s.period, next_payment: s.nextDate,
          })),
        };
        break;
    }
  }
  return out;
}
