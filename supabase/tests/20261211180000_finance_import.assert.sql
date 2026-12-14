-- Assertions for 20261211180000_finance_import.sql (dry run, rolled back).
-- No prod id is hard-coded and no real row is changed.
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
    v_user  uuid;
    v_other uuid;
    v_own   uuid := gen_random_uuid();   -- v_user's alone
    v_share uuid := gen_random_uuid();   -- v_user's, shared with v_other
    v_before bigint;
    v_calls  bigint;
    v_days   integer;
begin
    select p.id into v_user from profiles p join auth.users u on u.id = p.id
     order by u.created_at, u.id limit 1;
    select p.id into v_other from profiles p join auth.users u on u.id = p.id
     where p.id <> v_user order by u.created_at, u.id limit 1;
    if v_user is null or v_other is null then
        raise exception 'ASSERT FAILED: fixture missing (two users with profiles)';
    end if;
    insert into accounts (id, user_id, name, icon, color, initial_balance, currency) values
        (v_own,   v_user, 'akifi-test move',  '💳', '#3B82F6', 0, 'rub'),
        (v_share, v_user, 'akifi-test share', '💳', '#3B82F6', 0, 'rub');
    insert into account_members (account_id, user_id, role) values (v_share, v_other, 'viewer')
        on conflict do nothing;

    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

    -- Moving in: silent.
    perform set_config('request.headers', '{"x-akifi-import":"1"}', true);
    select count(*) into v_before from net.http_request_queue;
    insert into transactions (account_id, user_id, type, amount, date) values (v_own, v_user, 'expense', 5, now());
    select count(*) - v_before into v_calls from net.http_request_queue;
    if v_calls <> 0 then raise exception 'ASSERT FAILED: a move made % calls', v_calls; end if;

    -- Somebody else is in the account: the header changes nothing.
    insert into transactions (account_id, user_id, type, amount, date) values (v_share, v_user, 'expense', 5, now());
    select count(*) - v_before into v_calls from net.http_request_queue;
    if v_calls <> 1 then raise exception 'ASSERT FAILED: the header silenced a shared account'; end if;

    -- An ordinary operation; and no request at all (cron, SQL).
    perform set_config('request.headers', '{}', true);
    insert into transactions (account_id, user_id, type, amount, date) values (v_own, v_user, 'expense', 5, now());
    perform set_config('request.headers', '', true);
    insert into transactions (account_id, user_id, type, amount, date) values (v_own, v_user, 'expense', 5, now());
    select count(*) - v_before into v_calls from net.http_request_queue;
    if v_calls <> 3 then raise exception 'ASSERT FAILED: an ordinary operation is silent (%)', v_calls; end if;

    -- Days: own, not from before the account existed, not ahead.
    delete from no_spend_days where user_id = v_user;
    execute 'set local role authenticated';
    select import_no_spend_days(array[
        (now() - interval '1 day')::date, (now() - interval '1 day')::date,
        date '2015-01-01', (now() + interval '30 days')::date
    ]) into v_days;
    if v_days <> 1 then raise exception 'ASSERT FAILED: % days imported', v_days; end if;
    if import_no_spend_days(null) <> 0 then raise exception 'ASSERT FAILED: null days'; end if;
    execute 'reset role';
    if exists (select 1 from no_spend_days where user_id = v_other and created_at = now()) then
        raise exception 'ASSERT FAILED: somebody else''s day';
    end if;
    execute 'set local role anon';
    begin
        perform import_no_spend_days(array[now()::date]);
        raise exception 'ASSERT FAILED: anon may import';
    exception when insufficient_privilege then null;
    end;
    execute 'reset role';
end $$;
