// What the assistant may spend. Two limits, both enforced by the database
// before any model call (migration 20261211200000): questions per person
// per calendar month, and dollars per month for the whole app.
import type { SupabaseClient } from '../types.ts';
import type { Usage } from './model.ts';
import type { Lang } from './types.ts';

function positiveEnv(name: string, fallback: number): number {
  const n = Number(Deno.env.get(name));
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

export const USER_MONTHLY_QUESTIONS = Math.floor(positiveEnv('ASSISTANT_USER_MONTHLY_QUESTIONS', 30));
export const APP_MONTHLY_USD = positiveEnv('ASSISTANT_APP_MONTHLY_USD', 10);
/** Held back while a question is being answered, so that parallel ones
 *  cannot overshoot the cap together; replaced by the real cost. */
export const RESERVE_USD = 0.03;

export type Ticket = { allowed: true; id: number } | { allowed: false; reason: 'user' | 'app' };

export async function takeTicket(service: SupabaseClient, userId: string): Promise<Ticket> {
  // bounded-fetch: the RPC returns one jsonb value
  const { data, error } = await service.rpc('ai_usage_take', {
    p_user_id: userId,
    p_user_limit: USER_MONTHLY_QUESTIONS,
    p_cap_usd: APP_MONTHLY_USD,
    p_reserve_usd: RESERVE_USD,
  });
  // Fail closed: without the counter there is no cap.
  if (error) throw new Error(`ai_usage_take: ${error.code ?? 'failed'}`);
  const r = data as { allowed?: boolean; id?: number; reason?: string } | null;
  if (r?.allowed === true && typeof r.id === 'number') return { allowed: true, id: r.id };
  return { allowed: false, reason: r?.reason === 'app' ? 'app' : 'user' };
}

/** Records the real cost. `counts: false` gives the person the question back. */
export async function settleTicket(service: SupabaseClient, id: number, model: string, usage: Usage, counts: boolean): Promise<void> {
  // bounded-fetch: the RPC returns nothing
  const { error } = await service.rpc('ai_usage_settle', {
    p_id: id,
    p_cost_usd: Math.round(usage.costUsd * 1e6) / 1e6,
    p_model: model,
    p_input_tokens: usage.input + usage.cacheWrite + usage.cacheRead,
    p_output_tokens: usage.output,
    p_counts: counts,
  });
  // The reserve stays counted, so a failure here never lets spending grow.
  if (error) console.error(`[assistant] ai_usage_settle: ${error.code ?? 'failed'}`);
}

/** «1 января» — the day the limits start over. */
export function nextMonthStart(now: Date, lang: Lang): string {
  const first = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));
  const locale = { ru: 'ru-RU', en: 'en-US', es: 'es-ES' }[lang];
  return new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(first);
}

export function limitMessage(reason: 'user' | 'app', lang: Lang, now: Date = new Date()): string {
  const date = nextMonthStart(now, lang);
  const n = USER_MONTHLY_QUESTIONS;
  if (reason === 'user') {
    return {
      ru: `Вопросы на этот месяц закончились: их ${n}. Новые появятся ${date}.`,
      en: `You have used all ${n} questions for this month. New ones arrive on ${date}.`,
      es: `Has usado las ${n} preguntas de este mes. Habrá nuevas el ${date}.`,
    }[lang];
  }
  return {
    ru: `Ассистент отдыхает до ${date}: вопросы на этот месяц закончились у всех. Остальное в приложении работает как обычно.`,
    en: `The assistant is resting until ${date}: this month's questions have run out for everyone. The rest of the app works as usual.`,
    es: `El asistente descansa hasta el ${date}: las preguntas de este mes se han agotado para todos. El resto de la app funciona como siempre.`,
  }[lang];
}
