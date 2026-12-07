-- «День без трат» (1.6.5): a day the user marks as spent-nothing counts in
-- the streak like a day with an entry. Before, a day without spending —
-- a good day for money — ended the streak (2026-12-07: «у меня вчера не
-- было трат и стрики сгорели»). See AkifiIOS/Shared/Widget/StreakHistory.swift.
--
-- One row per user and day; the day is the user's local calendar day
-- («yyyy-MM-dd» on the phone). Owner-only. A mark can be added for today
-- and the last few days only (returning a missed day), never far back or
-- ahead — the window is a little wider than the app's two days to absorb
-- time zones (UTC-12 … UTC+14).

create table if not exists public.no_spend_days (
    user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
    day        date not null,
    created_at timestamptz not null default now(),
    primary key (user_id, day)
);

comment on table public.no_spend_days is
    'Days the user marked as «без трат»; they count in the streak like a day with an entry (1.6.5).';

alter table public.no_spend_days enable row level security;

drop policy if exists no_spend_days_own_select on public.no_spend_days;
drop policy if exists no_spend_days_own_insert on public.no_spend_days;
drop policy if exists no_spend_days_own_delete on public.no_spend_days;

create policy no_spend_days_own_select on public.no_spend_days
    for select using (user_id = auth.uid());
create policy no_spend_days_own_insert on public.no_spend_days
    for insert with check (
        user_id = auth.uid()
        and day between (now() at time zone 'utc')::date - 4
                    and (now() at time zone 'utc')::date + 1
    );
create policy no_spend_days_own_delete on public.no_spend_days
    for delete using (user_id = auth.uid());

revoke all on public.no_spend_days from anon;
grant select, insert, delete on public.no_spend_days to authenticated;
grant all on public.no_spend_days to service_role;
