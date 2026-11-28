-- Assertions for 20261128120000_account_card_appearance.sql (dry run,
-- rolled back). Fixtures inside the transaction: two existing users play
-- A (owner) and B (editor of A's shared account); the account is a new
-- row. No prod id is hard-coded and no real row is changed.
-- SAFETY: writes test rows and impersonates users — runs only inside
-- BEGIN … ROLLBACK with akifi.dry_run=on (see the covers assert file).
do $$
begin
    if coalesce(current_setting('akifi.dry_run', true), '') <> 'on' then
        raise exception 'Assertion file: run only via the dry-run helper with akifi.dry_run=on (BEGIN … ROLLBACK).';
    end if;
end $$;

-- ── Setup as DB owner, no JWT ──────────────────────────────────────────────
do $$
declare
    v_users uuid[];
begin
    perform set_config('request.jwt.claims', '{}', true),
            set_config('request.jwt.claim.sub', '', true),
            set_config('request.jwt.claim.role', '', true);

    select array_agg(id order by created_at, id) into v_users
      from (select u.id, u.created_at
              from auth.users u join profiles p on p.id = u.id
             order by u.created_at, u.id
             limit 2) s;
    if coalesce(array_length(v_users, 1), 0) < 2 then
        raise exception 'ASSERT FAILED: fixture missing (two users with profiles)';
    end if;

    perform set_config('test.a', v_users[1]::text, true),
            set_config('test.b', v_users[2]::text, true),
            set_config('test.s', gen_random_uuid()::text, true);

    insert into accounts (id, user_id, name, icon, color, initial_balance, currency)
    values (current_setting('test.s')::uuid, v_users[1], 'akifi-test appearance', '🏠', '#3B82F6', 0, 'rub');
    insert into account_members (account_id, user_id, role)
    select current_setting('test.s')::uuid, v_users[1], 'owner'
     where not exists (select 1 from account_members m
                        where m.account_id = current_setting('test.s')::uuid and m.user_id = v_users[1]);
    insert into account_members (account_id, user_id, role)
    values (current_setting('test.s')::uuid, v_users[2], 'editor');

    if exists (select 1 from accounts
                where id = current_setting('test.s')::uuid
                  and (card_tint is not null or card_texture is not null)) then
        raise exception 'ASSERT FAILED: a new account must have the default look (null, null)';
    end if;

    -- Existing rows keep the default look.
    if exists (select 1 from accounts where card_tint is not null or card_texture is not null) then
        raise exception 'ASSERT FAILED: the migration must not change existing accounts';
    end if;
end $$;

-- ── As A (owner) ───────────────────────────────────────────────────────────
select set_config('request.jwt.claims', json_build_object('sub', current_setting('test.a'), 'role', 'authenticated')::text, true),
       set_config('request.jwt.claim.sub', current_setting('test.a'), true),
       set_config('request.jwt.claim.role', 'authenticated', true),
       set_config('role', 'authenticated', true);

do $$
declare
    v_s uuid := current_setting('test.s')::uuid;
    v_n int;
begin
    update accounts set card_tint = 100, card_texture = 'dots' where id = v_s;
    get diagnostics v_n = row_count;
    if v_n <> 1 then
        raise exception 'ASSERT FAILED: the owner must be able to set the card look (updated % rows)', v_n;
    end if;

    begin
        update accounts set card_tint = 101 where id = v_s;
        raise exception 'ASSERT FAILED: card_tint 101 accepted';
    exception when check_violation then null;
    end;

    begin
        update accounts set card_tint = -1 where id = v_s;
        raise exception 'ASSERT FAILED: card_tint -1 accepted';
    exception when check_violation then null;
    end;

    begin
        update accounts set card_texture = 'Dots; drop table x' where id = v_s;
        raise exception 'ASSERT FAILED: a malformed texture key accepted';
    exception when check_violation then null;
    end;

    begin
        update accounts set card_texture = '' where id = v_s;
        raise exception 'ASSERT FAILED: an empty texture key accepted';
    exception when check_violation then null;
    end;

    -- A key the app doesn't know yet is fine (no list in the database).
    update accounts set card_texture = 'future_texture_2' where id = v_s;
    update accounts set card_tint = null, card_texture = null where id = v_s;
end $$;

-- ── As B (editor): same rule as the colour ────────────────────────────────
select set_config('request.jwt.claims', json_build_object('sub', current_setting('test.b'), 'role', 'authenticated')::text, true),
       set_config('request.jwt.claim.sub', current_setting('test.b'), true),
       set_config('request.jwt.claim.role', 'authenticated', true),
       set_config('role', 'authenticated', true);

do $$
declare
    v_s uuid := current_setting('test.s')::uuid;
    v_color int;
    v_look int;
begin
    update accounts set color = '#22C55E' where id = v_s;
    get diagnostics v_color = row_count;
    update accounts set card_tint = 40, card_texture = 'lines' where id = v_s;
    get diagnostics v_look = row_count;
    if v_color <> v_look then
        raise exception 'ASSERT FAILED: the editor can change the colour (% rows) but not the card look (% rows) — they must follow the same rule', v_color, v_look;
    end if;
end $$;

reset role;
select 'ALL ASSERTIONS PASSED' as result;
