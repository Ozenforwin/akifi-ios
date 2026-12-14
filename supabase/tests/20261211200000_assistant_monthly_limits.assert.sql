-- Assertions for 20261211200000_assistant_monthly_limits.sql (dry run,
-- rolled back). SAFETY: writes test rows — runs only inside BEGIN … ROLLBACK
-- with akifi.dry_run=on.
do $$
begin
    if coalesce(current_setting('akifi.dry_run', true), '') <> 'on' then
        raise exception 'Assertion file: run only via the dry-run helper with akifi.dry_run=on (BEGIN … ROLLBACK).';
    end if;
end $$;

do $$
declare
    v_a uuid;
    v_b uuid;
    r   jsonb;
    v_id bigint;
begin
    select id into v_a from auth.users order by created_at, id limit 1;
    select id into v_b from auth.users where id <> v_a order by created_at, id limit 1;
    if v_a is null or v_b is null then
        raise exception 'ASSERT FAILED: fixture missing (two users)';
    end if;
    delete from ai_usage;

    -- Two questions allowed, the third is not; the other person is free.
    r := ai_usage_take(v_a, 2, 1, 0.03);
    if not (r->>'allowed')::boolean then raise exception 'ASSERT FAILED: first question refused: %', r; end if;
    v_id := (r->>'id')::bigint;
    r := ai_usage_take(v_a, 2, 1, 0.03);
    if not (r->>'allowed')::boolean then raise exception 'ASSERT FAILED: second question refused: %', r; end if;
    r := ai_usage_take(v_a, 2, 1, 0.03);
    if (r->>'allowed')::boolean or r->>'reason' <> 'user' then raise exception 'ASSERT FAILED: third question: %', r; end if;
    r := ai_usage_take(v_b, 2, 1, 0.03);
    if not (r->>'allowed')::boolean then raise exception 'ASSERT FAILED: other person refused: %', r; end if;

    -- A question without an answer is given back; its cost stays.
    perform ai_usage_settle(v_id, 0.004, 'm', 10, 5, false);
    r := ai_usage_take(v_a, 2, 1, 0.03);
    if not (r->>'allowed')::boolean then raise exception 'ASSERT FAILED: given-back question refused: %', r; end if;
    if (select cost_usd from ai_usage where id = v_id) <> 0.004 then raise exception 'ASSERT FAILED: cost not recorded'; end if;

    -- Settling twice changes nothing.
    perform ai_usage_settle(v_id, 9, 'm', 10, 5, true);
    if (select cost_usd from ai_usage where id = v_id) <> 0.004 then raise exception 'ASSERT FAILED: settled twice'; end if;

    -- The app's cap counts reserves and stops everyone.
    r := ai_usage_take(v_b, 100, 0.1, 0.03);
    if (r->>'allowed')::boolean or r->>'reason' <> 'app' then raise exception 'ASSERT FAILED: cap not enforced: %', r; end if;

    -- Last month's money and questions do not count.
    update ai_usage set at = now() - interval '40 days';
    r := ai_usage_take(v_a, 1, 0.05, 0.03);
    if not (r->>'allowed')::boolean then raise exception 'ASSERT FAILED: new month still blocked: %', r; end if;

    -- Nobody but the service role.
    if has_function_privilege('authenticated', 'public.ai_usage_take(uuid,integer,numeric,numeric)', 'execute')
       or has_function_privilege('anon', 'public.ai_usage_settle(bigint,numeric,text,integer,integer,boolean)', 'execute')
       or has_table_privilege('authenticated', 'public.ai_usage', 'select') then
        raise exception 'ASSERT FAILED: clients have access';
    end if;
end $$;
