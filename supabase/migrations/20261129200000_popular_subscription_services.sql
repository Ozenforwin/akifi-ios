-- Popular subscription services, anonymised.
--
-- The subscription form's «Популярные» chips were a fixed list
-- (owner, 2026-11-29: «из реальных данных … у нас международная прила, им
-- Яндекс не сдался»). This returns the services many people track, so the
-- list follows real usage as it grows.
--
-- Privacy:
-- - a service is returned only once at least FIVE different users added it.
--   The threshold is fixed in SQL, not a parameter, so no caller can lower it
--   and see one person's subscription (a charity, a bank-card fee);
-- - only the name and the number of users come back — no amounts,
--   currencies, dates or ids.
--
-- Names are grouped by their letters and digits, case-insensitive
-- («iCloud+», «icloud», «ICloud +» are one service). The most common
-- spelling is the one returned.
create or replace function public.popular_subscription_services(p_limit integer default 20)
returns table (name text, users integer)
language sql
stable
security definer
set search_path = public
as $$
    with keyed as (
        select lower(regexp_replace(s.service_name, '[^[:alnum:]]+', '', 'g')) as key,
               btrim(regexp_replace(s.service_name, '\s+', ' ', 'g')) as spelling,
               s.user_id
          from public.subscriptions s
         where s.service_name is not null
    ),
    counted as (
        select k.key,
               count(distinct k.user_id)::integer as users,
               mode() within group (order by k.spelling) as name
          from keyed k
         where length(k.key) >= 2
         group by k.key
        having count(distinct k.user_id) >= 5
    )
    select c.name, c.users
      from counted c
     order by c.users desc, c.name
     limit least(greatest(coalesce(p_limit, 20), 1), 30);
$$;

comment on function public.popular_subscription_services(integer) is
    'Subscription service names added by at least 5 different users (fixed k-anonymity floor), most used first; name and user count only. Feeds the «Популярные» chips of the iOS subscription form.';

revoke all on function public.popular_subscription_services(integer) from public, anon;
grant execute on function public.popular_subscription_services(integer) to authenticated, service_role;
