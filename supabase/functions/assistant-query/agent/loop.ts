// One question → one answer: the model calls tools until it can answer.
import type Anthropic from 'npm:@anthropic-ai/sdk@1.18.0';
import { strayLetters, ungrounded, withoutStrayLetters } from './grounding.ts';
import { addUsage, EFFORT, MODEL, type ModelClient, noUsage, type Usage } from './model.ts';
import { correction, RULES, situation } from './prompt.ts';
import { ToolBox, TOOLS } from './tools.ts';
import type { FinanceData } from './types.ts';

const MAX_STEPS = 8;
const DEADLINE_MS = 45_000;
const CALL_TIMEOUT_MS = 20_000;
/** Thinking counts towards it; the answer itself is a few hundred tokens. */
const MAX_TOKENS = 4096;
const HISTORY_MESSAGES = 12;
const HISTORY_CHARS = 1500;

export interface Turn {
  role: 'user' | 'assistant';
  content: string;
}

export interface AgentAnswer {
  outcome: 'answered' | 'refused';
  text: string;
  box: ToolBox;
  steps: number;
  /** Amounts no tool gave, after the one chance to correct them. */
  ungrounded: string[];
  corrected: boolean;
}

export function historyMessages(history: Turn[]): Anthropic.MessageParam[] {
  const turns = history
    .filter((t) => t.content.trim())
    .slice(-HISTORY_MESSAGES)
    .map((t) => ({ role: t.role, content: t.content.slice(0, HISTORY_CHARS) }));
  // The conversation sent to the model starts with the user.
  while (turns.length > 0 && turns[0].role !== 'user') turns.shift();
  return turns;
}

/**
 * Runs the conversation. `usage` is filled as money is spent, so the caller
 * knows the cost even when this throws.
 */
export async function runAgent(
  client: ModelClient,
  data: FinanceData,
  question: string,
  history: Turn[],
  usage: Usage = noUsage(),
  now: () => number = Date.now,
): Promise<AgentAnswer> {
  const started = now();
  const box = new ToolBox(data);
  const about = situation(data);
  const messages: Anthropic.MessageParam[] = [...historyMessages(history), { role: 'user', content: question }];
  const sources = [question, about, ...history.filter((t) => t.role === 'user').map((t) => t.content)];
  let corrected = false;
  let nudged = false;

  for (let step = 1; step <= MAX_STEPS; step++) {
    const left = DEADLINE_MS - (now() - started);
    if (left < 1000) throw new Error('assistant deadline exceeded');
    const response = await client.create({
      model: MODEL,
      max_tokens: MAX_TOKENS,
      output_config: { effort: EFFORT },
      system: [
        { type: 'text', text: RULES, cache_control: { type: 'ephemeral' } },
        { type: 'text', text: about },
      ],
      cache_control: { type: 'ephemeral' },
      tools: TOOLS,
      // Out of steps: answer with what there is.
      ...(step === MAX_STEPS ? { tool_choice: { type: 'none' as const } } : {}),
      messages,
    }, { timeout: Math.min(CALL_TIMEOUT_MS, left) });
    addUsage(usage, MODEL, response.usage);

    if (response.stop_reason === 'refusal') {
      return { outcome: 'refused', text: '', box, steps: step, ungrounded: [], corrected };
    }
    // Append-only: thinking blocks are valid only with everything before them.
    messages.push({ role: 'assistant', content: response.content });

    const calls = response.content.filter((b): b is Anthropic.ToolUseBlock => b.type === 'tool_use');
    if (calls.length > 0 && response.stop_reason === 'tool_use') {
      const results: Anthropic.ToolResultBlockParam[] = calls.map((call) => {
        const r = box.run(call.name, call.input);
        sources.push(r.text);
        return { type: 'tool_result', tool_use_id: call.id, content: r.text, ...(r.isError ? { is_error: true } : {}) };
      });
      messages.push({ role: 'user', content: results });
      continue;
    }
    if (response.stop_reason === 'max_tokens') throw new Error('assistant answer was cut off');

    const text = response.content
      .filter((b): b is Anthropic.TextBlock => b.type === 'text')
      .map((b) => b.text)
      .join('\n')
      .trim();
    if (!text) {
      if (nudged || step === MAX_STEPS) throw new Error('assistant returned no text');
      nudged = true;
      messages.push({ role: 'user', content: 'Write the answer for the user.' });
      continue;
    }
    const missing = ungrounded(text, sources);
    const stray = strayLetters(text, sources);
    if ((missing.length > 0 || stray.length > 0) && !corrected && step < MAX_STEPS) {
      corrected = true;
      messages.push({ role: 'user', content: correction(missing, stray) });
      continue;
    }
    return { outcome: 'answered', text: withoutStrayLetters(text, sources), box, steps: step, ungrounded: missing, corrected };
  }
  throw new Error('assistant ran out of steps');
}
