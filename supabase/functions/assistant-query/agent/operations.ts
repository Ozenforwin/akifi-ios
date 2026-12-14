// The `find_operations` tool: single operations and transfers, with refs
// («op3») the model uses to propose an edit or a deletion.
import { key, matchNames, money } from './money.ts';
import { type Filter, periodOf, select, ToolError } from './report.ts';
import { isDate } from './dates.ts';
import type { AgentTx, FinanceData } from './types.ts';

type Json = Record<string, unknown>;

/** Operations shown to the model during one question, by ref. */
export class RefBook {
  private byRef = new Map<string, AgentTx>();
  private refs = new Map<string, string>();

  refOf(tx: AgentTx): string {
    const known = this.refs.get(tx.id);
    if (known) return known;
    const ref = `op${this.refs.size + 1}`;
    this.refs.set(tx.id, ref);
    this.byRef.set(ref, tx);
    return ref;
  }

  get(ref: unknown): AgentTx | undefined {
    return typeof ref === 'string' ? this.byRef.get(ref.trim()) : undefined;
  }
}

export interface FindArgs extends Omit<Filter, 'type'> {
  type?: 'expense' | 'income' | 'both' | 'transfer';
  sort?: 'newest' | 'oldest' | 'largest' | 'smallest';
  limit?: number;
}

const MAX_ROWS = 40;

export function findOperations(data: FinanceData, args: FindArgs, refs: RefBook): Json {
  const limit = Math.min(MAX_ROWS, Math.max(1, args.limit ?? 10));
  if (args.type === 'transfer') return findTransfers(data, args, limit);

  const { type = 'both', ...filter } = args;
  const s = select(data, { ...filter, type });
  const order = args.sort ?? 'newest';
  // `transactions` come newest first; a stable sort keeps the entry order
  // of one day.
  const rows = [...s.rows].sort((a, b) =>
    order === 'newest'
      ? (a.date < b.date ? 1 : a.date > b.date ? -1 : 0)
      : order === 'oldest'
      ? (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)
      : order === 'largest'
      ? b.base - a.base
      : a.base - b.base
  );
  const shown = rows.slice(0, limit);
  const people = new Set(data.transactions.map((t) => t.person)).size > 1;
  return {
    period: periodOf(data, s, args.from),
    ...(Object.keys(s.matched).length > 0 ? { filter: s.matched } : {}),
    found: rows.length,
    total: {
      expense: money(rows.filter((t) => t.type === 'expense').reduce((a, t) => a + t.base, 0), data.currency, data.lang),
      income: money(rows.filter((t) => t.type === 'income').reduce((a, t) => a + t.base, 0), data.currency, data.lang),
    },
    ...(rows.length > shown.length ? { shown: shown.length } : {}),
    operations: shown.map((t) => ({
      ref: refs.refOf(t),
      date: t.date,
      type: t.type,
      amount: money(t.native, t.currency, data.lang),
      ...(t.currency !== data.currency ? { in_display_currency: money(t.base, data.currency, data.lang) } : {}),
      category: t.category,
      account: t.account,
      ...(people ? { person: t.person } : {}),
      ...(t.note ? { note: t.note.slice(0, 80) } : {}),
    })),
  };
}

/** Moves between accounts — never income or expense. */
function findTransfers(data: FinanceData, args: FindArgs, limit: number): Json {
  for (const [name, value] of [['from', args.from], ['to', args.to]] as const) {
    if (value !== undefined && !isDate(value)) throw new ToolError(`"${name}" must be a real date, yyyy-MM-dd.`);
  }
  const from = args.from ?? '0001-01-01';
  const to = args.to ?? data.today;
  let names: Set<string> | null = null;
  if (args.accounts?.length) {
    const existing = [...new Set([...data.accounts.map((a) => a.name), ...data.transfers.flatMap((t) => [t.from, t.to])])];
    const { found, missing } = matchNames(args.accounts, existing);
    if (missing.length > 0) throw new ToolError(`No account called ${missing.join(', ')}. Existing: ${existing.join(', ')}.`);
    names = new Set(found);
  }
  const rows = data.transfers
    .filter((t) => t.date >= from && t.date <= to && (!names || names.has(t.from) || names.has(t.to)))
    .sort((a, b) => (args.sort === 'largest' ? b.base - a.base : a.date < b.date ? 1 : -1));
  const routes = new Map<string, { from: string; to: string; base: number; count: number }>();
  for (const t of rows) {
    const id = `${key(t.from)}>${key(t.to)}`;
    const r = routes.get(id) ?? { from: t.from, to: t.to, base: 0, count: 0 };
    r.base += t.base;
    r.count += 1;
    routes.set(id, r);
  }
  return {
    type: 'transfer',
    found: rows.length,
    routes: [...routes.values()].sort((a, b) => b.base - a.base).slice(0, 15).map((r) => ({
      from: r.from, to: r.to, total: money(r.base, data.currency, data.lang), transfers: r.count,
    })),
    transfers: rows.slice(0, limit).map((t) => ({
      date: t.date, from: t.from, to: t.to, amount: money(t.native, t.currency, data.lang),
    })),
  };
}
