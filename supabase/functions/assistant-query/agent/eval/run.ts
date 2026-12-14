// Asks the assistant every question of questions.ts and grades the answers.
//
//   deno run -A eval/run.ts [--only=id,id] [--repeat=2] [--effort=low] [--out=file.json]
//
// With ANTHROPIC_API_KEY it runs the real loop (loop.ts). Without one it
// drives the same model, prompt and tools through the `claude` command line:
// good for the wording and the tools, but the loop itself is not exercised.
import { type Case, CASES } from './questions.ts';
import { fixture } from '../fixture.ts';
import { numbersIn, strayLetters, ungrounded } from '../grounding.ts';
import { runAgent } from '../loop.ts';
import { anthropicClient, MODEL, noUsage } from '../model.ts';
import { nothingPrepared, type Prepared } from '../actions.ts';
import { correction, RULES, situation } from '../prompt.ts';

const flag = (name: string) => Deno.args.find((a) => a.startsWith(`--${name}=`))?.split('=')[1];
const only = flag('only')?.split(',');
const repeat = Number(flag('repeat') ?? 1);
const effort = flag('effort') ?? 'medium';
const here = new URL('.', import.meta.url).pathname;
const client = anthropicClient();

interface Run {
  answer: string;
  tools: Array<{ name: string; input: unknown; ok: boolean }>;
  results: string[];
  prepared: Prepared;
  cost: number;
  ms: number;
  corrected?: boolean;
}

async function viaApi(c: Case): Promise<Run> {
  const usage = noUsage();
  const started = Date.now();
  const a = await runAgent(client!, dataOf(c), c.q, c.history ?? [], usage);
  return { answer: a.text, tools: a.box.calls, results: [], prepared: a.box.prepared, cost: usage.costUsd, ms: Date.now() - started, corrected: a.corrected };
}

/** One turn through the `claude` command line. */
async function cliTurn(c: Case, prompt: string): Promise<Run> {
  const log = await Deno.makeTempFile({ prefix: 'akifi-eval-' });
  const started = Date.now();
  const config = {
    mcpServers: { akifi: { command: Deno.execPath(), args: ['run', '-A', `${here}mcp.ts`, c.id, log] } },
  };
  const { CLAUDECODE: _a, CLAUDE_CODE_ENTRYPOINT: _b, ...env } = Deno.env.toObject();
  const out = await new Deno.Command('claude', {
    args: ['-p', '--model', MODEL, '--effort', effort, '--system-prompt', `${RULES}\n\n# Situation\n${situation(dataOf(c))}`,
      '--tools', '', '--strict-mcp-config', '--mcp-config', JSON.stringify(config), '--allowedTools', 'mcp__akifi',
      '--setting-sources', '', '--disable-slash-commands', '--no-session-persistence', '--output-format', 'json', prompt],
    stdin: 'null', clearEnv: true, env, cwd: Deno.makeTempDirSync(),
  }).output();
  const raw = new TextDecoder().decode(out.stdout);
  let result: { result?: string; total_cost_usd?: number };
  try {
    result = JSON.parse(raw);
  } catch {
    throw new Error(`claude: ${raw.slice(0, 200)} ${new TextDecoder().decode(out.stderr).slice(0, 200)}`);
  }
  const logged = await Deno.readTextFile(log).then((t) => (t ? JSON.parse(t) : null)).catch(() => null);
  await Deno.remove(log).catch(() => {});
  return {
    answer: (result.result ?? '').trim(),
    tools: logged?.calls ?? [],
    results: logged?.results ?? [],
    prepared: logged?.prepared ?? nothingPrepared(),
    cost: result.total_cost_usd ?? 0,
    ms: Date.now() - started,
  };
}

const dataOf = (c: Case) => c.data ?? fixture();

/** What the answer may take numbers from, besides the tools. */
const given = (c: Case) => [c.q, situation(dataOf(c)), ...(c.history ?? []).filter((t) => t.role === 'user').map((t) => t.content)];

async function viaCli(c: Case): Promise<Run> {
  const talk = (c.history ?? []).map((t) => `${t.role === 'user' ? 'User' : 'You'}: ${t.content}`).join('\n');
  const r = await cliTurn(c, talk ? `The conversation so far:\n${talk}\n\nThe user now writes: ${c.q}` : c.q);
  // The same second chance loop.ts gives.
  const sources = [...given(c), ...r.results];
  const missing = ungrounded(r.answer, sources);
  const stray = strayLetters(r.answer, sources);
  if (missing.length === 0 && stray.length === 0) return r;
  const again = await cliTurn(c, `The conversation so far:\n${talk}\nUser: ${c.q}\nTool results: ${r.results.join('\n')}\nYou: ${r.answer}\n\n${correction(missing, stray)}`);
  return {
    answer: again.answer, tools: [...r.tools, ...again.tools], results: [...r.results, ...again.results],
    prepared: again.prepared.actions.length > 0 ? again.prepared : r.prepared, cost: r.cost + again.cost, ms: r.ms + again.ms, corrected: true,
  };
}

const PRAISE = /отличн|молодец|хороший результат|так держать|поздравля|great job|well done/i;
const ADVICE = /совет[:уе ]|рекоменду|попробуйте|стоит (разбить|отслеж)|обратите внимание/i;

export function grade(c: Case, r: Run): string[] {
  const bad: string[] = [];
  const a = r.answer;
  if (!a) return ['no answer'];
  const numbers = numbersIn(a);
  // «16 тыс.» is not checked here: the answer must carry the exact sum.
  for (const n of c.numbers ?? []) {
    const any = Array.isArray(n) ? n : [n];
    if (!any.some((x) => numbers.some((v) => Math.abs(v - x) <= 1))) bad.push(`no ${any.map((x) => Math.round(x)).join(' / ')}`);
  }
  for (const re of c.says ?? []) if (!re.test(a)) bad.push(`does not say ${re}`);
  for (const re of c.never ?? []) if (re.test(a.replace(/[  ]/g, ' '))) bad.push(`says ${re}`);
  const action = r.prepared.actions[0];
  if (c.action === null && action) bad.push(`unwanted ${action.type}`);
  if (c.action) {
    if (action?.type !== c.action.type) bad.push(`button ${action?.type ?? 'none'}, wanted ${c.action.type}`);
    else {
      for (const [k, v] of Object.entries(c.action.payload ?? {})) {
        if (action.payload?.[k] !== v) bad.push(`button ${k} = ${JSON.stringify(action.payload?.[k])}, wanted ${JSON.stringify(v)}`);
      }
    }
  }
  if (!c.action && c.action !== null && !c.check && action) bad.push(`unwanted ${action.type}`);
  const extra = c.check?.(r.prepared, a);
  if (extra) bad.push(extra);

  // The style every answer keeps.
  if (/\p{Extended_Pictographic}/u.test(a)) bad.push('emoji');
  if (/\d{4}-\d{2}-\d{2}/.test(a)) bad.push('a raw date');
  if (PRAISE.test(a)) bad.push('praise');
  if (!c.advice && ADVICE.test(a)) bad.push('unasked advice');
  if (!c.advice && a.length > 700) bad.push(`long (${a.length})`);
  if (!c.advice && /\?\s*$/.test(a)) bad.push('ends with a question');
  if (/\b(report|find_operations|prepare_action|overview|op\d+)\b/.test(a)) bad.push('mentions tools');
  const made = client ? [] : ungrounded(a, [...given(c), ...r.results]);
  if (made.length > 0) bad.push(`invented ${made.join(', ')}`);
  return bad;
}

const cases = CASES.filter((c) => !only || only.includes(c.id)).flatMap((c) => Array.from({ length: repeat }, () => c));
const rows: Array<{ id: string; q: string; bad: string[] } & Partial<Run>> = [];
let next = 0;
async function worker() {
  while (next < cases.length) {
    const c = cases[next++];
    try {
      const r = await (client ? viaApi(c) : viaCli(c));
      rows.push({ id: c.id, q: c.q, bad: grade(c, r), ...r });
    } catch (e) {
      rows.push({ id: c.id, q: c.q, bad: [`error: ${(e as Error).message}`] });
    }
  }
}
await Promise.all(Array.from({ length: 5 }, worker));

const failed = rows.filter((r) => r.bad.length > 0);
for (const r of failed) {
  console.log(`\n✗ ${r.id}: ${r.q}\n  ${r.bad.join('; ')}\n  → ${r.answer ?? ''}\n  ${(r.tools ?? []).map((t) => `${t.ok ? '' : '!'}${t.name} ${JSON.stringify(t.input)}`).join('\n  ')}`);
}
const cost = rows.reduce((a, r) => a + (r.cost ?? 0), 0);
const times = rows.map((r) => r.ms ?? 0).sort((a, b) => a - b);
console.log(`\n${rows.length - failed.length} of ${rows.length} right · $${(cost / rows.length).toFixed(4)} and ${(times[Math.floor(times.length / 2)] / 1000).toFixed(1)} s a question, ${rows.filter((r) => r.corrected).length} corrected (${client ? 'API' : 'claude CLI'}, ${MODEL}, ${effort})`);
const out = flag('out');
if (out) await Deno.writeTextFile(out, JSON.stringify(rows, null, 1));
