import { assert, assertEquals } from 'jsr:@std/assert@1';
import { fixture } from '../assistant-query/agent/fixture.ts';
import type { FinanceData } from '../assistant-query/agent/types.ts';
import { callerOf } from './auth.ts';
import { contextOf, serve } from './server.ts';

const ISS = 'https://x.supabase.co/auth/v1';
const NOW = 1_800_000_000;
const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
const claims = { role: 'mcp_client', iss: ISS, exp: NOW + 60, client_id: id(1), mcp_user: id(2), session_id: id(3), sub: id(4) };

Deno.test('a connector token names its user', () => {
  assertEquals(callerOf(claims, ISS, NOW), { userId: id(2), sessionId: id(3) });
});

Deno.test('every other token is refused', () => {
  const bad: Record<string, unknown>[] = [
    { role: 'authenticated' }, // an app session, or the hook is off
    { role: 'service_role' },
    { client_id: undefined },
    { mcp_user: undefined },
    { mcp_user: 'x' },
    { session_id: undefined },
    { sub: id(2) }, // still a full user token
    { exp: NOW },
    { exp: undefined },
    { iss: 'https://evil.example/auth/v1' },
  ];
  for (const b of bad) assertEquals(callerOf({ ...claims, ...b }, ISS, NOW), null, JSON.stringify(b));
});

async function rpc(method: string, params: unknown, data: FinanceData = fixture(), allow = true, load?: () => Promise<FinanceData>) {
  const res = await serve(
    new Request('https://api.example.com/functions/v1/mcp', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream', 'MCP-Protocol-Version': '2025-06-18' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    }),
    { load: load ?? (() => Promise.resolve(data)), allow: () => Promise.resolve(allow) },
  );
  const body = await res.text();
  const line = body.split('\n').find((l) => l.startsWith('data: {'));
  return JSON.parse(line ? line.slice(6) : body);
}

Deno.test('offers reading tools only', async () => {
  const { result } = await rpc('tools/list', {});
  const names = result.tools.map((t: { name: string }) => t.name).sort();
  assertEquals(names, ['calculate', 'context', 'find_operations', 'month_forecast', 'overview', 'report', 'savings_math', 'unusual_spending']);
  for (const t of result.tools) {
    assertEquals(t.annotations.readOnlyHint, true);
    assert(!JSON.stringify(t).includes('"ref"') && !t.description.includes('ref'), t.name);
  }
  assertEquals((await rpc('tools/call', { name: 'prepare_action', arguments: { action: 'add_operation' } })).result?.isError ?? true, true);
});

Deno.test('initialize and a report', async () => {
  const init = await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } });
  assertEquals(init.result.serverInfo.name, 'akifi');
  assert(init.result.instructions.includes('context'));
  const r = await rpc('tools/call', { name: 'report', arguments: { type: 'expense', group_by: 'category' } });
  assert(!r.result.isError, JSON.stringify(r));
  assert(JSON.parse(r.result.content[0].text));
});

Deno.test('operations come without refs', async () => {
  const r = await rpc('tools/call', { name: 'find_operations', arguments: { limit: 3 } });
  const out = JSON.parse(r.result.content[0].text);
  assert(out.operations.length > 0);
  assert(out.operations.every((o: Record<string, unknown>) => !('ref' in o) && o.amount));
});

Deno.test('limits and failures are explained without details', async () => {
  const limited = await rpc('tools/call', { name: 'context', arguments: {} }, fixture(), false);
  assertEquals(limited.result.isError, true);
  const failed = await rpc('tools/call', { name: 'context', arguments: {} }, fixture(), true, () => Promise.reject(new Error('secret row 42')));
  assertEquals(failed.result.isError, true);
  assert(!JSON.stringify(failed).includes('secret'));
});

Deno.test('someone whose finances are only on the phone is told so', () => {
  const data = { ...fixture(), accounts: [], transactions: [] };
  assert(contextOf(data).includes('only on their iPhone'));
  assert(!contextOf(fixture()).includes('only on their iPhone'));
});
