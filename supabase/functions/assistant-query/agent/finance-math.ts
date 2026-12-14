// `calculate` and `savings_math` — arithmetic the model must not do itself.
import { calculator, compoundInterest, loanPayment } from '../tools/finmath.ts';
import { money } from './money.ts';
import { ToolError } from './report.ts';
import type { FinanceData } from './types.ts';

type Json = Record<string, unknown>;

/** Models paste amounts as they read them: «345 298 ₽ * 12», «1 200,50». */
export function cleanExpression(raw: string): string {
  return raw
    .replace(/[₽$€£¥₫฿×х·]/g, (c) => (c === '×' || c === 'х' || c === '·' ? '*' : ''))
    .replace(/[÷:]/g, '/')
    .replace(/[−–—]/g, '-')
    .replace(/(\d)[\s\u00a0\u202f](?=\d{3}(\D|$))/g, '$1')
    // «1,200.50»: a thousands comma, not the decimal one of «0,125».
    .replace(/([1-9]\d{0,2}),(?=\d{3}(\D|$))/g, '$1')
    .replace(/(\d+(?:[.,]\d+)?)\s*%/g, '($1/100)')
    // A leading or parenthesised minus has no left operand.
    .replace(/(^|\()\s*-/g, '$10-')
    .trim();
}

export function calculate(data: FinanceData, expression: unknown): Json {
  if (typeof expression !== 'string' || !expression.trim()) throw new ToolError('Give "expression", e.g. "(345298 - 269177) * 12".');
  const clean = cleanExpression(expression);
  try {
    const result = calculator(clean);
    return { expression: clean, result, as_money: money(result, data.currency, data.lang) };
  } catch (e) {
    throw new ToolError(`Cannot calculate "${clean}": ${(e as Error).message}. Use digits, + - * / and parentheses.`);
  }
}

export interface SavingsArgs {
  kind?: 'grow' | 'reach_target' | 'loan';
  start?: number;
  monthly?: number;
  annual_rate_percent?: number;
  months?: number;
  target?: number;
  currency?: string;
}

export function savingsMath(data: FinanceData, a: SavingsArgs): Json {
  const currency = /^[A-Za-z]{3}$/.test(a.currency ?? '') ? a.currency!.toUpperCase() : data.currency;
  const m = (v: number) => money(v, currency, data.lang);
  const start = Math.max(0, Number(a.start ?? 0));
  const monthly = Math.max(0, Number(a.monthly ?? 0));
  const rate = Math.max(0, Number(a.annual_rate_percent ?? 0)) / 100;

  if (a.kind === 'loan') {
    const months = Math.round(Number(a.months));
    if (!(start > 0) || !(months > 0)) throw new ToolError('A loan needs "start" (its amount) and "months".');
    const r = loanPayment({ principal: start, rate, termMonths: months });
    return { monthly_payment: m(r.monthly), total_paid: m(r.totalPaid), overpayment: m(r.overpay) };
  }

  if (a.kind === 'reach_target') {
    const target = Number(a.target);
    if (!(target > 0)) throw new ToolError('Give "target".');
    if (start >= target) return { already_reached: true };
    if (a.months && Number(a.months) > 0 && !monthly) {
      const n = Math.round(Number(a.months));
      const i = rate / 12;
      const grown = start * Math.pow(1 + i, n);
      const need = i === 0 ? (target - start) / n : (target - grown) * i / (Math.pow(1 + i, n) - 1);
      return { needed_per_month: m(Math.max(0, need)), months: n };
    }
    if (!(monthly > 0)) throw new ToolError('Give "monthly" (what is saved a month) or "months".');
    let balance = start;
    let n = 0;
    while (balance < target && n < 1200) {
      balance = balance * (1 + rate / 12) + monthly;
      n += 1;
    }
    if (n >= 1200) return { never: 'not within 100 years at this pace' };
    return { months: n, years: Math.round((n / 12) * 10) / 10, saved_by_then: m(balance) };
  }

  if (a.kind === 'grow') {
    const months = Math.round(Number(a.months));
    if (!(months > 0)) throw new ToolError('Give "months".');
    if (months % 12 === 0) {
      const r = compoundInterest({ principal: start, rate, years: months / 12, monthlyContribution: monthly });
      return { balance: m(r.futureValue), put_in: m(r.totalContributed), interest: m(r.totalInterest), months };
    }
    let balance = start;
    for (let i = 0; i < Math.min(months, 1200); i++) balance = balance * (1 + rate / 12) + monthly;
    const put = start + monthly * months;
    return { balance: m(balance), put_in: m(put), interest: m(balance - put), months };
  }

  throw new ToolError('"kind" must be grow, reach_target or loan.');
}
