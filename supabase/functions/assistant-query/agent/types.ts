// What the assistant's agent knows about one user, loaded once per question
// (load.ts) and read by the tools (tools.ts). Plain data: every calculation
// over it is a pure function and is tested without a database or a model.

export type Lang = 'ru' | 'en' | 'es';
export type Tone = 'balanced' | 'strict' | 'friendly';

export interface AgentAccount {
  id: string;
  name: string;
  /** ISO code, upper case. */
  currency: string;
  /** Main units of the account's own currency. */
  balance: number;
  /** The same in the user's display currency. */
  balanceBase: number;
  isShared: boolean;
}

/** An income or an expense on a money account. Never a transfer leg. */
export interface AgentTx {
  id: string;
  /** The user's local calendar day, yyyy-MM-dd. */
  date: string;
  type: 'income' | 'expense';
  /** Main units of the account's currency (ADR-001 `amount_native`). */
  native: number;
  currency: string;
  /** The same in the display currency — the only field that is ever summed. */
  base: number;
  category: string;
  account: string;
  /** Who entered it: `ME` or a co-member's name. */
  person: string;
  isMine: boolean;
  note: string;
}

export interface AgentTransfer {
  date: string;
  from: string;
  to: string;
  native: number;
  currency: string;
  base: number;
}

export interface AgentDebt {
  person: string;
  /** > 0: they owe the user; < 0: the user owes them. */
  balance: number;
  balanceBase: number;
  currency: string;
  dueDate: string | null;
  note: string;
}

export interface AgentGoal {
  id: string;
  name: string;
  saved: number;
  target: number;
  currency: string;
  deadline: string | null;
}

export interface AgentSubscription {
  name: string;
  amount: number;
  currency: string;
  amountBase: number;
  /** weekly / monthly / quarterly / yearly / custom */
  period: string;
  nextDate: string | null;
}

export interface AgentBudget {
  id: string;
  name: string;
  currency: string;
  /** The limit the user set; `limit` adds what was carried over. */
  amount: number;
  limit: number;
  spent: number;
  remaining: number;
  utilization: number;
  periodStart: string;
  periodEnd: string;
  daysLeft: number;
  safePerDay: number;
  categories: string[];
  isMine: boolean;
}

export interface AgentHolding {
  name: string;
  kind: string;
  value: number;
  valueBase: number;
  currency: string;
}

export interface AgentCategory {
  id: string;
  name: string;
  type: 'income' | 'expense';
}

/** How an operation's author is called when it is the user. */
export const ME = 'me';

export interface FinanceData {
  today: string;
  /** Display currency: every `base` amount is in it. */
  currency: string;
  lang: Lang;
  tone: Tone;
  accounts: AgentAccount[];
  transactions: AgentTx[];
  transfers: AgentTransfer[];
  /** The user's own categories — the only ones a new operation can use. */
  categories: AgentCategory[];
  people: string[];
  debts: AgentDebt[];
  goals: AgentGoal[];
  subscriptions: AgentSubscription[];
  budgets: AgentBudget[];
  assets: AgentHolding[];
  liabilities: AgentHolding[];
}
