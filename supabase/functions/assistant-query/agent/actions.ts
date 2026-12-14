// The `prepare_action` tool. It changes nothing: it builds the button the
// user confirms, in the payload shapes `assistant-action` executes.
import type { AssistantAction, RecommendedAction } from '../../_shared/assistant-schema.ts';
import { matchNames, money } from './money.ts';
import { report, ToolError } from './report.ts';
import { addMonths, monthOf, monthStart } from './dates.ts';
import type { RefBook } from './operations.ts';
import type { AgentCategory, FinanceData, Lang } from './types.ts';

export type ActionKind =
  | 'add_operation'
  | 'edit_operation'
  | 'delete_operation'
  | 'change_budget'
  | 'create_budgets'
  | 'add_to_goal'
  | 'open_screen';

export const ACTION_KINDS: ActionKind[] = [
  'add_operation', 'edit_operation', 'delete_operation', 'change_budget', 'create_budgets', 'add_to_goal', 'open_screen',
];

export type ScreenName = 'operations' | 'budgets' | 'new_expense' | 'new_income';
export const SCREENS: ScreenName[] = ['operations', 'budgets', 'new_expense', 'new_income'];

export interface ActionArgs {
  action?: ActionKind;
  type?: 'expense' | 'income';
  amount?: number;
  currency?: string;
  category?: string;
  note?: string;
  ref?: string;
  budget?: string;
  goal?: string;
  budgets?: Array<{ category?: string; amount?: number }>;
  screen?: ScreenName;
}

/** What the answer carries besides its text. */
export interface Prepared {
  actions: AssistantAction[];
  facts: string[];
  recommended: RecommendedAction[];
}

export function nothingPrepared(): Prepared {
  return { actions: [], facts: [], recommended: [] };
}

const LABELS: Record<string, Record<Lang, string>> = {
  addExpense: { ru: 'Записать расход', en: 'Add expense', es: 'Añadir gasto' },
  addIncome: { ru: 'Записать доход', en: 'Add income', es: 'Añadir ingreso' },
  edit: { ru: 'Изменить операцию', en: 'Edit operation', es: 'Editar operación' },
  remove: { ru: 'Удалить операцию', en: 'Delete operation', es: 'Eliminar operación' },
  budget: { ru: 'Изменить лимит', en: 'Change limit', es: 'Cambiar límite' },
  newBudget: { ru: 'Создать бюджет', en: 'Create budget', es: 'Crear presupuesto' },
  newBudgets: { ru: 'Создать бюджеты', en: 'Create budgets', es: 'Crear presupuestos' },
  goal: { ru: 'Пополнить цель', en: 'Add to goal', es: 'Añadir a la meta' },
  operations: { ru: 'Открыть операции', en: 'Open transactions', es: 'Abrir operaciones' },
  budgets: { ru: 'Открыть бюджеты', en: 'Open budgets', es: 'Abrir presupuestos' },
  new_expense: { ru: 'Добавить расход', en: 'Add expense', es: 'Añadir gasto' },
  new_income: { ru: 'Добавить доход', en: 'Add income', es: 'Añadir ingreso' },
  perMonth: { ru: 'мес', en: 'mo', es: 'mes' },
  budgetWord: { ru: 'бюджет', en: 'budget', es: 'presupuesto' },
};

function label(name: string, lang: Lang): string {
  return LABELS[name][lang];
}

function positive(value: unknown, name: string): number {
  const n = Number(value);
  if (!Number.isFinite(n) || n <= 0) throw new ToolError(`"${name}" must be a number above zero. Ask the user for it if they did not say.`);
  return Math.round(n * 100) / 100;
}

function findCategory(data: FinanceData, name: string | undefined, type: 'income' | 'expense'): AgentCategory {
  const own = data.categories.filter((c) => c.type === type);
  const list = own.map((c) => c.name).join(', ') || 'none';
  if (!name) throw new ToolError(`Give "category": the closest of the user's ${type} categories — ${list}.`);
  const { found } = matchNames([name], own.map((c) => c.name));
  const hit = own.find((c) => c.name === found[0]);
  if (!hit) throw new ToolError(`No ${type} category "${name}". Pick the closest of: ${list}.`);
  return hit;
}

export function prepareAction(data: FinanceData, args: ActionArgs, refs: RefBook, out: Prepared): Record<string, unknown> {
  const lang = data.lang;
  const push = (action: AssistantAction, what: string): Record<string, unknown> => {
    // One answer, one action: a second call replaces the first.
    out.actions = [action];
    return {
      prepared: what,
      button: action.label,
      next: 'Nothing is done yet. Tell the user in one short sentence what will happen when they press the button below.',
    };
  };

  switch (args.action) {
    case 'add_operation': {
      const type = args.type === 'income' ? 'income' : 'expense';
      const amount = positive(args.amount, 'amount');
      const category = findCategory(data, args.category, type);
      const currency = /^[A-Za-z]{3}$/.test(args.currency ?? '') ? args.currency!.toUpperCase() : data.currency;
      const note = args.note?.trim().slice(0, 200) || null;
      return push(
        {
          type: 'create_transaction',
          label: label(type === 'income' ? 'addIncome' : 'addExpense', lang),
          payload: {
            amount, tx_type: type, currency, category_id: category.id, category_name: category.name,
            category_hint: category.name, description: note,
          },
        },
        `${type} ${money(amount, currency, lang)}, category "${category.name}", today, on the user's main account`,
      );
    }

    case 'edit_operation':
    case 'delete_operation': {
      const tx = refs.get(args.ref);
      if (!tx) throw new ToolError('Find the operation with find_operations first and pass its "ref".');
      if (!tx.isMine) throw new ToolError(`${tx.person} entered this operation; only they can change it.`);
      const what = `${tx.date}, ${money(tx.native, tx.currency, lang)}, "${tx.category}"${tx.note ? `, ${tx.note}` : ''}`;
      if (args.action === 'delete_operation') {
        return push(
          {
            type: 'delete_transaction',
            label: label('remove', lang),
            payload: { transaction_id: tx.id, amount: tx.native, category_name: tx.category },
          },
          `delete ${what}`,
        );
      }
      const payload: Record<string, unknown> = { transaction_id: tx.id };
      const changes: string[] = [];
      if (args.amount !== undefined) {
        if (tx.currency !== 'RUB') {
          throw new ToolError('The amount of an operation on a foreign-currency account can only be changed by opening it in the app.');
        }
        payload.amount = positive(args.amount, 'amount');
        changes.push(`amount → ${money(payload.amount as number, tx.currency, lang)}`);
      }
      if (args.category) {
        const category = findCategory(data, args.category, tx.type);
        payload.category_id = category.id;
        payload.category_name = category.name;
        changes.push(`category → "${category.name}"`);
      }
      if (args.note !== undefined) {
        payload.description = args.note.trim().slice(0, 200);
        changes.push(`description → "${payload.description}"`);
      }
      if (changes.length === 0) throw new ToolError('Say what to change: amount, category or note. The date and the account are changed by opening the operation in the app.');
      return push({ type: 'edit_transaction', label: label('edit', lang), payload }, `${what}: ${changes.join(', ')}`);
    }

    case 'change_budget': {
      const own = data.budgets.filter((b) => b.isMine);
      const names = own.map((b) => b.name);
      const { found } = matchNames([args.budget ?? ''], names);
      const budget = own.find((b) => b.name === found[0]) ?? (own.length === 1 && !args.budget ? own[0] : undefined);
      if (!budget) throw new ToolError(`Which budget? The user's budgets: ${names.join(', ') || 'none'}.`);
      const amount = positive(args.amount, 'amount');
      return push(
        {
          type: 'edit_budget',
          label: label('budget', lang),
          payload: { budget_id: budget.id, new_amount: amount, old_amount: budget.amount, category_name: budget.name },
        },
        `budget "${budget.name}": limit ${money(budget.amount, budget.currency, lang)} → ${money(amount, budget.currency, lang)}`,
      );
    }

    case 'create_budgets': {
      const wanted = (args.budgets ?? []).slice(0, 10);
      if (wanted.length === 0) throw new ToolError('Give "budgets": [{category, amount}] — the amount is per month. Use report with group_by "category" to choose sensible amounts.');
      const items = wanted.map((b) => ({ category: findCategory(data, b.category, 'expense'), amount: positive(b.amount, 'amount') }));
      const m = (v: number) => money(v, data.currency, lang);
      const now = monthOf(data.today);
      out.facts = items.map(({ category, amount }) => {
        const usual = usualPerMonth(data, category.name, monthStart(addMonths(now, -3)));
        const before = usual === null ? category.name : `${category.name}: ~${usual}/${label('perMonth', lang)}`;
        return `${before} → ${label('budgetWord', lang)} ${m(amount)}`;
      });
      return push(
        {
          type: 'smart_budget_create',
          label: label(items.length === 1 ? 'newBudget' : 'newBudgets', lang),
          payload: {
            budgets: items.map(({ category, amount }) => ({ category_id: category.id, category_name: category.name, amount })),
          },
        },
        items.map(({ category, amount }) => `${category.name} ${m(amount)} per month`).join('; ') + ' (the list is shown under the answer, do not repeat it)',
      );
    }

    case 'add_to_goal': {
      const { found } = matchNames([args.goal ?? ''], data.goals.map((g) => g.name));
      const goal = data.goals.find((g) => g.name === found[0]) ?? (data.goals.length === 1 && !args.goal ? data.goals[0] : undefined);
      if (!goal) throw new ToolError(`Which goal? The user's goals: ${data.goals.map((g) => g.name).join(', ') || 'none'}.`);
      const amount = positive(args.amount, 'amount');
      return push(
        { type: 'savings_contribute', label: label('goal', lang), payload: { goal_id: goal.id, goal_name: goal.name, amount } },
        `add ${money(amount, goal.currency, lang)} to the goal "${goal.name}"`,
      );
    }

    case 'open_screen': {
      const screen = args.screen;
      if (!screen || !SCREENS.includes(screen)) throw new ToolError(`"screen" must be one of: ${SCREENS.join(', ')}.`);
      const type = ({ operations: 'open_transactions', budgets: 'open_budget_tab', new_expense: 'open_add_expense', new_income: 'open_add_income' } as const)[screen];
      out.recommended = [{ id: `open_${screen}`, label: label(screen, lang), action_type: type }];
      return {
        prepared: `a button that opens "${screen}"`,
        button: label(screen, lang),
        next: 'The screen opens empty: nothing is filled in. Tell the user in one short sentence what to enter there.',
      };
    }

    default:
      throw new ToolError(`"action" must be one of: ${ACTION_KINDS.join(', ')}.`);
  }
}

/** «~12 000 ₽» — the category's average over recent full months, if any. */
function usualPerMonth(data: FinanceData, category: string, from: string): string | null {
  try {
    const r = report(data, { type: 'expense', categories: [category], from });
    const avg = r.average_per_month as { amount?: string } | undefined;
    return avg?.amount ?? null;
  } catch {
    return null;
  }
}
