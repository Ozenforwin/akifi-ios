-- Assertions for 20261211120000_account_sort_order.sql (dry run, rolled
-- back). Fixture: the first two users with profiles and new accounts of
-- theirs. No prod id is hard-coded and no real row is changed.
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
    v_a uuid := gen_random_uuid();   -- v_user's
    v_b uuid := gen_random_uuid();   -- v_user's, shared with v_other
    v_c uuid := gen_random_uuid();   -- v_other's only
    v_ok boolean;
begin
    select p.id into v_user from profiles p join auth.users u on u.id = p.id
     order by u.created_at, u.id limit 1;
    select p.id into v_other from profiles p join auth.users u on u.id = p.id
     where p.id <> v_user order by u.created_at, u.id limit 1;
    if v_user is null or v_other is null then
        raise exception 'ASSERT FAILED: fixture missing (two users with profiles)';
    end if;

    insert into accounts (id, user_id, name, icon, color, initial_balance, currency) values
        (v_a, v_user,  'akifi-test order a', '💳', '#3B82F6', 0, 'rub'),
        (v_b, v_user,  'akifi-test order b', '💳', '#3B82F6', 0, 'rub'),
        (v_c, v_other, 'akifi-test order c', '💳', '#3B82F6', 0, 'rub');
    -- on_account_created wrote the owner rows; the partner joins v_b.
    insert into account_members (account_id, user_id, role) values (v_b, v_other, 'viewer')
        on conflict do nothing;
    if (select count(*) from account_members where account_id in (v_a, v_b, v_c)) <> 4 then
        raise exception 'ASSERT FAILED: fixture memberships';
    end if;

    -- 1. Nobody signed in: refused.
    perform set_config('request.jwt.claims', '', true);
    v_ok := false;
    begin
        perform set_my_account_order(array[v_a]);
    exception when invalid_authorization_specification then v_ok := true;
    end;
    if not v_ok then raise exception 'ASSERT FAILED: anonymous call accepted'; end if;

    perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

    -- 2. The caller's accounts take the order of the list; a repeated id
    --    counts once (its first place) and somebody else's id is ignored.
    perform set_my_account_order(array[v_b, v_c, v_a, v_b]);
    if (select sort_order from account_members where account_id = v_b and user_id = v_user) <> 1
       or (select sort_order from account_members where account_id = v_a and user_id = v_user) <> 3 then
        raise exception 'ASSERT FAILED: the order was not saved';
    end if;
    if exists (select 1 from account_members where account_id = v_c and sort_order is not null) then
        raise exception 'ASSERT FAILED: an account of somebody else was placed';
    end if;

    -- 3. A shared account: the partner's row is untouched, and the partner
    --    (a viewer, not the owner) orders their own list.
    if (select sort_order from account_members where account_id = v_b and user_id = v_other) is not null then
        raise exception 'ASSERT FAILED: the partner''s order changed';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', v_other, 'role', 'authenticated')::text, true);
    perform set_my_account_order(array[v_c, v_b]);
    if (select sort_order from account_members where account_id = v_b and user_id = v_other) <> 2
       or (select sort_order from account_members where account_id = v_b and user_id = v_user) <> 1 then
        raise exception 'ASSERT FAILED: members do not order separately';
    end if;

    -- 4. The role, the primary flag and the split weight stay as they were.
    if exists (select 1 from account_members where account_id = v_b and user_id = v_other
                and (role <> 'viewer' or is_primary or split_weight <> 1)) then
        raise exception 'ASSERT FAILED: something besides the order changed';
    end if;

    -- 5. An empty list is refused.
    v_ok := false;
    begin
        perform set_my_account_order(array[]::uuid[]);
    exception when invalid_parameter_value then v_ok := true;
    end;
    if not v_ok then raise exception 'ASSERT FAILED: an empty list was accepted'; end if;

    -- 6. Signed-in users may call it, anonymous ones may not.
    if not has_function_privilege('authenticated', 'public.set_my_account_order(uuid[])', 'execute')
       or has_function_privilege('anon', 'public.set_my_account_order(uuid[])', 'execute') then
        raise exception 'ASSERT FAILED: grants';
    end if;
end $$;
