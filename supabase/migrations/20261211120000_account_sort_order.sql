-- The user's own order of accounts.
--
-- It lives in account_members, not in accounts: a shared account has one row
-- per member there, so each member arranges their own list (the same reason
-- is_primary is there). NULL = the user never placed this account; clients
-- put such accounts after the placed ones (primary first, then by creation
-- date — the order everybody had before).
--
-- Written through set_my_account_order only: account_members has no UPDATE
-- policy for a plain member, and one call replaces N row updates.

alter table public.account_members add column if not exists sort_order integer;

comment on column public.account_members.sort_order is
    'Position of the account in this member''s own list (1-based); NULL = never placed.';

-- p_account_ids: the caller's accounts in the order they should be listed.
-- Ids the caller is not a member of are ignored — nothing of anybody else's
-- changes. Accounts missing from the list keep their position.
create or replace function public.set_my_account_order(p_account_ids uuid[])
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
    if auth.uid() is null then
        raise exception 'Not authenticated' using errcode = '28000';
    end if;
    if coalesce(cardinality(p_account_ids), 0) not between 1 and 1000 then
        raise exception 'account_order_invalid: pass 1 to 1000 account ids'
            using errcode = '22023';
    end if;

    update public.account_members m
       set sort_order = o.position
      from (select u.account_id, min(u.ord)::integer as position
              from unnest(p_account_ids) with ordinality as u(account_id, ord)
             group by u.account_id) o
     where m.user_id = auth.uid()
       and m.account_id = o.account_id
       and m.sort_order is distinct from o.position;
end;
$$;

revoke all on function public.set_my_account_order(uuid[]) from public, anon;
grant execute on function public.set_my_account_order(uuid[]) to authenticated, service_role;
