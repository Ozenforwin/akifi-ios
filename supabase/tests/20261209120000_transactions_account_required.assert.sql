-- Assertions for 20261209120000_transactions_account_required.sql (dry run,
-- rolled back). Fixture: the first user with a profile and a new account of
-- theirs; every transaction is a new row. No prod id is hard-coded and no
-- real row is changed.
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
    v_user uuid;
    v_acc  uuid := gen_random_uuid();
    v_tx   uuid := gen_random_uuid();
    v_old  uuid := gen_random_uuid();
    v_ok   boolean;
begin
    select p.id into v_user from profiles p join auth.users u on u.id = p.id
     order by u.created_at, u.id limit 1;
    if v_user is null then raise exception 'ASSERT FAILED: fixture missing (a user with a profile)'; end if;

    insert into accounts (id, user_id, name, icon, color, initial_balance, currency)
    values (v_acc, v_user, 'akifi-test account required', '💳', '#3B82F6', 0, 'rub');

    -- 1. An INSERT without an account is refused with 23502.
    v_ok := false;
    begin
        insert into transactions (user_id, amount, amount_native, currency, type, date)
        values (v_user, 100, 100, 'RUB', 'expense', now());
    exception when not_null_violation then
        v_ok := sqlerrm like 'account_required:%';
    end;
    if not v_ok then raise exception 'ASSERT FAILED: insert without an account was accepted'; end if;

    -- 2. An INSERT with an account goes through.
    insert into transactions (id, user_id, account_id, amount, amount_native, currency, type, date)
    values (v_tx, v_user, v_acc, 100, 100, 'RUB', 'expense', now());

    -- 3. Its account cannot be taken away …
    v_ok := false;
    begin
        update transactions set account_id = null where id = v_tx;
    exception when not_null_violation then
        v_ok := true;
    end;
    if not v_ok then raise exception 'ASSERT FAILED: an update cleared the account'; end if;

    -- 4. … but it can move to another account (here: the same one, set again).
    update transactions set account_id = v_acc, description = 'moved' where id = v_tx;

    -- 5. A legacy row without an account (written before the trigger) stays
    --    editable, may get an account, and can be deleted.
    alter table transactions disable trigger trg_transactions_account_required;
    insert into transactions (id, user_id, amount, amount_native, currency, type, date)
    values (v_old, v_user, 50, 50, 'RUB', 'expense', now());
    alter table transactions enable trigger trg_transactions_account_required;

    update transactions set description = 'legacy edit' where id = v_old;
    update transactions set account_id = null, description = 'still none' where id = v_old;
    update transactions set account_id = v_acc where id = v_old;
    if (select account_id from transactions where id = v_old) is distinct from v_acc then
        raise exception 'ASSERT FAILED: a legacy row could not get an account';
    end if;
    delete from transactions where id in (v_tx, v_old);
end $$;
