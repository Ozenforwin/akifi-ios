-- Dry-run assertions for 20261207100000_no_spend_days.sql.
-- Run inside the dry-run transaction after the migration:
--   begin; <migration>; <this file>; rollback;
-- Every check raises 'ASSERT FAILED: …' on failure.

do $$
declare
    v_user uuid;
    v_other uuid;
    v_today date := (now() at time zone 'utc')::date;
    v_count int;
begin
    select id into v_user from auth.users order by created_at limit 1;
    select id into v_other from auth.users where id <> v_user order by created_at limit 1;
    if v_user is null or v_other is null then
        raise exception 'ASSERT FAILED: need two auth users to test RLS';
    end if;

    -- RLS is on.
    if not (select relrowsecurity from pg_class where oid = 'public.no_spend_days'::regclass) then
        raise exception 'ASSERT FAILED: RLS is off on no_spend_days';
    end if;

    -- As the user.
    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    set local role authenticated;

    insert into public.no_spend_days(day) values (v_today);
    insert into public.no_spend_days(day) values (v_today - 2);

    begin
        insert into public.no_spend_days(day) values (v_today - 30);
        raise exception 'ASSERT FAILED: a mark 30 days back was accepted';
    exception when insufficient_privilege then null;
    end;

    begin
        insert into public.no_spend_days(day) values (v_today + 5);
        raise exception 'ASSERT FAILED: a mark 5 days ahead was accepted';
    exception when insufficient_privilege then null;
    end;

    begin
        insert into public.no_spend_days(user_id, day) values (v_other, v_today);
        raise exception 'ASSERT FAILED: a mark for another user was accepted';
    exception when insufficient_privilege then null;
    end;

    select count(*) into v_count from public.no_spend_days;
    if v_count <> 2 then
        raise exception 'ASSERT FAILED: expected 2 own marks, saw %', v_count;
    end if;

    -- Another user sees none of them.
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', v_other, 'role', 'authenticated')::text, true);
    set local role authenticated;
    select count(*) into v_count from public.no_spend_days;
    if v_count <> 0 then
        raise exception 'ASSERT FAILED: another user sees % marks', v_count;
    end if;
    delete from public.no_spend_days;  -- RLS: deletes nothing of the user's

    reset role;
    select count(*) into v_count from public.no_spend_days where user_id = v_user;
    if v_count <> 2 then
        raise exception 'ASSERT FAILED: another user deleted marks (left %)', v_count;
    end if;

    raise notice 'no_spend_days assertions passed';
end $$;
