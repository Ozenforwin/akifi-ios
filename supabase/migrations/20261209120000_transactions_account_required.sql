-- Every new transaction belongs to an account.
--
-- A row with account_id NULL is in no account's balance: the user sees more
-- money than they have. Before 1.6.2 the iOS form saved «без счёта» when no
-- account was primary; on 2026-12-09 one user's account showed 309 585 ₽
-- instead of 65 683 ₽ because 175 such rows were missing from it.
--
-- The rule is enforced here, not only in the clients: the Telegram bot, the
-- edge functions and old app builds write too.
--
-- A trigger, not NOT NULL / CHECK: 25 legacy NULL rows remain (8 users), and
-- they must stay editable and deletable until their owners pick an account.
-- So: an INSERT needs an account, and an UPDATE may not take one away; a
-- legacy row may keep NULL while other columns change.

create or replace function public.guard_transaction_account_required()
returns trigger
language plpgsql
set search_path to 'public'
as $$
begin
    if new.account_id is null
       and (tg_op = 'INSERT' or old.account_id is not null) then
        raise exception 'account_required: a transaction must belong to an account'
            using errcode = '23502';
    end if;
    return new;
end;
$$;

drop trigger if exists trg_transactions_account_required on public.transactions;
create trigger trg_transactions_account_required
    before insert or update of account_id on public.transactions
    for each row execute function public.guard_transaction_account_required();
