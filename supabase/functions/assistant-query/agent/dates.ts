// Calendar arithmetic on yyyy-MM-dd strings (the user's local days).
import { addDays, parseDateOnly, toDateOnly } from '../../_shared/utils.ts';

export { addDays };

export function isDate(value: unknown): value is string {
  return typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    !Number.isNaN(Date.parse(`${value}T00:00:00Z`)) && toDateOnly(parseDateOnly(value)) === value;
}

/** Whole days from `from` to `to`, both included. */
export function daysBetween(from: string, to: string): number {
  return Math.round((parseDateOnly(to).getTime() - parseDateOnly(from).getTime()) / 86_400_000) + 1;
}

export function monthOf(date: string): string {
  return date.slice(0, 7);
}

export function monthStart(month: string): string {
  return `${month}-01`;
}

export function addMonths(month: string, n: number): string {
  const [y, m] = month.split('-').map(Number);
  const index = y * 12 + (m - 1) + n;
  return `${Math.floor(index / 12)}-${String((index % 12) + 1).padStart(2, '0')}`;
}

export function monthEnd(month: string): string {
  return addDays(monthStart(addMonths(month, 1)), -1);
}

export function daysInMonth(month: string): number {
  return Number(monthEnd(month).slice(8, 10));
}

/** Every month from `a` to `b`, both included. */
export function monthsBetween(a: string, b: string): string[] {
  const out: string[] = [];
  for (let m = a; m <= b && out.length < 1200; m = addMonths(m, 1)) out.push(m);
  return out;
}

/** 1 = Monday … 7 = Sunday. */
export function weekday(date: string): number {
  return parseDateOnly(date).getUTCDay() || 7;
}

export function weekStart(date: string): string {
  return addDays(date, 1 - weekday(date));
}

/** Months left to save in, rounded up: 11 Dec → 1 Mar is 3 (Dec, Jan, Feb). */
export function monthsUntil(today: string, deadline: string): number {
  let n = 0;
  for (let m = monthOf(today); m < monthOf(deadline) && n < 1200; m = addMonths(m, 1)) n++;
  return Math.max(1, n + (deadline.slice(8) > today.slice(8) ? 1 : 0));
}
