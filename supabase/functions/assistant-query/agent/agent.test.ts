import { assert, assertEquals, assertStringIncludes, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type Anthropic from 'npm:@anthropic-ai/sdk@1.18.0';
import { nothingPrepared, prepareAction } from './actions.ts';
import { addMonths, daysBetween, isDate, monthEnd, monthsBetween, monthsUntil, weekStart } from './dates.ts';
import { calculate, cleanExpression, savingsMath } from './finance-math.ts';
import { fixture, TODAY } from './fixture.ts';
import { numbersIn, strayLetters, ungrounded } from './grounding.ts';
import { agentEnabled, intentOf } from './handler.ts';
import { limitMessage, nextMonthStart } from './limits.ts';
import { type AccountRow, assemble, budgetsFromMetrics, type TxRow } from './load.ts';
import { historyMessages, runAgent } from './loop.ts';
import { costUsd, type ModelClient, noUsage } from './model.ts';
import { matchNames, money } from './money.ts';
import { findOperations, RefBook } from './operations.ts';
import { overview } from './overview.ts';
import { RULES, situation } from './prompt.ts';
import { fullMonths, monthForecast, report, select, ToolError, tracking, unusualSpending } from './report.ts';
import { normalize, ToolBox, TOOLS } from './tools.ts';

// deno-lint-ignore no-explicit-any
type Any = any;
const D = fixture();
const r = (args: Parameters<typeof report>[1]) => report(D, args) as Any;

// ── Dates ────────────────────────────────────────────────────────────────

Deno.test('dates: months, ends of months, weeks', () => {
  assertEquals(addMonths('2026-12', 1), '2027-01');
  assertEquals(addMonths('2026-01', -1), '2025-12');
  assertEquals(monthEnd('2028-02'), '2028-02-29');
  assertEquals(monthsBetween('2026-11', '2027-01'), ['2026-11', '2026-12', '2027-01']);
  assertEquals(daysBetween('2026-12-01', '2026-12-11'), 11);
  assertEquals(weekStart('2026-12-13'), '2026-12-07'); // Sunday belongs to the week before
  assertEquals(monthsUntil('2026-12-11', '2027-03-01'), 3);
  assertEquals(monthsUntil('2026-12-11', '2026-12-20'), 1);
  assert(isDate('2026-02-28') && !isDate('2026-02-30') && !isDate('2026-2-1') && !isDate(null));
});

// ── Where the history begins ─────────────────────────────────────────────

Deno.test('tracking: a stray operation years earlier is not the beginning', () => {
  assertEquals(tracking(D), { since: '2026-02-15', earlier: 1, firstFullMonth: '2026-03' });
  assertEquals(tracking(fixture({ transactions: [] })), null);
});

Deno.test('fullMonths: neither the unfinished month nor the one recorded from the middle', () => {
  assertEquals(fullMonths(D, '2025-12-12', TODAY)[0], '2026-03');
  assertEquals(fullMonths(D, '2025-12-12', TODAY).at(-1), '2026-11');
  assertEquals(fullMonths(D, '2026-06-10', '2026-08-31'), ['2026-07', '2026-08']);
});

// ── Report ───────────────────────────────────────────────────────────────

Deno.test('report: average monthly income over a year counts full months only', () => {
  const out = r({ type: 'income', from: '2025-12-12', to: TODAY });
  // Salary 3 × 180 000 + 6 × 200 000 and $4 200 of freelance at 80.
  assertEquals(out.average_per_month, {
    amount: money((540000 + 1200000 + 4200 * 80) / 9, 'RUB', 'ru'),
    over_full_months: 9, first_month: '2026-03', last_month: '2026-11',
  });
  assertStringIncludes(out.notes.join(' '), 'records begin on 2026-02-15');
});

Deno.test('report: exactly the months asked for', () => {
  const out = r({ type: 'expense', from: '2026-06-01', to: '2026-08-31' });
  const perMonth = 90170; // EVERY_MONTH
  assertEquals(out.total, money(perMonth * 3 + 170000 + 35900, 'RUB', 'ru'));
  assertEquals(out.average_per_month.over_full_months, 3);
});

Deno.test('report: category filter, share and comparison of the same days', () => {
  const out = r({ type: 'expense', from: '2026-12-01', to: TODAY, compare_from: '2026-11-01', compare_to: '2026-11-11', group_by: 'category' });
  const base = 60000 + 4200 + 350 + 650 + 1200 + 2800;
  assertEquals(out.total, money(base + 45500, 'RUB', 'ru'));
  assertEquals(out.compared_with.before, money(base, 'RUB', 'ru'));
  assertEquals(out.compared_with.biggest_changes[0].category, 'Техника');
  assertEquals(out.groups[0].category, 'Жильё');
  assertEquals(out.groups[0].percent, 52.3);
  assert(!out.compared_with.warning);
  assert(r({ from: '2026-12-01', to: TODAY, compare_from: '2026-11-01', compare_to: '2026-11-30' }).compared_with.warning);
});

Deno.test('report: both directions give what is left', () => {
  const out = r({ type: 'both', from: '2026-11-01', to: '2026-11-30' });
  assertEquals(out.income, money(320000, 'RUB', 'ru'));
  assertEquals(out.expense, money(90170 + 95990, 'RUB', 'ru'));
  assertEquals(out.income_minus_expense, money(320000 - 186160, 'RUB', 'ru'));
});

Deno.test('report: months in order, the highest and lowest without the unfinished one', () => {
  const out = r({ type: 'expense', from: '2026-03-01', group_by: 'month' });
  assertEquals(out.groups.map((g: Any) => g.month), monthsBetween('2026-03', '2026-12'));
  assertEquals(out.months_from_highest[0], `2026-06: ${money(260170, 'RUB', 'ru')}`);
  assert(out.months_from_highest.some((x: string) => x.startsWith('2026-12') && x.endsWith('(not over)')));
});

Deno.test('report: an unknown category is an error with the list — never the total of everything', () => {
  const e = assertThrows(() => r({ categories: ['Бензин'] }), ToolError);
  assertStringIncludes(e.message, 'Транспорт');
  assertThrows(() => r({ categories: ['Продукты', 'Бензин'] }), ToolError);
  assertEquals(select(D, { text: ['бензин'] }).rows.length, 0);
});

Deno.test('report: bad dates are refused', () => {
  assertThrows(() => r({ from: '2026-13-01' }), ToolError);
  assertThrows(() => r({ from: '2026-12-05', to: '2026-12-01' }), ToolError);
  assertThrows(() => r({ compare_from: '2026-11-01' }), ToolError);
});

Deno.test('report: text search, person, and amounts', () => {
  assertEquals(select(D, { text: ['байк'], from: '2026-03-01', to: '2026-11-30' }).rows.length, 9);
  assertEquals(new Set(select(D, { people: ['Катя'] }).rows.map((t) => t.person)), new Set(['Катя']));
  assertEquals(select(D, { people: ['me'], min_amount: 80000 }).rows.map((t) => t.note), ['Айфон', 'Билеты в Турцию']);
});

Deno.test('matchNames: exact beats similar; missing names are reported', () => {
  assertEquals(matchNames(['кофе'], ['Кофе', 'Кофейни']), { found: ['Кофе'], missing: [] });
  assertEquals(matchNames(['жилье'], ['Жильё']).found, ['Жильё']);
  assertEquals(matchNames(['ресторан'], ['Рестораны и кафе']).found, ['Рестораны и кафе']);
  assertEquals(matchNames(['x'], ['Кофе']), { found: [], missing: ['x'] });
});

Deno.test('forecast: the rest of the month is what usually comes after this day', () => {
  const out = monthForecast(D) as Any;
  // After day 11 a month has 20 970 of regular spending; November had the
  // iPhone and October the tests, so the median of 3 months is October's.
  assertEquals(out.expected_to_spend_till_month_end, money(20970 + 7400, 'RUB', 'ru'));
  assertEquals(out.spent_so_far, money(69200 + 45500, 'RUB', 'ru'));
  assertEquals(out.subscriptions_due_this_month.map((s: Any) => s.name), ['iCloud']);
});

Deno.test('unusual: grown categories and duplicates', () => {
  const twin = { ...D.transactions[0], id: 'twin' };
  const out = unusualSpending(fixture({ transactions: [twin, ...D.transactions] }), {}) as Any;
  assertEquals(out.possible_duplicates.length, 1);
  assert(out.categories_above_usual.some((c: Any) => c.category === 'Техника'));
  // The rent is paid on the 1st of every month: on the 11th it is not «above the usual».
  assert(!out.categories_above_usual.some((c: Any) => c.category === 'Жильё'));
});

// ── Operations, overview ─────────────────────────────────────────────────

Deno.test('find_operations: the largest, with refs', () => {
  const refs = new RefBook();
  const out = findOperations(D, { type: 'expense', sort: 'largest', limit: 2 }, refs) as Any;
  assertEquals(out.operations.map((o: Any) => o.note), ['Билеты в Турцию', 'Айфон']);
  assertEquals(refs.get(out.operations[1].ref)?.note, 'Айфон');
});

Deno.test('find_operations: transfers are apart from spending', () => {
  const out = findOperations(D, { type: 'transfer', accounts: ['Максим'] }, new RefBook()) as Any;
  assertEquals(out.routes, [{ from: 'Тинькофф', to: 'Максим', total: money(35000, 'RUB', 'ru'), transfers: 1 }]);
});

Deno.test('overview: totals in the display currency', () => {
  const out = overview(D, ['accounts', 'net_worth', 'debts', 'goals', 'budgets', 'subscriptions']) as Any;
  const onAccounts = 214500 + 252000 + 38200 + 7000;
  assertEquals(out.accounts.total, money(onAccounts, 'RUB', 'ru'));
  assertEquals(out.net_worth.total, money(onAccounts + 900000 + 35000 - 250000 - 12000, 'RUB', 'ru'));
  assertEquals(out.debts.owed_to_user.list[0].person, 'Максим');
  assertEquals(out.goals[0].needed_per_month, money(40000, 'RUB', 'ru'));
  assertEquals(out.budgets[1].exceeded_by, money(12000, 'RUB', 'ru'));
  assertEquals(out.subscriptions.total_per_month, money(1200 + 149 + 100, 'RUB', 'ru'));
});

// ── Loading ──────────────────────────────────────────────────────────────

const account = (id: string, o: Partial<AccountRow> = {}): AccountRow => ({
  id, user_id: 'u', name: id, currency: 'RUB', account_type: 'cash', initial_balance: 0, ...o,
});
const tx = (id: string, o: Partial<TxRow>): TxRow => ({
  id, user_id: 'u', account_id: 'a', category_id: null, type: 'expense', date: '2026-12-01T10:00:00', amount: 999, amount_native: 100,
  description: null, merchant_name: null, transfer_group_id: null, ...o,
});

Deno.test('assemble: balances, transfers, debts, loose rows', () => {
  const rates = new Map([['RUB', 80], ['USD', 1]]);
  const out = assemble({
    userId: 'u', currency: 'RUB', lang: 'ru', rates,
    accounts: [account('a', { initial_balance: 1000 }), account('usd', { currency: 'USD' }), account('d', { account_type: 'debt' }),
      account('theirs', { user_id: 'v', account_type: 'debt' })],
    transactions: [
      tx('1', {}),
      tx('2', { account_id: 'usd', type: 'income', amount_native: 50 }),
      tx('3', { transfer_group_id: 'g', amount_native: 300 }),
      tx('4', { transfer_group_id: 'g', amount_native: 300, type: 'income', account_id: 'd' }),
      tx('5', { account_id: null, amount_native: 70 }),
      tx('6', { user_id: 'v', amount_native: 10, date: '2026-12-02T00:00:00' }),
    ],
    categories: [],
    debts: [{ account_id: 'd', counterparty_name: 'Максим', due_date: null, note: null, closed_at: null }],
    names: new Map([['v', 'Катя']]),
  });
  assertEquals(out.accounts.map((a) => [a.id, a.balance, a.balanceBase]), [['a', 590, 590], ['usd', 50, 4000]]);
  assertEquals(out.transactions.map((t) => t.id), ['6', '1', '2', '5']);
  assertEquals(out.transactions[0].person, 'Катя');
  assertEquals(out.transactions[2].base, 4000);
  assertEquals(out.transfers, [{ date: '2026-12-01', from: 'a', to: 'Максим', native: 300, currency: 'RUB', base: 300 }]);
  assertEquals(out.debts.map((d) => [d.person, d.balance]), [['Максим', 300]]);
  assertEquals(out.people, ['Катя']);
});

Deno.test('assemble: only the user’s own and account-scoped categories can be used', () => {
  const c = (id: string, user: string, scope: string | null, acc: string | null) =>
    ({ id, user_id: user, name: id, type: 'expense', is_active: true, scope, account_id: acc });
  const out = assemble({
    userId: 'u', currency: 'RUB', lang: 'ru', rates: new Map(), accounts: [account('a')], transactions: [], debts: [], names: new Map(),
    categories: [c('mine', 'u', null, null), c('partner', 'v', null, null), c('shared', 'v', 'account', 'a'), { ...c('off', 'u', null, null), is_active: false }],
  });
  assertEquals(out.categories.map((x) => x.id), ['mine', 'shared']);
});

Deno.test('budgetsFromMetrics: minor units, a name for a nameless budget', () => {
  const [b] = budgetsFromMetrics({ budgets: [{ budget_id: 'b', name: null, currency: 'RUB', limit: 1000000, effective_limit: 1200000, spent: 300000,
    remaining: 900000, safe_to_spend_daily: 4285, utilization: 25, remaining_days: 21, categories: [] }] }, new Set(['b']), 'ru');
  assertEquals([b.name, b.amount, b.limit, b.spent, b.remaining, b.safePerDay, b.isMine], ['Все расходы', 10000, 12000, 3000, 9000, 42.85, true]);
  assertEquals(budgetsFromMetrics(null, new Set(), 'ru'), []);
});

// ── Arithmetic ───────────────────────────────────────────────────────────

Deno.test('calculate: amounts as models paste them', () => {
  assertEquals(cleanExpression('345 298 ₽ × 12'), '345298  * 12');
  assertEquals((calculate(D, '1 200 000 - 345 298') as Any).result, 854702);
  assertEquals((calculate(D, '269177 * 10%') as Any).result, 26917.7);
  assertEquals((calculate(D, '1,200.50 + 0,5') as Any).result, 1201);
  assertEquals((calculate(D, '-5 + 8') as Any).result, 3);
  assertThrows(() => calculate(D, 'fetch(1)'), ToolError);
  assertThrows(() => calculate(D, ''), ToolError);
});

Deno.test('savings_math', () => {
  assertEquals((savingsMath(D, { kind: 'reach_target', start: 120000, monthly: 40000, target: 600000 }) as Any).months, 12);
  assertEquals((savingsMath(D, { kind: 'reach_target', start: 0, months: 10, target: 100000 }) as Any).needed_per_month, money(10000, 'RUB', 'ru'));
  assertEquals((savingsMath(D, { kind: 'grow', monthly: 10000, months: 6 }) as Any).balance, money(60000, 'RUB', 'ru'));
  assertThrows(() => savingsMath(D, { kind: 'loan', start: 100000 }), ToolError);
});

// ── Actions ──────────────────────────────────────────────────────────────

Deno.test('prepare_action: the payloads assistant-action executes', () => {
  const refs = new RefBook();
  const out = nothingPrepared();
  prepareAction(D, { action: 'add_operation', amount: 350, category: 'кофе', note: 'латте' }, refs, out);
  assertEquals(out.actions, [{
    type: 'create_transaction', label: 'Записать расход',
    payload: { amount: 350, tx_type: 'expense', currency: 'RUB', category_id: 'c2', category_name: 'Кофе', category_hint: 'Кофе', description: 'латте' },
  }]);
  const found = findOperations(D, { text: ['Айфон'] }, refs) as Any;
  prepareAction(D, { action: 'edit_operation', ref: found.operations[0].ref, category: 'Прочее' }, refs, out);
  assertEquals(out.actions.length, 1);
  assertEquals(out.actions[0].payload, { transaction_id: refs.get(found.operations[0].ref)!.id, category_id: 'c12', category_name: 'Прочее' });
  prepareAction(D, { action: 'change_budget', budget: 'Еда', amount: 35000 }, refs, out);
  assertEquals(out.actions[0].payload, { budget_id: 'b1', new_amount: 35000, old_amount: 30000, category_name: 'Еда' });
  prepareAction(D, { action: 'create_budgets', budgets: [{ category: 'Кофе', amount: 1000 }, { category: 'Одежда', amount: 5000 }] }, refs, out);
  assertEquals(out.facts.length, 2);
  assert(out.facts.every((f) => f.includes('→')));
});

Deno.test('prepare_action: refuses what cannot be done', () => {
  const refs = new RefBook();
  const out = nothingPrepared();
  const go = (a: Any) => assertThrows(() => prepareAction(D, a, refs, out), ToolError);
  go({ action: 'add_operation', amount: 350 });
  go({ action: 'add_operation', category: 'Кофе' });
  go({ action: 'add_operation', amount: -5, category: 'Кофе' });
  go({ action: 'delete_operation', ref: 'op99' });
  const hers = findOperations(D, { people: ['Катя'], limit: 1 }, refs) as Any;
  go({ action: 'delete_operation', ref: hers.operations[0].ref });
  const dollars = findOperations(D, { accounts: ['Dollar'], limit: 1 }, refs) as Any;
  go({ action: 'edit_operation', ref: dollars.operations[0].ref, amount: 5 });
  go({ action: 'change_budget', budget: 'Нет такого', amount: 5 });
  assertEquals(out.actions, []);
});

// ── Grounding ────────────────────────────────────────────────────────────

Deno.test('numbersIn: how amounts are written', () => {
  assertEquals(numbersIn('345 298 ₽, $1,234.50 и 1.234,50; 2026 год, 12%'), [345298, 1234.5, 1234.5, 2026, 12]);
});

Deno.test('ungrounded: finds invented amounts, forgives rounding and dates', () => {
  const tool = '{"total":"345 298 ₽","native":"$1,234.56"}';
  assertEquals(ungrounded('В среднем **345 298 ₽** за 9 месяцев 2026 года', [tool]), []);
  assertEquals(ungrounded('Около 345 тыс. ₽ и $1,235', [tool]), []);
  assertEquals(ungrounded('Вы получили 421 000 ₽', [tool]), ['421000']);
  assertEquals(ungrounded('Примерно 1,2 млн', [tool]), ['1,2 млн']);
});

// ── The loop ─────────────────────────────────────────────────────────────

function reply(content: Any[], stop: string): Anthropic.Message {
  return {
    id: 'm', type: 'message', role: 'assistant', model: 'x', content, stop_reason: stop, stop_sequence: null,
    usage: { input_tokens: 1000, output_tokens: 100, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 },
  } as Any;
}
const text = (t: string) => reply([{ type: 'thinking', thinking: '', signature: 's' }, { type: 'text', text: t }], 'end_turn');
const call = (name: string, input: unknown) => reply([{ type: 'tool_use', id: 't1', name, input }], 'tool_use');

function scripted(...replies: Anthropic.Message[]): ModelClient & { bodies: Any[] } {
  const bodies: Any[] = [];
  return {
    bodies,
    create: (body) => {
      bodies.push(structuredClone(body));
      const next = replies.shift();
      return next ? Promise.resolve(next) : Promise.reject(new Error('no more replies'));
    },
  };
}

Deno.test('loop: tool → answer; the conversation only grows', async () => {
  const usage = noUsage();
  const total = money(114700, 'RUB', 'ru');
  const client = scripted(call('report', { from: '2026-12-01', to: TODAY }), text(`Вы потратили ${total}.`));
  const out = await runAgent(client, D, 'Сколько я потратил?', [], usage);
  assertEquals([out.outcome, out.text, out.steps, out.ungrounded], ['answered', `Вы потратили ${total}.`, 2, []]);
  const [first, second] = client.bodies;
  assertEquals(second.messages.slice(0, first.messages.length), first.messages);
  assertEquals(second.messages[2].content[0].type, 'tool_result');
  assertEquals(first.system[0].text, RULES);
  assert(usage.costUsd > 0);
});

Deno.test('loop: an invented amount is sent back once', async () => {
  const client = scripted(text('Вы потратили 999 111 ₽.'), text('Вы ничего не потратили.'));
  const out = await runAgent(client, D, 'Сколько?', []);
  assertEquals([out.text, out.corrected, out.ungrounded], ['Вы ничего не потратили.', true, []]);
  assertStringIncludes(client.bodies[1].messages.at(-1).content, '999111');
  const stubborn = await runAgent(scripted(text('999 111 ₽'), text('999 111 ₽')), D, 'Сколько?', []);
  assertEquals(stubborn.ungrounded, ['999111']);
});

Deno.test('loop: a word in another script is sent back, and removed if it stays', async () => {
  const out = await runAgent(scripted(text('Всего за这 период трат нет.'), text('Всего за 这 период трат нет.')), D, 'Сколько?', []);
  assertEquals([out.text, out.corrected], ['Всего за период трат нет.', true]);
  assertEquals(strayLetters('寿司 за ужин', ['{"note":"寿司"}']), []);
});

Deno.test('loop: refusal, no text, too many steps, deadline', async () => {
  assertEquals((await runAgent(scripted(reply([], 'refusal')), D, '?', [])).outcome, 'refused');
  assertEquals((await runAgent(scripted(reply([], 'end_turn'), text('Ага')), D, '?', [])).text, 'Ага');
  const endless = scripted(...Array.from({ length: 8 }, () => call('month_forecast', {})));
  await runAgent(endless, D, '?', []).then(() => assert(false), () => {});
  assertEquals(endless.bodies.at(-1).tool_choice, { type: 'none' });
  let clock = 0;
  await runAgent(scripted(call('month_forecast', {}), text('x')), D, '?', [], noUsage(), () => (clock += 30_000))
    .then(() => assert(false), (e) => assertStringIncludes(e.message, 'deadline'));
});

Deno.test('loop: history starts with the user and is bounded', () => {
  const turns = Array.from({ length: 30 }, (_, i) => ({ role: i % 2 ? 'user' as const : 'assistant' as const, content: `m${i}` }));
  const out = historyMessages(turns);
  assertEquals(out[0].role, 'user');
  assert(out.length <= 12);
});

Deno.test('normalize: what small models send', () => {
  const tool = TOOLS[0];
  assertEquals(normalize(tool, { group_by: '["month"]', categories: 'Кофе', top: '5', min_amount: '1 000', from: null, text: '["a","b"]', junk: 1 }),
    { group_by: 'month', categories: ['Кофе'], top: 5, min_amount: 1000, text: ['a', 'b'] });
  assertThrows(() => normalize(tool, { group_by: 'colour' }), ToolError);
  assertThrows(() => normalize(tool, { top: 'many' }), ToolError);
});

Deno.test('money: rounded down to nothing has no minus', () => {
  assertEquals(money(-0.2, 'RUB', 'ru'), money(0, 'RUB', 'ru'));
  assert(money(-5, 'RUB', 'ru').startsWith('-'));
});

Deno.test('toolbox: a mistake is explained to the model, not thrown', () => {
  const box = new ToolBox(D);
  assertEquals(box.run('report', { categories: ['нет'] }).isError, true);
  assertEquals(box.run('nope', {}).isError, true);
  assertEquals(box.run('overview', { sections: ['accounts'] }).isError, false);
  assertEquals(box.calls.map((c) => c.ok), [false, false, true]);
});

// ── Prompt, limits, switch ───────────────────────────────────────────────

Deno.test('prompt: the cached part holds nothing about a user or a day', () => {
  assert(!/2026-12-11|Тинькофф|Катя/.test(RULES + JSON.stringify(TOOLS)));
  const s = situation(D);
  for (const part of ['2026-12-11', 'Friday', 'Russian', 'Тинькофф', 'Жильё', 'Катя', 'Еда', 'Подушка']) assertStringIncludes(s, part);
});

Deno.test('cost: Haiku prices, a long prompt, and an unknown model errs high', () => {
  const u = { input: 1e6 / 20, cacheWrite: 0, cacheRead: 0, output: 1e6 / 100 };
  assertEquals(costUsd('claude-haiku-5-5', u), 0.005 + 0.005);
  assertEquals(costUsd('claude-haiku-5-5', { ...u, input: 200_000 }), 0.1 + 0.025);
  assert(costUsd('something-new', u) > costUsd('claude-sonnet-5-5', u));
});

Deno.test('limits: the date they start over', () => {
  assertEquals(nextMonthStart(new Date('2026-12-11T10:00:00Z'), 'ru'), '1 января');
  assertEquals(limitMessage('app', 'en', new Date('2026-12-11T10:00:00Z')).includes('January 1'), true);
});

Deno.test('switch: off by default', () => {
  assertEquals(agentEnabled('u', ''), false);
  assertEquals(agentEnabled('U', ' u , v'), true);
  assertEquals(agentEnabled('x', 'u'), false);
  assertEquals(agentEnabled('x', '*'), true);
});

Deno.test('intentOf: the prepared action decides', () => {
  const box = new ToolBox(D);
  box.run('report', {});
  const answer = { outcome: 'answered' as const, text: '', box, steps: 1, ungrounded: [], corrected: false };
  assertEquals(intentOf(answer), 'spend_summary');
  box.run('prepare_action', { action: 'add_operation', amount: 5, category: 'Кофе' });
  assertEquals(intentOf(answer), 'create_transaction');
});
