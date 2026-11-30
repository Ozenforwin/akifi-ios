-- Assertions for 20261129200000_popular_subscription_services.sql (dry run,
-- rolled back). Fixtures inside the transaction: subscriptions with a
-- unique test name for 4, then 5, existing users. No prod id is hard-coded
-- and no real row is changed.
-- SAFETY: writes test rows — runs only inside BEGIN … ROLLBACK with
-- akifi.dry_run=on.
do $$
begin
    if coalesce(current_setting('akifi.dry_run', true), '') <> 'on' then
        raise exception 'Assertion file: run only via the dry-run helper with akifi.dry_run=on (BEGIN … ROLLBACK).';
    end if;
end $$;

do $$
declare
    v_users uuid[];
    v_name text := 'Akifi Popularity Probe ' || substr(gen_random_uuid()::text, 1, 8);
    v_count integer;
    v_users_count integer;
    v_def boolean;
    v_cfg text[];
begin
    -- The function's shape and grants.
    select p.prosecdef, p.proconfig into v_def, v_cfg
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'popular_subscription_services';
    if v_def is distinct from true then
        raise exception 'ASSERT FAILED: popular_subscription_services must be SECURITY DEFINER';
    end if;
    if v_cfg is null or not ('search_path=public' = any(v_cfg)) then
        raise exception 'ASSERT FAILED: search_path must be pinned to public (got %)', v_cfg;
    end if;
    if has_function_privilege('anon', 'public.popular_subscription_services(integer)', 'execute') then
        raise exception 'ASSERT FAILED: anon must not execute popular_subscription_services';
    end if;
    if not has_function_privilege('authenticated', 'public.popular_subscription_services(integer)', 'execute') then
        raise exception 'ASSERT FAILED: authenticated must execute popular_subscription_services';
    end if;

    select array_agg(id order by created_at, id) into v_users
      from (select u.id, u.created_at
              from auth.users u join public.profiles p on p.id = u.id
             order by u.created_at, u.id
             limit 6) s;
    if coalesce(array_length(v_users, 1), 0) < 6 then
        raise exception 'ASSERT FAILED: fixture missing (six users with profiles)';
    end if;

    -- Four people (one twice, spelled differently): below the floor, even
    -- when the caller asks for everything.
    insert into public.subscriptions (user_id, service_name, amount, start_date)
    select u, case when i = 1 then upper(v_name) else v_name end, 9.99, current_date
      from unnest(v_users[1:4]) with ordinality as t(u, i);
    insert into public.subscriptions (user_id, service_name, amount, start_date)
    values (v_users[1], v_name || ' +', 9.99, current_date);

    select count(*) into v_count
      from public.popular_subscription_services(30) r
     where lower(regexp_replace(r.name, '[^[:alnum:]]+', '', 'g')) = lower(regexp_replace(v_name, '[^[:alnum:]]+', '', 'g'));
    if v_count <> 0 then
        raise exception 'ASSERT FAILED: a service of 4 users must not be returned (k-anonymity floor 5)';
    end if;

    -- The fifth person: now it is popular, once, counted by people not rows.
    insert into public.subscriptions (user_id, service_name, amount, start_date)
    values (v_users[5], v_name, 9.99, current_date);

    select count(*), max(r.users) into v_count, v_users_count
      from public.popular_subscription_services(30) r
     where lower(regexp_replace(r.name, '[^[:alnum:]]+', '', 'g')) = lower(regexp_replace(v_name, '[^[:alnum:]]+', '', 'g'));
    if v_count <> 1 then
        raise exception 'ASSERT FAILED: a service of 5 users must be returned once (got % rows)', v_count;
    end if;
    if v_users_count <> 5 then
        raise exception 'ASSERT FAILED: users must count distinct people, expected 5, got %', v_users_count;
    end if;

    -- The limit is clamped to 1…30.
    select count(*) into v_count from public.popular_subscription_services(1000);
    if v_count > 30 then
        raise exception 'ASSERT FAILED: the limit must be clamped to 30 (got %)', v_count;
    end if;
    select count(*) into v_count from public.popular_subscription_services(0);
    if v_count > 1 then
        raise exception 'ASSERT FAILED: a zero limit must return at most one row (got %)', v_count;
    end if;

    raise notice 'popular_subscription_services: all assertions passed';
end $$;
