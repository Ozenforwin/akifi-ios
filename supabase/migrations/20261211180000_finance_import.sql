-- «Финансы только на iPhone» (ADR-004): a person moves what they kept on
-- their phone to the server, hundreds of rows at once.
--
-- 1. Not a push (and not a smart-notifications call) for every operation
--    that only changes its address.
-- 2. «Дни без трат» of the past: the table takes the last few days only,
--    so that a streak isn't made up; a move brings all of them.

CREATE OR REPLACE FUNCTION public.notify_on_transaction_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_url    text;
    v_secret text;
begin
    -- Transfers are not real expenses/income.
    if new.transfer_group_id is not null then
        return new;
    end if;

    -- Finances moving in from a phone (ADR-004): operations that happened
    -- long ago are not news. Never for an account somebody else is in —
    -- their notifications aren't the sender's to switch off.
    if coalesce(nullif(current_setting('request.headers', true), '')::json ->> 'x-akifi-import', '') = '1'
       and not exists (select 1 from public.account_members m
                        where m.account_id = new.account_id and m.user_id is distinct from new.user_id) then
        return new;
    end if;

    select decrypted_secret into v_url
      from vault.decrypted_secrets where name = 'project_url' limit 1;
    select decrypted_secret into v_secret
      from vault.decrypted_secrets where name = 'cron_secret' limit 1;
    if v_url is null or v_secret is null then
        return new;
    end if;

    perform net.http_post(
        url     := rtrim(v_url, '/') || '/functions/v1/smart-notifications',
        headers := jsonb_build_object(
            'Content-Type',  'application/json',
            'x-cron-secret', v_secret,
            'Authorization', 'Bearer ' || v_secret
        ),
        body    := jsonb_build_object(
            'trigger',        'transaction_insert',
            'transaction_id', new.id,
            'user_id',        new.user_id,
            'account_id',     new.account_id,
            'amount',         coalesce(new.amount_native, new.amount),
            'amount_native',  coalesce(new.amount_native, new.amount),
            'type',           new.type,
            'category_id',    new.category_id
        ),
        -- pg_net gives up after 5 s by default and the response is lost;
        -- the function keeps running, but failures become invisible.
        timeout_milliseconds := 30000
    );

    return new;
end;
$function$;

create or replace function public.import_no_spend_days(p_days date[])
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
    v_uid   uuid := auth.uid();
    v_since date;
    v_count integer;
begin
    if v_uid is null then
        raise exception 'Not authenticated' using errcode = '42501';
    end if;
    if cardinality(coalesce(p_days, '{}')) > 2000 then
        raise exception 'too_many_days' using errcode = '22023';
    end if;
    -- Nobody marked a day before they had the app.
    select (u.created_at at time zone 'utc')::date - 1 into v_since
      from auth.users u where u.id = v_uid;

    insert into public.no_spend_days (user_id, day)
    select distinct v_uid, d
      from unnest(p_days) d
     where d between v_since and (now() at time zone 'utc')::date + 1
    on conflict (user_id, day) do nothing;
    get diagnostics v_count = row_count;
    return v_count;
end;
$$;

revoke all on function public.import_no_spend_days(date[]) from public, anon;
grant execute on function public.import_no_spend_days(date[]) to authenticated;
