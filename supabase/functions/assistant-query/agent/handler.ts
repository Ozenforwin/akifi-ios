// The assistant's request path: limits → data → model → answer, saved to
// the chat. Called by index.ts after authentication and validation.
import { type AssistantIntent, sanitizeAssistantResponse } from '../../_shared/assistant-schema.ts';
import { normalizeForMatch } from '../../_shared/utils.ts';
import type { SupabaseClient } from '../types.ts';
import { limitMessage, settleTicket, takeTicket } from './limits.ts';
import { loadFinanceData } from './load.ts';
import { type AgentAnswer, runAgent, type Turn } from './loop.ts';
import { anthropicClient, EFFORT, MODEL, type ModelClient, noUsage } from './model.ts';
import type { Lang } from './types.ts';

export interface AgentRequest {
  service: SupabaseClient;
  db: SupabaseClient;
  userId: string;
  source: string;
  question: string;
  conversationId: string | null;
  lang: Lang;
  today: string;
  timeZone: string;
  currency: string;
  /** Units of CODE per 1 USD. */
  rates: Map<string, number>;
}

const FAILED: Record<Lang, string> = {
  ru: 'Не получилось ответить. Попробуйте ещё раз через минуту.',
  en: 'I could not answer. Please try again in a minute.',
  es: 'No he podido responder. Inténtalo de nuevo en un minuto.',
};
const REFUSED: Record<Lang, string> = {
  ru: 'На этот вопрос ответить не могу. Спросите о ваших деньгах.',
  en: 'I cannot answer that one. Ask me about your money.',
  es: 'No puedo responder a eso. Pregúntame por tu dinero.',
};

/** `*` — everyone; otherwise a comma-separated list of user ids. Empty — no one. */
export function agentEnabled(userId: string, setting = Deno.env.get('ASSISTANT_AGENT_USERS') ?? ''): boolean {
  const list = setting.split(',').map((s) => s.trim().toLowerCase()).filter(Boolean);
  return list.includes('*') || list.includes(userId.toLowerCase());
}

/** The label older clients and the request log expect; nothing depends on it. */
export function intentOf(answer: AgentAnswer): AssistantIntent {
  const action = answer.box.prepared.actions[0]?.type;
  switch (action) {
    case 'create_transaction': return 'create_transaction';
    case 'edit_transaction': return 'edit_transaction';
    case 'delete_transaction': return 'delete_transaction';
    case 'edit_budget': return 'edit_budget';
    case 'smart_budget_create': return 'smart_budget_create';
    case 'savings_contribute': return 'savings_contribute';
  }
  const used = new Set(answer.box.calls.map((c) => c.name));
  if (used.has('report')) return 'spend_summary';
  if (used.has('find_operations')) return 'top_expenses';
  if (used.has('month_forecast')) return 'forecast';
  if (used.has('unusual_spending')) return 'anomalies';
  return 'help';
}

/** The conversation to write to: the given one if it is the user's, else a new one. */
async function openConversation(r: AgentRequest): Promise<{ id: string | null; isNew: boolean }> {
  if (r.conversationId) {
    const { data } = await r.service.from('ai_conversations').select('id').eq('id', r.conversationId).eq('user_id', r.userId).maybeSingle();
    if (data?.id) return { id: data.id, isNew: false };
  }
  const { data } = await r.service.from('ai_conversations')
    .insert({ user_id: r.userId, source: r.source, title: r.question.slice(0, 100) }).select('id').single();
  return { id: data?.id ?? null, isNew: true };
}

async function loadHistory(r: AgentRequest, conversationId: string): Promise<Turn[]> {
  const { data } = await r.service.from('ai_messages').select('role,content')
    .eq('conversation_id', conversationId).eq('user_id', r.userId).in('role', ['user', 'assistant'])
    .order('created_at', { ascending: false }).limit(12); // bounded-fetch: the live window of a chat
  return ((data ?? []) as Turn[]).reverse();
}

export async function answerQuestion(
  r: AgentRequest,
  client: ModelClient | null = anthropicClient(),
): Promise<Record<string, unknown>> {
  const startedAt = Date.now();
  const usage = noUsage();

  const log = async (status: 'success' | 'fallback' | 'limited' | 'error', payload: Record<string, unknown>, extra: Record<string, unknown> = {}) => {
    const { data, error } = await r.service.from('ai_requests').insert({
      user_id: r.userId,
      source: r.source,
      query: r.question,
      normalized_query: normalizeForMatch(r.question),
      intent: payload.intent ?? 'help',
      model: MODEL,
      status,
      latency_ms: Date.now() - startedAt,
      prompt_tokens: usage.input + usage.cacheWrite + usage.cacheRead,
      completion_tokens: usage.output,
      total_tokens: usage.input + usage.cacheWrite + usage.cacheRead + usage.output,
      estimated_cost_usd: Math.round(usage.costUsd * 1e6) / 1e6,
      response_payload: payload,
      ...extra,
    }).select('id').maybeSingle();
    if (error) console.error(`[assistant] request log: ${error.code ?? 'failed'}`);
    return (data?.id as string | undefined) ?? null;
  };

  const ticket = await takeTicket(r.service, r.userId);
  if (!ticket.allowed) {
    const payload = sanitizeAssistantResponse({ answer: limitMessage(ticket.reason, r.lang), facts: [], actions: [], intent: 'help', period: 'month' });
    const id = await log('limited', { ...payload }, { request_payload: { agent: true, limit: ticket.reason } });
    return { ok: true, request_id: id, status: 'limited', ...payload };
  }

  let conversationId: string | null = null;
  try {
    if (!client) throw new Error('ANTHROPIC_API_KEY is not set');
    const conversation = await openConversation(r);
    conversationId = conversation.id;
    const history = conversationId && !conversation.isNew ? await loadHistory(r, conversationId) : [];
    if (conversationId) {
      await r.service.from('ai_messages').insert({ conversation_id: conversationId, user_id: r.userId, role: 'user', content: r.question });
    }

    const data = await loadFinanceData(r);
    const answer = await runAgent(client, data, r.question, history, usage);
    const answered = answer.outcome === 'answered';
    await settleTicket(r.service, ticket.id, MODEL, usage, answered);

    const { actions, facts, recommended } = answer.box.prepared;
    const payload = sanitizeAssistantResponse({
      answer: answered ? answer.text : REFUSED[r.lang],
      facts,
      actions,
      followUps: [],
      recommendedActions: recommended,
      intent: intentOf(answer),
      period: 'month',
    });

    let messageId: string | null = null;
    if (conversationId) {
      const { data: saved } = await r.service.from('ai_messages').insert({
        conversation_id: conversationId,
        user_id: r.userId,
        role: 'assistant',
        content: payload.answer,
        intent: payload.intent,
        period: payload.period,
        actions: payload.actions,
        follow_ups: payload.followUps,
        metadata: {
          facts: payload.facts,
          ...(payload.recommendedActions ? { recommendedActions: payload.recommendedActions } : {}),
        },
      }).select('id').single();
      messageId = saved?.id ?? null;
    }

    const requestId = await log(answered ? 'success' : 'fallback', { ...payload }, {
      request_payload: {
        agent: true,
        effort: EFFORT,
        conversation_id: conversationId,
        steps: answer.steps,
        tools: answer.box.calls,
        corrected: answer.corrected,
        ...(answer.ungrounded.length > 0 ? { ungrounded: answer.ungrounded } : {}),
      },
    });
    return {
      ok: true,
      request_id: requestId,
      conversation_id: conversationId,
      message_id: messageId,
      status: answered ? 'success' : 'fallback',
      ...payload,
      // The iOS client reads snake_case.
      ...(payload.recommendedActions ? { recommended_actions: payload.recommendedActions } : {}),
    };
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error(`[assistant] failed: ${message}`);
    await settleTicket(r.service, ticket.id, MODEL, usage, false);
    const payload = sanitizeAssistantResponse({ answer: FAILED[r.lang], facts: [], actions: [], intent: 'help', period: 'month' });
    await log('error', { ...payload }, {
      error_code: 'assistant_failed',
      error_message: message.slice(0, 500),
      request_payload: { agent: true, conversation_id: conversationId },
    }).catch(() => null);
    return { ok: true, request_id: null, conversation_id: conversationId, message_id: null, status: 'fallback', ...payload };
  }
}
