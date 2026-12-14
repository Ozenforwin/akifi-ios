// The tools the model can call, and their dispatch. The schemas are part of
// the cached prompt prefix: keep them byte-stable (no dates, no user data).
import type Anthropic from 'npm:@anthropic-ai/sdk@1.18.0';
import { ACTION_KINDS, type ActionArgs, nothingPrepared, type Prepared, prepareAction, SCREENS } from './actions.ts';
import { calculate, savingsMath, type SavingsArgs } from './finance-math.ts';
import { findOperations, type FindArgs, RefBook } from './operations.ts';
import { overview, type Section, SECTIONS } from './overview.ts';
import { GROUP_KEYS, monthForecast, report, type ReportArgs, ToolError, unusualSpending } from './report.ts';
import type { FinanceData } from './types.ts';

const DATE = { type: 'string', description: 'yyyy-MM-dd, included' };
const NAMES = (what: string) => ({ type: 'array', items: { type: 'string' }, description: what });

const FILTERS = {
  from: { ...DATE, description: 'First day, yyyy-MM-dd. Leave out for "from the very beginning".' },
  to: { ...DATE, description: 'Last day, yyyy-MM-dd. Leave out for today.' },
  categories: NAMES('Only these categories; exact names from the category list. «Еда» can be several: ["Продукты", "Ресторан", "Кофе"].'),
  accounts: NAMES('Only these accounts; exact names.'),
  people: NAMES('Only operations entered by these people; "me" is the user.'),
  text: NAMES('Only operations whose description or category contains ANY of these words: shop names, purposes («байк», «такси», «Netflix»). Give several spellings.'),
  min_amount: { type: 'number' },
  max_amount: { type: 'number' },
};

export const TOOLS: Anthropic.Tool[] = [
  {
    name: 'report',
    description:
      'Totals of expenses or income over ANY period of the whole history: sum, number of operations, average per month (over full months), per day and per operation, a breakdown by category / month / week / day / weekday / account / person / description, and a comparison with another period. The main tool: use it for every "how much", "average", "which month", "on what", "compare" question. Transfers between the user\'s own accounts are never counted.',
    input_schema: {
      type: 'object',
      properties: {
        type: { type: 'string', enum: ['expense', 'income', 'both'], description: '"both" gives income, expense and what is left. Default expense.' },
        ...FILTERS,
        group_by: { type: 'string', enum: GROUP_KEYS, description: '"note" groups by description (shops, income sources).' },
        compare_from: { ...DATE, description: 'First day of the period to compare with.' },
        compare_to: { ...DATE, description: 'Last day of the period to compare with.' },
        top: { type: 'integer', description: 'How many groups to list, default 8. Ask for as many as the answer will show.' },
      },
    },
  },
  {
    name: 'find_operations',
    description:
      'Single operations: the largest, the latest, those at a shop, on a day. Also the way to get the "ref" needed to edit or delete one. With type "transfer": moves between accounts (including money lent to people).',
    input_schema: {
      type: 'object',
      properties: {
        type: { type: 'string', enum: ['expense', 'income', 'both', 'transfer'], description: 'Default both.' },
        ...FILTERS,
        sort: { type: 'string', enum: ['newest', 'oldest', 'largest', 'smallest'], description: 'Default newest.' },
        limit: { type: 'integer', description: 'Default 10, at most 40.' },
      },
    },
  },
  {
    name: 'overview',
    description:
      'What the user has right now: accounts with balances, net worth (capital), debts (who owes the user, whom the user owes), savings goals, budgets (limit, spent, left), subscriptions. Ask only for the sections needed.',
    input_schema: {
      type: 'object',
      properties: { sections: { type: 'array', items: { type: 'string', enum: SECTIONS } } },
      required: ['sections'],
    },
  },
  {
    name: 'month_forecast',
    description: 'How the current month will end: spent so far, what is usually still spent by its end, money on the accounts, subscriptions still to be charged. For "will I have enough", "forecast", "how much can I spend".',
    input_schema: { type: 'object', properties: {} },
  },
  {
    name: 'unusual_spending',
    description: 'Operations much larger than usual, categories above their usual level, possible duplicates. Default: this month.',
    input_schema: { type: 'object', properties: { from: DATE, to: DATE } },
  },
  {
    name: 'calculate',
    description: 'Arithmetic. Use it for every sum, difference, share or percentage that a tool did not already give.',
    input_schema: { type: 'object', properties: { expression: { type: 'string', description: 'e.g. "269177 * 0.9 * 12"' } }, required: ['expression'] },
  },
  {
    name: 'savings_math',
    description: 'Saving and loans: how much will be saved, how long to reach a sum, what to save a month, a loan\'s monthly payment.',
    input_schema: {
      type: 'object',
      properties: {
        kind: { type: 'string', enum: ['grow', 'reach_target', 'loan'] },
        start: { type: 'number', description: 'Money already saved, or the loan amount.' },
        monthly: { type: 'number' },
        annual_rate_percent: { type: 'number' },
        months: { type: 'integer' },
        target: { type: 'number' },
        currency: { type: 'string', description: 'ISO code; default the display currency.' },
      },
      required: ['kind'],
    },
  },
  {
    name: 'prepare_action',
    description:
      'Prepares ONE change for the user to confirm with a button; nothing happens until they press it. add_operation: an expense or income for today on the main account (amount, category; currency if the user named one). edit_operation / delete_operation: needs "ref" from find_operations. change_budget: new limit of a budget. create_budgets: one or more monthly budgets. add_to_goal: put money into a savings goal. open_screen: a button that opens a screen — use it when the user wants something you cannot prepare, such as an operation for another day or account (new_expense / new_income).',
    input_schema: {
      type: 'object',
      properties: {
        action: { type: 'string', enum: ACTION_KINDS },
        type: { type: 'string', enum: ['expense', 'income'] },
        amount: { type: 'number' },
        currency: { type: 'string', description: 'ISO code, only if the user named a currency.' },
        category: { type: 'string', description: "The closest of the user's own categories." },
        note: { type: 'string', description: 'Short description, in the user\'s words.' },
        ref: { type: 'string' },
        budget: { type: 'string' },
        goal: { type: 'string' },
        budgets: {
          type: 'array',
          items: {
            type: 'object',
            properties: { category: { type: 'string' }, amount: { type: 'number' } },
            required: ['category', 'amount'],
          },
        },
        screen: { type: 'string', enum: SCREENS },
      },
      required: ['action'],
    },
  },
];

/**
 * The model's input in the shape the schema promises. Small models send
 * "[\\"month\\"]" for month, "Кофе" for ["Кофе"], "350" for 350 — read those;
 * a value outside an enum is an error, never an ignored filter.
 */
export function normalize(tool: Anthropic.Tool, input: Record<string, unknown>): Record<string, unknown> {
  const properties = (tool.input_schema.properties ?? {}) as Record<string, { type?: string; enum?: string[]; items?: { type?: string; enum?: string[] } }>;
  const out: Record<string, unknown> = {};
  for (const [name, raw] of Object.entries(input)) {
    const schema = properties[name];
    if (raw === null || raw === undefined || raw === '') continue;
    if (!schema) continue;
    let value = raw;
    if (schema.type === 'array') {
      if (typeof value === 'string') value = parsedList(value);
      if (!Array.isArray(value)) value = [value];
      if (schema.items?.type === 'string') value = (value as unknown[]).map(String).filter(Boolean);
      if ((value as unknown[]).length === 0) continue;
    } else if (schema.type === 'number' || schema.type === 'integer') {
      const n = typeof value === 'number' ? value : Number(String(value).replace(/[\s\u00a0\u202f]/g, '').replace(',', '.'));
      if (!Number.isFinite(n)) throw new ToolError(`"${name}" must be a number.`);
      value = schema.type === 'integer' ? Math.round(n) : n;
    } else if (schema.type === 'string') {
      const text = String(Array.isArray(value) ? value[0] : value).trim();
      value = text;
      if (schema.enum && !schema.enum.includes(text)) {
        const word = text.replace(/[^a-z_]/gi, '').toLowerCase();
        if (!schema.enum.includes(word)) throw new ToolError(`"${name}" must be one of: ${schema.enum.join(', ')}.`);
        value = word;
      }
    }
    out[name] = value;
  }
  return out;
}

function parsedList(text: string): unknown[] {
  if (text.trim().startsWith('[')) {
    try {
      const list = JSON.parse(text);
      if (Array.isArray(list)) return list;
    } catch { /* a plain string after all */ }
  }
  return [text];
}

export interface ToolCallLog {
  name: string;
  input: unknown;
  ok: boolean;
}

/** One question's tools: the data, the refs shown so far, what was prepared. */
export class ToolBox {
  readonly refs = new RefBook();
  readonly prepared: Prepared = nothingPrepared();
  readonly calls: ToolCallLog[] = [];

  constructor(private readonly data: FinanceData) {}

  /** Always returns text for the model; a mistake in its input is explained to it. */
  run(name: string, input: unknown): { text: string; isError: boolean } {
    const args = (input && typeof input === 'object' ? input : {}) as Record<string, unknown>;
    try {
      const tool = TOOLS.find((t) => t.name === name);
      if (!tool) throw new ToolError(`There is no tool "${name}".`);
      const result = this.dispatch(name, normalize(tool, args));
      this.calls.push({ name, input: args, ok: true });
      return { text: JSON.stringify(result), isError: false };
    } catch (e) {
      this.calls.push({ name, input: args, ok: false });
      if (e instanceof ToolError) return { text: e.message, isError: true };
      console.error(`[assistant] tool ${name} failed: ${(e as Error)?.message ?? 'unknown'}`);
      return { text: 'This tool failed. Try another way or tell the user it did not work.', isError: true };
    }
  }

  private dispatch(name: string, args: Record<string, unknown>): unknown {
    switch (name) {
      case 'report': return report(this.data, args as ReportArgs);
      case 'find_operations': return findOperations(this.data, args as FindArgs, this.refs);
      case 'overview': {
        const asked = Array.isArray(args.sections) ? args.sections : [];
        const sections = asked.filter((s): s is Section => SECTIONS.includes(s as Section));
        if (sections.length === 0) throw new ToolError(`"sections" must list some of: ${SECTIONS.join(', ')}.`);
        return overview(this.data, sections);
      }
      case 'month_forecast': return monthForecast(this.data);
      case 'unusual_spending': return unusualSpending(this.data, args as { from?: string; to?: string });
      case 'calculate': return calculate(this.data, args.expression);
      case 'savings_math': return savingsMath(this.data, args as SavingsArgs);
      case 'prepare_action': return prepareAction(this.data, args as ActionArgs, this.refs, this.prepared);
      default: throw new ToolError(`There is no tool "${name}".`);
    }
  }
}
