-- The MCP connector: people connect Claude, ChatGPT, Cursor… to Akifi and
-- ask about their own money. Supabase Auth is the OAuth server; the edge
-- function `mcp` is the only thing a connector's token opens.
--
-- By default an OAuth token issued by Supabase Auth IS a full user token:
-- it writes through PostgREST, calls every edge function and even changes
-- the account's password (checked on a local stack, gotrue 2.197). The hook
-- below makes connector tokens useless everywhere else:
--   * `role` = mcp_client, which PostgREST and Storage may not assume;
--   * `sub`  = a random id, so Auth and every function that calls
--     auth.getUser() answer "no such user";
--   * the real user is in `mcp_user`, which only the `mcp` function reads.
-- Ordinary sign-ins pass through untouched.
--
-- ENABLE ORDER: this migration → the hook (Auth → Hooks → Customize Access
-- Token) → the OAuth server. Never the OAuth server without the hook. The
-- `mcp` function refuses tokens that did not go through it.

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 'mcp_client') then
        create role mcp_client nologin noinherit;
    end if;
end $$;
comment on role mcp_client is 'Role claim of MCP connector tokens. Has no grants and must never be granted to authenticator.';

create or replace function public.oauth_token_hook(event jsonb)
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
begin
    if coalesce(event ->> 'client_id', event -> 'claims' ->> 'client_id') is null then
        return event;
    end if;
    return jsonb_set(event, '{claims}',
        ((event -> 'claims') - 'user_metadata' - 'app_metadata')
        || jsonb_build_object(
            'role', 'mcp_client',
            'sub', gen_random_uuid(),
            'mcp_user', event ->> 'user_id',
            'email', '',
            'phone', ''
        ));
end $$;
revoke all on function public.oauth_token_hook(jsonb) from public, anon, authenticated;
grant usage on schema public to supabase_auth_admin;
grant execute on function public.oauth_token_hook(jsonb) to supabase_auth_admin;

-- How often a connector may ask. No question, answer or amount is stored.
create table if not exists public.mcp_usage (
    user_id uuid not null references auth.users (id) on delete cascade,
    day date not null,
    calls integer not null default 0,
    minute timestamptz not null default date_trunc('minute', now()),
    minute_calls integer not null default 0,
    primary key (user_id, day)
);
alter table public.mcp_usage enable row level security;
revoke all on public.mcp_usage from anon, authenticated;

create or replace function public.mcp_quota_take(p_user_id uuid, p_per_minute integer, p_per_day integer)
returns boolean
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
    v_minute timestamptz := date_trunc('minute', now());
    v_day date := (now() at time zone 'utc')::date;
    v_taken boolean;
begin
    insert into mcp_usage (user_id, day) values (p_user_id, v_day) on conflict do nothing;
    -- One atomic UPDATE: parallel calls queue on the row.
    update mcp_usage u
       set calls = u.calls + 1,
           minute = v_minute,
           minute_calls = case when u.minute = v_minute then u.minute_calls + 1 else 1 end
     where u.user_id = p_user_id and u.day = v_day
       and u.calls < p_per_day
       and (u.minute <> v_minute or u.minute_calls < p_per_minute)
    returning true into v_taken;
    delete from mcp_usage where user_id = p_user_id and day < v_day - 30;
    return coalesce(v_taken, false);
end $$;
revoke all on function public.mcp_quota_take(uuid, integer, integer) from public, anon, authenticated;
grant execute on function public.mcp_quota_take(uuid, integer, integer) to service_role;
