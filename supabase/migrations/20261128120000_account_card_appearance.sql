-- Account card appearance (1.6.1): how strongly the card is coloured and
-- an optional texture on it.
--
-- Vladimir, 2026-11-28 (looking at another finance app's saturated cards):
-- «Цвет карт сделай ползунок чтобы уровень можно было выбрать» + «и
-- текстуру например»; decided «Каждой карте» — a per-account setting,
-- synced across devices, seen by every member of a shared account, like
-- the account's colour itself.
--
-- accounts.card_tint:
--   null    the default look: the light wash of the account colour over the
--           system card background (what every card had before);
--   0…100   from that wash (0) to the card filled with the colour (100).
--           The app picks the text colour for contrast; a cover photo, when
--           set, replaces the colour entirely.
-- accounts.card_texture:
--   null    no texture;
--   a key   a texture the app draws over the colour («dots», «lines», …).
--           Checked only for shape, not against a list, so a new texture
--           needs no migration; an app that doesn't know a key draws none.
--
-- Same write rules as `color`: whoever may update the account (RLS) may
-- change them. No trigger.

alter table public.accounts add column if not exists card_tint smallint;
alter table public.accounts add column if not exists card_texture text;

comment on column public.accounts.card_tint is
    'Account card colour strength: null = the default light wash, 0..100 = wash..full colour (migration 20261128120000).';
comment on column public.accounts.card_texture is
    'Account card texture key drawn by the app (dots, lines, …); null = none; unknown keys are ignored by the app (migration 20261128120000).';

alter table public.accounts drop constraint if exists accounts_card_tint_check;
alter table public.accounts
    add constraint accounts_card_tint_check
    check (card_tint is null or card_tint between 0 and 100);

alter table public.accounts drop constraint if exists accounts_card_texture_check;
alter table public.accounts
    add constraint accounts_card_texture_check
    check (card_texture is null or card_texture ~ '^[a-z][a-z0-9_]{0,23}$');
