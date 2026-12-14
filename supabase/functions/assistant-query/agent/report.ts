// The numbers behind the assistant's answers. Pure functions over
// FinanceData: the model chooses the question (dates, filters, grouping),
// this file does all the arithmetic.

import {
  addDays, addMonths, daysBetween, daysInMonth, isDate, monthEnd, monthOf, monthsBetween, monthStart, weekday, weekStart,
} from './dates.ts';
import { key, matchNames, money, percent } from './money.ts';
import { type AgentTx, type FinanceData, ME } from './types.ts';

export type Direction = 'expense' | 'income' | 'both';
export type GroupKey = 'category' | 'month' | 'week' | 'day' | 'weekday' | 'account' | 'person' | 'note';

export const GROUP_KEYS: GroupKey[] = ['category', 'month', 'week', 'day', 'weekday', 'account', 'person', 'note'];
const TIME_KEYS = new Set<GroupKey>(['month', 'week', 'day', 'weekday']);

export interface Filter {
  type?: Direction;
  from?: string;
  to?: string;
  categories?: string[];
  accounts?: string[];
  people?: string[];
  text?: string[];
  min_amount?: number;
  max_amount?: number;
}

export interface ReportArgs extends Filter {
  group_by?: GroupKey;
  compare_from?: string;
  compare_to?: string;
  top?: number;
}

/** A question the tool cannot answer as asked; the text goes to the model. */
export class ToolError extends Error {}

// ── When the user's records begin ────────────────────────────────────────

export interface Tracking {
  /** First day of continuous use. */
  since: string;
  /** Operations before it (a stray row dated years ago is not a history). */
  earlier: number;
  /** The first calendar month recorded from its beginning. */
  firstFullMonth: string;
}

/**
 * Where the records really begin. One operation dated 2023 in a history that
 * starts in 2026 must not turn «в среднем за месяц» into a three-year
 * average, so walk back from the newest month and stop at a gap of three
 * empty months.
 */
export function tracking(data: FinanceData): Tracking | null {
  const dates = data.transactions.map((t) => t.date).sort();
  if (dates.length === 0) return null;
  const months = new Set(dates.map(monthOf));
  const oldest = monthOf(dates[0]);
  let start = monthOf(dates[dates.length - 1]);
  let empty = 0;
  for (let m = start; m >= oldest; m = addMonths(m, -1)) {
    if (months.has(m)) {
      start = m;
      empty = 0;
    } else if (++empty >= 3) {
      break;
    }
  }
  const since = dates.find((d) => monthOf(d) >= start)!;
  return {
    since,
    earlier: dates.filter((d) => d < since).length,
    firstFullMonth: Number(since.slice(8, 10)) <= 3 ? start : addMonths(start, 1),
  };
}

// ── Filtering ────────────────────────────────────────────────────────────

export interface Selection {
  rows: AgentTx[];
  from: string;
  to: string;
  type: Direction;
  matched: Record<string, string[]>;
}

function uniqueSorted(values: string[]): string[] {
  return [...new Set(values.filter(Boolean))].sort((a, b) => a.localeCompare(b));
}

function resolve(label: string, wanted: string[] | undefined, existing: string[]): Set<string> | null {
  if (!wanted || wanted.length === 0) return null;
  const { found, missing } = matchNames(wanted, existing);
  if (found.length === 0 || missing.length > 0) {
    throw new ToolError(
      `No ${label} called ${missing.map((m) => `"${m}"`).join(', ')}. ` +
        `Existing: ${existing.join(', ') || 'none'}. ` +
        `Use exact names, or search operations by "text".`,
    );
  }
  return new Set(found);
}

export function personNames(data: FinanceData): string[] {
  return [ME, ...data.people];
}

/** The rows a filter selects. Throws ToolError on anything it can't honour. */
export function select(data: FinanceData, f: Filter): Selection {
  const type: Direction = f.type ?? 'expense';
  for (const [name, value] of [['from', f.from], ['to', f.to]] as const) {
    if (value !== undefined && !isDate(value)) throw new ToolError(`"${name}" must be a real date, yyyy-MM-dd.`);
  }
  const oldest = data.transactions.reduce((min, t) => (t.date < min ? t.date : min), data.today);
  const from = f.from ?? oldest;
  const to = f.to ?? data.today;
  if (from > to) throw new ToolError(`"from" (${from}) is after "to" (${to}).`);

  const inType = data.transactions.filter((t) => type === 'both' || t.type === type);
  const categories = resolve('category', f.categories, uniqueSorted(data.transactions.map((t) => t.category)));
  const accounts = resolve('account', f.accounts, uniqueSorted([
    ...data.accounts.map((a) => a.name),
    ...data.transactions.map((t) => t.account),
  ]));
  const people = resolve('person', f.people, personNames(data));
  const words = (f.text ?? []).map(key).filter(Boolean);

  const rows = inType.filter((t) =>
    t.date >= from && t.date <= to &&
    (!categories || categories.has(t.category)) &&
    (!accounts || accounts.has(t.account)) &&
    (!people || people.has(t.person)) &&
    (words.length === 0 || words.some((w) => key(`${t.note} ${t.category}`).includes(w))) &&
    (f.min_amount === undefined || t.base >= f.min_amount) &&
    (f.max_amount === undefined || t.base <= f.max_amount)
  );

  const matched: Record<string, string[]> = {};
  if (categories) matched.categories = [...categories];
  if (accounts) matched.accounts = [...accounts];
  if (people) matched.people = [...people];
  return { rows, from, to, type, matched };
}

// ── Totals ───────────────────────────────────────────────────────────────

export interface Totals {
  income: number;
  expense: number;
  count: number;
}

export function totals(rows: AgentTx[]): Totals {
  const out: Totals = { income: 0, expense: 0, count: rows.length };
  for (const t of rows) out[t.type] += t.base;
  return out;
}

/** The one number of a selection: expenses, income, or income − expenses. */
function amountOf(t: Totals, type: Direction): number {
  return type === 'income' ? t.income : type === 'expense' ? t.expense : t.income - t.expense;
}

/** Full calendar months inside from…to that the user actually recorded. */
export function fullMonths(data: FinanceData, from: string, to: string): string[] {
  const t = tracking(data);
  if (!t) return [];
  const first = monthOf(from) < t.firstFullMonth ? t.firstFullMonth : monthOf(from);
  return monthsBetween(first, monthOf(to)).filter((m) =>
    monthStart(m) >= from && monthEnd(m) <= to && monthEnd(m) < data.today
  );
}

function groupKeyOf(t: AgentTx, by: GroupKey): string {
  switch (by) {
    case 'category': return t.category;
    case 'account': return t.account;
    case 'person': return t.person;
    case 'month': return monthOf(t.date);
    case 'week': return weekStart(t.date);
    case 'day': return t.date;
    case 'weekday': return String(weekday(t.date));
    case 'note': return key(t.note) || '—';
  }
}

const WEEKDAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

function groupLabel(id: string, by: GroupKey, sample: AgentTx): string {
  if (by === 'weekday') return WEEKDAYS[Number(id) - 1];
  if (by === 'week') return `${id}…${addDays(id, 6)}`;
  if (by === 'note') return sample.note.trim() || 'no description';
  return id;
}

type Json = Record<string, unknown>;

function describe(data: FinanceData, t: Totals, type: Direction): Json {
  const m = (v: number) => money(v, data.currency, data.lang);
  if (type === 'both') {
    return {
      income: m(t.income),
      expense: m(t.expense),
      income_minus_expense: m(t.income - t.expense),
      ...(t.income > 0 ? { saved_percent_of_income: percent(t.income - t.expense, t.income) } : {}),
      operations: t.count,
    };
  }
  return { total: m(amountOf(t, type)), operations: t.count };
}

function averages(data: FinanceData, s: Selection): Json {
  const m = (v: number) => money(v, data.currency, data.lang);
  const out: Json = {};
  const months = fullMonths(data, s.from, s.to);
  if (months.length > 0) {
    const inMonths = totals(s.rows.filter((t) => t.date >= monthStart(months[0]) && t.date <= monthEnd(months[months.length - 1])));
    const n = months.length;
    out.average_per_month = {
      ...(s.type === 'both'
        ? {
          income: m(inMonths.income / n),
          expense: m(inMonths.expense / n),
          income_minus_expense: m((inMonths.income - inMonths.expense) / n),
        }
        : { amount: m(amountOf(inMonths, s.type) / n) }),
      over_full_months: n,
      first_month: months[0],
      last_month: months[n - 1],
    };
  }
  const t = tracking(data);
  const start = t && s.from < t.since ? t.since : s.from;
  const end = s.to > data.today ? data.today : s.to;
  if (start <= end && s.type !== 'both') {
    const days = daysBetween(start, end);
    if (days > 1) out.average_per_day = m(amountOf(totals(s.rows), s.type) / days);
  }
  if (s.rows.length > 0 && s.type !== 'both') {
    out.average_operation = m(amountOf(totals(s.rows), s.type) / s.rows.length);
  }
  return out;
}

function notes(data: FinanceData, s: Selection, asked: Filter): string[] {
  const out: string[] = [];
  const t = tracking(data);
  if (!t) return ['The user has no operations yet.'];
  if (asked.from !== undefined && asked.from < t.since) {
    out.push(`The user's records begin on ${t.since}, later than the period asked about. Say so in a few words.`);
  }
  const current = monthOf(data.today);
  if (s.to >= monthStart(current) && s.from <= monthEnd(current) && data.today < monthEnd(current) && s.from < monthStart(current)) {
    out.push(`${current} is not over (day ${Number(data.today.slice(8, 10))} of ${daysInMonth(current)}); averages per month leave it out.`);
  }
  if (s.to > data.today && s.rows.every((r) => r.date <= data.today)) out.push(`The period runs past today (${data.today}).`);
  return out;
}

/** The period of a result. One stray operation of 2023 must not make «за всё
 *  время» sound like three years. */
export function periodOf(data: FinanceData, s: Selection, askedFrom: string | undefined): Json {
  if (askedFrom !== undefined) return { from: s.from, to: s.to, days: daysBetween(s.from, s.to) };
  return { from: `the beginning (${tracking(data)?.since ?? s.from})`, to: s.to };
}

const DEFAULT_TOP = 8;

/** `report` tool. */
export function report(data: FinanceData, args: ReportArgs): Json {
  const s = select(data, args);
  const m = (v: number) => money(v, data.currency, data.lang);
  const total = totals(s.rows);
  const out: Json = {
    type: s.type,
    period: periodOf(data, s, args.from),
    ...(Object.keys(s.matched).length > 0 ? { filter: s.matched } : {}),
    ...(args.text?.length ? { text: args.text } : {}),
    ...describe(data, total, s.type),
    ...averages(data, s),
  };

  const by = args.group_by;
  if (by) {
    const groups = new Map<string, AgentTx[]>();
    for (const t of s.rows) {
      const id = groupKeyOf(t, by);
      const list = groups.get(id);
      if (list) list.push(t);
      else groups.set(id, [t]);
    }
    let entries = [...groups.entries()].map(([id, rows]) => ({ id, rows, t: totals(rows) }));
    if (TIME_KEYS.has(by)) {
      entries.sort((a, b) => (a.id < b.id ? -1 : 1));
      const limit = by === 'day' ? 62 : 60;
      if (entries.length > limit) {
        out.groups_note = `Only the last ${limit} of ${entries.length} groups are listed.`;
        entries = entries.slice(-limit);
      }
    } else {
      entries.sort((a, b) => Math.abs(amountOf(b.t, s.type)) - Math.abs(amountOf(a.t, s.type)));
    }
    const top = Math.min(40, Math.max(1, args.top ?? DEFAULT_TOP));
    const shown = TIME_KEYS.has(by) ? entries : entries.slice(0, top);
    const whole = amountOf(total, s.type);
    out.groups = shown.map((g) => ({
      [by]: groupLabel(g.id, by, g.rows[0]),
      ...describe(data, g.t, s.type),
      ...(s.type !== 'both' && !TIME_KEYS.has(by) ? { percent: percent(amountOf(g.t, s.type), whole) } : {}),
    }));
    if (shown.length < entries.length) {
      const rest = entries.slice(shown.length);
      // Named so that it can't be read as «everything I chose not to show».
      out[`rest_after_these_${shown.length}`] = {
        groups: rest.length,
        ...describe(data, rest.reduce<Totals>((a, g) => ({
          income: a.income + g.t.income,
          expense: a.expense + g.t.expense,
          count: a.count + g.t.count,
        }), { income: 0, expense: 0, count: 0 }), s.type),
      };
    }
    if (by === 'month' && entries.length > 1 && s.type !== 'both') {
      out.months_from_highest = [...entries]
        .sort((a, b) => amountOf(b.t, s.type) - amountOf(a.t, s.type))
        .map((g) => `${g.id}: ${m(amountOf(g.t, s.type))}${monthEnd(g.id) >= data.today ? ' (not over)' : ''}`);
    }
  }

  if (args.compare_from || args.compare_to) {
    if (!args.compare_from || !args.compare_to) throw new ToolError('Give both "compare_from" and "compare_to".');
    const before = select(data, { ...args, from: args.compare_from, to: args.compare_to });
    const was = totals(before.rows);
    const change = (now: number, prev: number): Json => ({
      before: m(prev),
      change: `${now - prev > 0 ? '+' : ''}${m(now - prev)}`,
      change_percent: prev > 0 ? percent(now - prev, prev) : null,
    });
    const cmp: Json = {
      period: { from: before.from, to: before.to, days: daysBetween(before.from, before.to) },
      ...(s.type === 'both'
        ? { income: change(total.income, was.income), expense: change(total.expense, was.expense) }
        : change(amountOf(total, s.type), amountOf(was, s.type))),
    };
    // A month against a month is fair, whatever their lengths.
    if (Math.abs(daysBetween(before.from, before.to) - daysBetween(s.from, s.to)) > 3) {
      cmp.warning = 'The two periods have different lengths.';
    }
    if (by && !TIME_KEYS.has(by) && s.type !== 'both') {
      const sum = (rows: AgentTx[]) => {
        const map = new Map<string, number>();
        for (const t of rows) map.set(groupKeyOf(t, by), (map.get(groupKeyOf(t, by)) ?? 0) + t.base);
        return map;
      };
      const now = sum(s.rows);
      const prev = sum(before.rows);
      const ids = [...new Set([...now.keys(), ...prev.keys()])];
      cmp.biggest_changes = ids
        .map((id) => ({ id, now: now.get(id) ?? 0, prev: prev.get(id) ?? 0 }))
        .sort((a, b) => Math.abs(b.now - b.prev) - Math.abs(a.now - a.prev))
        .slice(0, 6)
        .map((g) => ({ [by]: g.id, now: m(g.now), ...change(g.now, g.prev) }));
    }
    out.compared_with = cmp;
  }

  const n = notes(data, s, args);
  if (n.length > 0) out.notes = n;
  return out;
}

// ── Forecast to the end of the month ─────────────────────────────────────

function median(values: number[]): number {
  const v = [...values].sort((a, b) => a - b);
  const mid = Math.floor(v.length / 2);
  return v.length === 0 ? 0 : v.length % 2 ? v[mid] : (v[mid - 1] + v[mid]) / 2;
}

/** `month_forecast` tool. */
export function monthForecast(data: FinanceData): Json {
  const m = (v: number) => money(v, data.currency, data.lang);
  const month = monthOf(data.today);
  const day = Number(data.today.slice(8, 10));
  const days = daysInMonth(month);
  const rowsIn = (mo: string, lastDay = 31) =>
    data.transactions.filter((t) => monthOf(t.date) === mo && Number(t.date.slice(8, 10)) <= lastDay);
  const soFar = totals(rowsIn(month, day));

  const past = fullMonths(data, '0001-01-01', data.today).slice(-3);
  // What people usually still spend after this day of the month — big rent
  // on the 1st is already paid, so «темп × дни» would count it every day.
  const rest = past.map((p) => {
    const all = totals(rowsIn(p)).expense;
    return all - totals(rowsIn(p, day)).expense;
  });
  const expected = past.length > 0 ? median(rest) : (soFar.expense / day) * (days - day);
  const monthlyIncome = past.map((p) => totals(rowsIn(p)).income);

  const upcoming = data.subscriptions
    .filter((s) => s.nextDate && s.nextDate > data.today && s.nextDate <= monthEnd(month))
    .sort((a, b) => (a.nextDate! < b.nextDate! ? -1 : 1));
  const balance = data.accounts.reduce((sum, a) => sum + a.balanceBase, 0);

  return {
    month,
    today: data.today,
    days_left: days - day,
    spent_so_far: m(soFar.expense),
    income_so_far: m(soFar.income),
    expected_to_spend_till_month_end: m(expected),
    forecast_expense_for_month: m(soFar.expense + expected),
    based_on: past.length > 0
      ? `what was spent after day ${day} in ${past.join(', ')} (median)`
      : `the pace of this month only: no full months are recorded yet`,
    ...(past.length > 1
      ? { range: `${m(soFar.expense + Math.min(...rest))} … ${m(soFar.expense + Math.max(...rest))}` }
      : {}),
    ...(past.length > 0
      ? {
        usual_expense_per_month: m(median(past.map((p) => totals(rowsIn(p)).expense))),
        usual_income_per_month: m(median(monthlyIncome)),
      }
      : {}),
    money_on_accounts_now: m(balance),
    money_left_after_expected_spending: m(balance - expected),
    subscriptions_due_this_month: upcoming.map((s) => ({
      name: s.name, date: s.nextDate, amount: money(s.amount, s.currency, data.lang),
    })),
  };
}

// ── Unusual spending ─────────────────────────────────────────────────────

/** `unusual_spending` tool. */
export function unusualSpending(data: FinanceData, args: { from?: string; to?: string }): Json {
  const m = (v: number) => money(v, data.currency, data.lang);
  const from = args.from ?? monthStart(monthOf(data.today));
  const to = args.to ?? data.today;
  const s = select(data, { type: 'expense', from, to });
  const past = fullMonths(data, '0001-01-01', addDays(from, -1)).slice(-6);
  const usualMonth = median(past.map((p) =>
    totals(data.transactions.filter((t) => t.type === 'expense' && monthOf(t.date) === p)).expense
  ));

  const large: Array<{ t: AgentTx; usual: number }> = [];
  for (const t of s.rows) {
    const before = data.transactions
      .filter((x) => x.type === 'expense' && x.category === t.category && x.date < from && x.date >= addDays(from, -183))
      .map((x) => x.base);
    if (before.length < 5) continue;
    const usual = median(before);
    if (t.base >= usual * 3 && t.base >= usualMonth * 0.02) large.push({ t, usual });
  }
  large.sort((a, b) => b.t.base - a.t.base);

  const grown: Array<{ category: string; now: number; usual: number }> = [];
  if (past.length > 0) {
    // Part of one month is compared with the same days of other months: the
    // rent of the 1st is not «three times the usual» on the 11th.
    const sameDays = monthOf(from) === monthOf(to);
    const firstDay = from.slice(8);
    const lastDay = to === monthEnd(monthOf(to)) ? '31' : to.slice(8);
    const scale = sameDays ? 1 : daysBetween(from, to) / 30.4;
    for (const category of uniqueSorted(s.rows.map((t) => t.category))) {
      const now = s.rows.filter((t) => t.category === category).reduce((a, t) => a + t.base, 0);
      const perMonth = past.slice(-3).map((p) =>
        data.transactions
          .filter((t) =>
            t.type === 'expense' && t.category === category && monthOf(t.date) === p &&
            (!sameDays || (t.date.slice(8) >= firstDay && t.date.slice(8) <= lastDay))
          )
          .reduce((a, t) => a + t.base, 0)
      );
      const usual = (perMonth.reduce((a, b) => a + b, 0) / perMonth.length) * scale;
      if (now > usual * 1.5 && now - usual >= usualMonth * 0.03) grown.push({ category, now, usual });
    }
    grown.sort((a, b) => (b.now - b.usual) - (a.now - a.usual));
  }

  const seen = new Map<string, AgentTx[]>();
  for (const t of s.rows) {
    const id = [t.date, t.category, t.account, t.native, key(t.note)].join('|');
    seen.set(id, [...(seen.get(id) ?? []), t]);
  }
  const twice = [...seen.values()].filter((list) => list.length > 1);

  const line = (t: AgentTx) => ({
    date: t.date, amount: m(t.base), category: t.category, ...(t.note ? { note: t.note } : {}), person: t.person,
  });
  return {
    period: { from, to },
    large_operations: large.slice(0, 5).map((x) => ({ ...line(x.t), usual_for_category: m(x.usual) })),
    categories_above_usual: grown.slice(0, 5).map((g) => ({ category: g.category, now: m(g.now), usual: m(g.usual) })),
    possible_duplicates: twice.slice(0, 5).map((list) => ({ ...line(list[0]), times: list.length })),
    ...(past.length === 0 ? { notes: ['No full month is recorded before this period, so there is nothing to compare with.'] } : {}),
  };
}
