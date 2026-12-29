// Akifi for Claude, ChatGPT, Cursor and other MCP clients — read only.
//
// verify_jwt = false: clients must reach the metadata without a token, and
// the token is checked here (auth.ts).
import '@supabase/functions-js/edge-runtime.d.ts';
import { createClient } from 'npm:@supabase/supabase-js@2.95.3';
import { getRubRates, toUsdPivot } from '../_shared/fx.ts';
import { localDate, resolveTimeZone } from '../_shared/timezone.ts';
import { fxRatesMap } from '../_shared/transaction-math.ts';
import { loadFinanceData } from '../assistant-query/agent/load.ts';
import type { FinanceData } from '../assistant-query/agent/types.ts';
import type { Jwk } from '../assistant-query/jwt.ts';
import type { SupabaseClient } from '../assistant-query/types.ts';
import { authenticate, type Caller } from './auth.ts';
import { serve } from './server.ts';

const SUPABASE_URL = (Deno.env.get('SUPABASE_URL') ?? '').replace(/\/$/, '');
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
/** The address people paste into their client. Set it to our own domain. */
const PUBLIC_URL = (Deno.env.get('MCP_PUBLIC_URL') || `${SUPABASE_URL}/functions/v1/mcp`).replace(/\/$/, '');
/** Must equal `issuer` in the Auth server's metadata, or clients stop there. */
const ISSUER = Deno.env.get('MCP_AUTH_ISSUER') || `${SUPABASE_URL}/auth/v1`;
const METADATA_PATH = '/oauth-protected-resource';
const PER_MINUTE = 30;
const PER_DAY = 500;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, content-type, accept, mcp-protocol-version, mcp-session-id, mcp-method, mcp-name, last-event-id',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Expose-Headers': 'www-authenticate, mcp-session-id',
};

const service = createClient(SUPABASE_URL, SERVICE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
}) as unknown as SupabaseClient;

let jwks: { keys: Jwk[]; at: number } | null = null;
async function loadJwks(): Promise<Jwk[]> {
  if (jwks && Date.now() - jwks.at < 10 * 60_000) return jwks.keys;
  const res = await fetch(`${SUPABASE_URL}/auth/v1/.well-known/jwks.json`, { signal: AbortSignal.timeout(5000) });
  if (!res.ok) throw new Error('jwks');
  const keys = ((await res.json())?.keys ?? []) as Jwk[];
  jwks = { keys, at: Date.now() };
  return keys;
}

/** Disconnecting in Akifi deletes the session: access ends at once, not when the token expires. */
async function stillConnected(caller: Caller): Promise<boolean> {
  // bounded-fetch: the RPC returns one boolean
  const { data, error } = await service.rpc('auth_session_is_active', { p_session_id: caller.sessionId });
  if (error) throw new Error('session check');
  return data === true;
}

async function takeQuota(userId: string): Promise<boolean> {
  // bounded-fetch: the RPC returns one boolean
  const { data, error } = await service.rpc('mcp_quota_take', { p_user_id: userId, p_per_minute: PER_MINUTE, p_per_day: PER_DAY });
  if (error) throw new Error('quota');
  return data === true;
}

async function load(userId: string): Promise<FinanceData> {
  const [timeZone, rates, profile] = await Promise.all([
    resolveTimeZone(service, userId),
    getRubRates(),
    service.from('profiles').select('default_currency').eq('id', userId).maybeSingle(),
  ]);
  if (profile.error) throw new Error('profile');
  const currency = String((profile.data as { default_currency?: string } | null)?.default_currency ?? '').trim().toUpperCase();
  return loadFinanceData({
    // Every query of the loader filters by this verified user id.
    db: service,
    service,
    userId,
    timeZone,
    today: localDate(new Date(), timeZone),
    currency: /^[A-Z]{3}$/.test(currency) ? currency : 'RUB',
    lang: 'ru',
    rates: fxRatesMap(toUsdPivot(rates.rates)),
  });
}

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json', ...headers } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
  if (req.method === 'GET' && new URL(req.url).pathname.endsWith(METADATA_PATH)) {
    return json({
      resource: PUBLIC_URL,
      resource_name: 'Akifi',
      authorization_servers: [ISSUER],
      bearer_methods_supported: ['header'],
      scopes_supported: ['email'],
    }, 200, { 'Cache-Control': 'public, max-age=300' });
  }
  try {
    const caller = await authenticate(req, { jwks: loadJwks }, ISSUER);
    if (!caller || !await stillConnected(caller)) {
      return json({ error: 'invalid_token' }, 401, {
        'WWW-Authenticate': `Bearer error="invalid_token", resource_metadata="${PUBLIC_URL}${METADATA_PATH}"`,
      });
    }
    const res = await serve(req, { load: () => load(caller.userId), allow: () => takeQuota(caller.userId) });
    const headers = new Headers(res.headers);
    for (const [k, v] of Object.entries(CORS)) headers.set(k, v);
    headers.set('Cache-Control', 'no-store');
    return new Response(res.body, { status: res.status, headers });
  } catch (e) {
    console.error(`[mcp] request failed: ${(e as Error)?.name ?? 'error'}`);
    return json({ error: 'temporarily_unavailable' }, 503);
  }
});
