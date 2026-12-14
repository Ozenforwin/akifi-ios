-- The assistant's money. The app has no paid plan, so every question is paid
-- by its owner: two limits are checked and recorded BEFORE a model is called.
--
--   1. questions per person per calendar month (UTC);
--   2. dollars per calendar month for the whole app.
--
-- ai_usage_take  — under one lock, checks both and reserves a worst-case
--                  price, so parallel questions cannot overshoot together.
-- ai_usage_settle — replaces the reserve with the real cost. If it never
--                  runs (a crash), the reserve stays counted: an error can
--                  only make the assistant stop early, never spend more.
--
-- A question that got no answer is given back to the person (counts = false)
-- but its cost still counts towards the app's cap. Service role only.

create table if not exists public.ai_usage (
    id            bigint generated always as identity primary key,
    -- Deleting an account must not give the money back to the cap.
    user_id       uuid          references auth.users(id) on delete set null,
    at            timestamptz   not null default now(),
    cost_usd      numeric(12,6) not null check (cost_usd >= 0),
    counts        boolean       not null default true,
    settled       boolean       not null default false,
    model         text,
    input_tokens  integer,
    output_tokens integer
);
create index if not exists ai_usage_at_idx on public.ai_usage (at);
create index if not exists ai_usage_user_at_idx on public.ai_usage (user_id, at);
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;

create or replace function public.ai_usage_take(
    p_user_id     uuid,
    p_user_limit  integer,
    p_cap_usd     numeric,
    p_reserve_usd numeric
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
    v_from  timestamptz := date_trunc('month', now() at time zone 'UTC') at time zone 'UTC';
    v_spent numeric;
    v_used  integer;
    v_id    bigint;
begin
    if coalesce(auth.role(), '') in ('authenticated', 'anon') then
        raise exception 'service role only' using errcode = '42501';
    end if;
    if p_user_id is null or p_user_limit is null or p_cap_usd is null
       or p_reserve_usd is null or p_reserve_usd < 0 then
        raise exception 'bad arguments' using errcode = '22023';
    end if;

    perform pg_advisory_xact_lock(hashtextextended('ai_usage', 0));
    select coalesce(sum(cost_usd), 0),
           count(*) filter (where user_id = p_user_id and counts)
      into v_spent, v_used
      from ai_usage
     where at >= v_from;

    if v_used >= p_user_limit then
        return jsonb_build_object('allowed', false, 'reason', 'user', 'used', v_used);
    end if;
    if v_spent + p_reserve_usd > p_cap_usd then
        return jsonb_build_object('allowed', false, 'reason', 'app', 'used', v_used);
    end if;

    insert into ai_usage (user_id, cost_usd) values (p_user_id, p_reserve_usd)
    returning id into v_id;
    return jsonb_build_object('allowed', true, 'id', v_id, 'used', v_used + 1);
end;
$$;

create or replace function public.ai_usage_settle(
    p_id            bigint,
    p_cost_usd      numeric,
    p_model         text,
    p_input_tokens  integer,
    p_output_tokens integer,
    p_counts        boolean
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
    if coalesce(auth.role(), '') in ('authenticated', 'anon') then
        raise exception 'service role only' using errcode = '42501';
    end if;
    update ai_usage
       set cost_usd = greatest(p_cost_usd, 0),
           counts = coalesce(p_counts, true),
           settled = true,
           model = left(p_model, 64),
           input_tokens = p_input_tokens,
           output_tokens = p_output_tokens
     where id = p_id and not settled;
end;
$$;

revoke execute on function public.ai_usage_take(uuid, integer, numeric, numeric) from public, anon, authenticated;
grant  execute on function public.ai_usage_take(uuid, integer, numeric, numeric) to service_role;
revoke execute on function public.ai_usage_settle(bigint, numeric, text, integer, integer, boolean) from public, anon, authenticated;
grant  execute on function public.ai_usage_settle(bigint, numeric, text, integer, integer, boolean) to service_role;
