// Which model answers, what it costs, and the official client.
import Anthropic from 'npm:@anthropic-ai/sdk@1.18.0';

export const MODEL = Deno.env.get('ASSISTANT_MODEL') || 'claude-haiku-5-5';
export const EFFORT = (Deno.env.get('ASSISTANT_EFFORT') || 'medium') as 'low' | 'medium' | 'high';

/** The only method the loop needs — tests pass a scripted one. */
export interface ModelClient {
  create(
    body: Anthropic.MessageCreateParamsNonStreaming,
    options?: { timeout?: number },
  ): Promise<Anthropic.Message>;
}

export function anthropicClient(): ModelClient | null {
  const apiKey = Deno.env.get('ANTHROPIC_API_KEY');
  if (!apiKey) return null;
  const client = new Anthropic({ apiKey, maxRetries: 1, timeout: 20_000 });
  return { create: (body, options) => client.messages.create(body, options) };
}

export interface Usage {
  input: number;
  cacheWrite: number;
  cacheRead: number;
  output: number;
  costUsd: number;
}

export function noUsage(): Usage {
  return { input: 0, cacheWrite: 0, cacheRead: 0, output: 0, costUsd: 0 };
}

/** USD per million tokens (prices of 2026-12-11). */
interface Rates {
  input: number;
  cacheWrite: number;
  cacheRead: number;
  output: number;
}

const RATES: Record<string, { rates: Rates; long?: { over: number; rates: Rates } }> = {
  'claude-haiku-5-5': {
    rates: { input: 0.1, cacheWrite: 0.125, cacheRead: 0.01, output: 0.5 },
    long: { over: 100_000, rates: { input: 0.5, cacheWrite: 0.625, cacheRead: 0.05, output: 2.5 } },
  },
  'claude-sonnet-5-5': { rates: { input: 2, cacheWrite: 2.5, cacheRead: 0.1, output: 10 } },
  'claude-opus-5-5': { rates: { input: 4, cacheWrite: 5, cacheRead: 0.2, output: 20 } },
};
/** A model this table does not know is counted as the dearest one: the
 *  monthly cap must err towards stopping early. */
const UNKNOWN = RATES['claude-opus-5-5'];

export function costUsd(model: string, u: { input: number; cacheWrite: number; cacheRead: number; output: number }): number {
  const entry = RATES[model] ?? UNKNOWN;
  const prompt = u.input + u.cacheWrite + u.cacheRead;
  const r = entry.long && prompt > entry.long.over ? entry.long.rates : entry.rates;
  return (u.input * r.input + u.cacheWrite * r.cacheWrite + u.cacheRead * r.cacheRead + u.output * r.output) / 1e6;
}

export function addUsage(total: Usage, model: string, u: Anthropic.Usage): void {
  const one = {
    input: u.input_tokens ?? 0,
    cacheWrite: u.cache_creation_input_tokens ?? 0,
    cacheRead: u.cache_read_input_tokens ?? 0,
    output: u.output_tokens ?? 0,
  };
  total.input += one.input;
  total.cacheWrite += one.cacheWrite;
  total.cacheRead += one.cacheRead;
  total.output += one.output;
  total.costUsd += costUsd(model, one);
}
