// Reads everything the assistant may be asked about — the whole history,
// complete sets (ADR-003). A failed read throws: it must never look like
// «у вас нет операций».
import { accountsMap, computeAmountInBase } from '../../_shared/transaction-math.ts';
import { fetchAll, fetchAllIn } from '../../_shared/paging.ts';
import type { SupabaseClient } from '../types.ts';
import {
  type AgentAccount, type AgentBudget, type AgentCategory, type AgentDebt, type AgentHolding, type AgentTransfer, type AgentTx,
  type FinanceData, type Lang, ME, type Tone,
} from './types.ts';

export interface LoadContext {
  /** Reads as the user, under RLS (or the service client with explicit filters). */
  db: SupabaseClient;
  service: SupabaseClient;
  userId: string;
  today: string;
  timeZone: string;
  currency: string;
  lang: Lang;
  /** Units of CODE per 1 USD. */
  rates: Map<string, number>;
}

// Rows as PostgREST returns them.
export interface AccountRow {
  id: string;
  user_id: string;
  name: string;
  currency: string | null;
  account_type: string | null;
  initial_balance: number | string | null;
}
export interface TxRow {
  id: string;
  user_id: string | null;
  account_id: string | null;
  category_id: string | null;
  type: string;
  date: string;
  amount: number | string | null;
  amount_native: number | string | null;
  description: string | null;
  merchant_name: string | null;
  transfer_group_id: string | null;
}
export interface CategoryRow {
  id: string;
  user_id: string;
  name: string;
  type: string;
  is_active: boolean | null;
  scope: string | null;
  account_id: string | null;
}
export interface DebtRow {
  account_id: string;
  counterparty_name: string | null;
  due_date: string | null;
  note: string | null;
  closed_at: string | null;
}
interface HoldingRow {
  id: string;
  name: string;
  category: string;
  currency: string | null;
  current_value?: number | string | null;
  current_balance?: number | string | null;
}

const num = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};

const NO_CATEGORY: Record<Lang, string> = { ru: 'Без категории', en: 'No category', es: 'Sin categoría' };
const NO_ACCOUNT: Record<Lang, string> = { ru: 'Без счёта', en: 'No account', es: 'Sin cuenta' };
const ALL_SPENDING: Record<Lang, string> = { ru: 'Все расходы', en: 'All spending', es: 'Todos los gastos' };
const SOMEONE: Record<Lang, string> = { ru: 'Участник', en: 'Member', es: 'Miembro' };

export function toBase(value: number, currency: string, base: string, rates: Map<string, number>): number {
  return computeAmountInBase({ id: '', amount_native: value, account_id: 'x' }, accountsMap([{ id: 'x', currency }]), rates, base);
}

/** Pure part: rows → what the tools read. */
export function assemble(input: {
  userId: string;
  currency: string;
  lang: Lang;
  rates: Map<string, number>;
  accounts: AccountRow[];
  transactions: TxRow[];
  categories: CategoryRow[];
  debts: DebtRow[];
  names: Map<string, string>;
}): Pick<FinanceData, 'accounts' | 'transactions' | 'transfers' | 'categories' | 'debts' | 'people'> {
  const { userId, lang, rates } = input;
  const base = input.currency.toUpperCase();
  const accountById = new Map(input.accounts.map((a) => [a.id, a]));
  const currencyOf = (id: string | null) => (id ? accountById.get(id)?.currency : null)?.toUpperCase() || base;
  const isDebt = (id: string | null) => !!id && accountById.get(id)?.account_type === 'debt';
  const categoryName = new Map(input.categories.map((c) => [c.id, c.name.trim()]));
  const debtById = new Map(input.debts.map((d) => [d.account_id, d]));
  const accountName = (id: string | null) => {
    if (!id) return NO_ACCOUNT[lang];
    const a = accountById.get(id);
    return debtById.get(id)?.counterparty_name?.trim() || a?.name.trim() || NO_ACCOUNT[lang];
  };
  const person = (id: string | null) => (!id || id === userId ? ME : input.names.get(id) || SOMEONE[lang]);

  // Balances: opening + every row, transfers included, in the account's
  // own currency.
  const balance = new Map<string, number>(input.accounts.map((a) => [a.id, num(a.initial_balance)]));
  const transactions: AgentTx[] = [];
  const legs = new Map<string, { out?: TxRow; in?: TxRow }>();
  for (const row of input.transactions) {
    const native = num(row.amount_native ?? row.amount);
    if (row.account_id && balance.has(row.account_id)) {
      const sign = row.type === 'income' ? 1 : row.type === 'expense' ? -1 : 0;
      balance.set(row.account_id, balance.get(row.account_id)! + sign * native);
    }
    if (row.type !== 'income' && row.type !== 'expense') continue;
    if (row.transfer_group_id) {
      const pair = legs.get(row.transfer_group_id) ?? {};
      if (row.type === 'expense') pair.out = row;
      else pair.in = row;
      legs.set(row.transfer_group_id, pair);
      continue;
    }
    if (isDebt(row.account_id)) continue;
    const note = [row.merchant_name, row.description].map((s) => s?.trim()).filter(Boolean);
    transactions.push({
      id: row.id,
      date: row.date.slice(0, 10),
      type: row.type,
      native,
      currency: currencyOf(row.account_id),
      base: toBase(native, currencyOf(row.account_id), base, rates),
      category: (row.category_id && categoryName.get(row.category_id)) || NO_CATEGORY[lang],
      account: accountName(row.account_id),
      person: person(row.user_id),
      isMine: row.user_id === userId,
      note: [...new Set(note)].join(' — '),
    });
  }
  transactions.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0));

  const transfers: AgentTransfer[] = [...legs.values()].map(({ out, in: into }) => {
    const row = (out ?? into)!;
    const native = num(row.amount_native ?? row.amount);
    return {
      date: row.date.slice(0, 10),
      from: out ? accountName(out.account_id) : '—',
      to: into ? accountName(into.account_id) : '—',
      native,
      currency: currencyOf(row.account_id),
      base: toBase(native, currencyOf(row.account_id), base, rates),
    };
  });

  const accounts: AgentAccount[] = input.accounts.filter((a) => a.account_type !== 'debt').map((a) => {
    const value = balance.get(a.id) ?? 0;
    const currency = currencyOf(a.id);
    return {
      id: a.id, name: a.name.trim(), currency, balance: value,
      balanceBase: toBase(value, currency, base, rates), isShared: a.user_id !== userId,
    };
  });

  const debts: AgentDebt[] = input.accounts
    .filter((a) => a.account_type === 'debt' && a.user_id === userId && !debtById.get(a.id)?.closed_at)
    .map((a) => {
      const value = balance.get(a.id) ?? 0;
      const currency = currencyOf(a.id);
      const d = debtById.get(a.id);
      return {
        person: accountName(a.id), balance: value, balanceBase: toBase(value, currency, base, rates), currency,
        dueDate: d?.due_date ?? null, note: d?.note?.trim() ?? '',
      };
    })
    .filter((d) => Math.abs(d.balance) >= 0.005);

  const shared = new Set(input.accounts.map((a) => a.id));
  const categories: AgentCategory[] = input.categories
    .filter((c) => c.is_active !== false && (c.type === 'income' || c.type === 'expense') &&
      (c.user_id === userId || (c.scope === 'account' && !!c.account_id && shared.has(c.account_id))))
    .map((c) => ({ id: c.id, name: c.name.trim(), type: c.type as 'income' | 'expense' }));

  const people = [...new Set(transactions.filter((t) => t.person !== ME).map((t) => t.person))];
  return { accounts, transactions, transfers, categories, debts, people };
}

export async function loadFinanceData(ctx: LoadContext): Promise<FinanceData> {
  const { db, service, userId, today, lang } = ctx;
  const base = ctx.currency.toUpperCase();

  // Accounts: the user's own (a debt account has no members) and shared.
  const memberships = await fetchAll<{ id: string; account_id: string }>('assistant.members', () =>
    db.from('account_members').select('id,account_id', { count: 'exact' }).eq('user_id', userId));
  const memberIds = memberships.map((m) => m.account_id);
  const ACCOUNT = 'id,user_id,name,currency,account_type,initial_balance';
  const [ownAccounts, sharedAccounts, coMembers] = await Promise.all([
    fetchAll<AccountRow>('assistant.accounts', () => db.from('accounts').select(ACCOUNT, { count: 'exact' }).eq('user_id', userId)),
    fetchAllIn<AccountRow>('assistant.accounts', memberIds, (ids) => db.from('accounts').select(ACCOUNT, { count: 'exact' }).in('id', ids)),
    fetchAllIn<{ id: string; user_id: string }>('assistant.comembers', memberIds, (ids) =>
      db.from('account_members').select('id,user_id', { count: 'exact' }).in('account_id', ids)),
  ]);
  const accounts = [...new Map([...ownAccounts, ...sharedAccounts].map((a) => [a.id, a])).values()];
  const accountIds = accounts.map((a) => a.id);
  const others = [...new Set(coMembers.map((m) => m.user_id))].filter((id) => id !== userId);

  const TX = 'id,user_id,account_id,category_id,type,date,amount,amount_native,description,merchant_name,transfer_group_id';
  const [rows, looseRows, categories, profiles, debts, goals, subscriptions, assets, liabilities, ownBudgets, metrics, settings] =
    await Promise.all([
      fetchAllIn<TxRow>('assistant.transactions', accountIds, (ids) =>
        db.from('transactions').select(TX, { count: 'exact' }).in('account_id', ids).order('date', { ascending: false })),
      // Legacy rows saved «без счёта»: the app counts them in its totals.
      fetchAll<TxRow>('assistant.transactions.loose', () =>
        db.from('transactions').select(TX, { count: 'exact' }).is('account_id', null).eq('user_id', userId).order('date', { ascending: false })),
      fetchAllIn<CategoryRow>('assistant.categories', [userId, ...others], (ids) =>
        db.from('categories').select('id,user_id,name,type,is_active,scope,account_id', { count: 'exact' }).in('user_id', ids)),
      fetchAllIn<{ id: string; full_name: string | null }>('assistant.profiles', others, (ids) =>
        db.from('profiles').select('id,full_name', { count: 'exact' }).in('id', ids)),
      fetchAll<DebtRow>('assistant.debts', () =>
        db.from('debts').select('account_id,counterparty_name,due_date,note,closed_at', { count: 'exact' }).eq('user_id', userId), { pk: 'account_id' }),
      fetchAll<{ id: string; name: string; target_amount: number; current_amount: number; currency: string | null; deadline: string | null }>(
        'assistant.goals', () =>
          db.from('savings_goals').select('id,name,target_amount,current_amount,currency,deadline', { count: 'exact' })
            .eq('user_id', userId).eq('status', 'active')),
      fetchAll<{ id: string; service_name: string; amount: number; currency: string | null; billing_period: string; next_payment_date: string | null }>(
        'assistant.subscriptions', () =>
          db.from('subscriptions').select('id,service_name,amount,currency,billing_period,next_payment_date', { count: 'exact' })
            .eq('user_id', userId).eq('status', 'active')),
      fetchAll<HoldingRow>('assistant.assets', () =>
        db.from('assets').select('id,name,category,currency,current_value', { count: 'exact' }).eq('user_id', userId)),
      fetchAll<HoldingRow>('assistant.liabilities', () =>
        db.from('liabilities').select('id,name,category,currency,current_balance', { count: 'exact' }).eq('user_id', userId)),
      fetchAll<{ id: string }>('assistant.budgets', () =>
        db.from('budgets').select('id', { count: 'exact' }).eq('user_id', userId).eq('is_active', true)),
      // The same server metrics the app's Budgets tab shows.
      // bounded-fetch: the RPC returns one jsonb value
      service.rpc('get_budget_metrics', { p_today: today, p_tz: ctx.timeZone, p_user_id: userId }),
      service.from('ai_user_settings').select('tone').eq('user_id', userId).maybeSingle(),
    ]);
  if (metrics.error) throw new Error(`assistant.budget_metrics: ${metrics.error.message}`);

  const names = new Map(profiles.map((p) => [p.id, p.full_name?.trim() ?? '']));
  const core = assemble({
    userId, currency: base, lang, rates: ctx.rates, accounts, transactions: [...rows, ...looseRows], categories, debts, names,
  });
  const inBase = (v: number, c: string | null) => toBase(v, (c ?? base).toUpperCase(), base, ctx.rates);
  // assets / liabilities store whole minor units.
  const holding = (h: HoldingRow, raw: unknown): AgentHolding => {
    const value = num(raw) / 100;
    return { name: h.name, kind: h.category, value, valueBase: inBase(value, h.currency), currency: (h.currency ?? base).toUpperCase() };
  };
  const own = new Set(ownBudgets.map((b) => b.id));
  const tone = (settings.data as { tone?: string } | null)?.tone;

  return {
    today, currency: base, lang,
    tone: (tone === 'strict' || tone === 'friendly' ? tone : 'balanced') as Tone,
    ...core,
    goals: goals.map((g) => ({
      id: g.id, name: g.name, saved: num(g.current_amount), target: num(g.target_amount),
      currency: (g.currency ?? base).toUpperCase(), deadline: g.deadline,
    })),
    subscriptions: subscriptions.map((s) => ({
      name: s.service_name, amount: num(s.amount), currency: (s.currency ?? base).toUpperCase(),
      amountBase: inBase(num(s.amount), s.currency), period: s.billing_period, nextDate: s.next_payment_date,
    })),
    budgets: budgetsFromMetrics(metrics.data, own, lang),
    assets: assets.map((a) => holding(a, a.current_value)),
    liabilities: liabilities.map((l) => holding(l, l.current_balance)),
  };
}

/** `get_budget_metrics` (minor units) → main units. */
export function budgetsFromMetrics(data: unknown, own: Set<string>, lang: Lang): AgentBudget[] {
  const list = (data as { budgets?: unknown[] } | null)?.budgets;
  if (!Array.isArray(list)) return [];
  return list.map((raw) => {
    const b = raw as Record<string, unknown>;
    const categories = (Array.isArray(b.categories) ? b.categories : []).map((c) => String((c as { name?: string }).name ?? '')).filter(Boolean);
    return {
      id: String(b.budget_id),
      name: (typeof b.name === 'string' && b.name.trim()) || categories.join(', ') || ALL_SPENDING[lang],
      currency: String(b.currency ?? 'RUB').toUpperCase(),
      amount: num(b.limit) / 100,
      limit: num(b.effective_limit) / 100,
      spent: num(b.spent) / 100,
      remaining: num(b.remaining) / 100,
      utilization: num(b.utilization),
      periodStart: String(b.period_start ?? ''),
      periodEnd: String(b.period_end ?? ''),
      daysLeft: num(b.remaining_days),
      safePerDay: num(b.safe_to_spend_daily) / 100,
      categories,
      isMine: own.has(String(b.budget_id)),
    };
  });
}
