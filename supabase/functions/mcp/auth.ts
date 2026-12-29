// Who is asking. A connector's token is an OAuth token of Supabase Auth
// reshaped by the access-token hook (migration 20261229120000): `sub` is a
// random id and the real user is in `mcp_user`.
import { type JwtKeys, verifyJwtSignature } from '../assistant-query/jwt.ts';

export interface Caller {
  userId: string;
  sessionId: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const isId = (v: unknown): v is string => typeof v === 'string' && UUID.test(v);

/**
 * Pure claims check. Refuses an ordinary user token, and a connector's token
 * that skipped the hook: that one has full access to the account, and
 * accepting it would hide that the hook is off.
 */
export function callerOf(claims: Record<string, unknown>, issuer: string, nowSec: number): Caller | null {
  if (claims.role !== 'mcp_client' || !isId(claims.client_id)) return null;
  if (claims.iss !== issuer) return null;
  if (typeof claims.exp !== 'number' || claims.exp <= nowSec) return null;
  if (!isId(claims.mcp_user) || !isId(claims.session_id) || claims.sub === claims.mcp_user) return null;
  return { userId: claims.mcp_user, sessionId: claims.session_id };
}

export async function authenticate(req: Request, keys: JwtKeys, issuer: string): Promise<Caller | null> {
  const token = /^Bearer\s+(\S+)$/i.exec(req.headers.get('authorization') ?? '')?.[1];
  if (!token) return null;
  const claims = await verifyJwtSignature(token, keys);
  return claims && callerOf(claims, issuer, Math.floor(Date.now() / 1000));
}
