---
type: adr
status: accepted
date: 2026-12-11
tags: [privacy, architecture, storage, ios]
---

# ADR-004 — «Финансы только на iPhone»: financial data off our server

## Context

Vladimir, 2026-12-11: many people don't want their data on a server; a person
should agree themselves when they want something that cannot work without it.
**Scope, in his words the same day: not «no data at all» — only the user's
financial data stays off the server.** Sign-in, profile, push token, analytics
and crash reports stay as they are (events carry no amounts:
`AnalyticsService.allowedParameterKeys`).

What is there today (checked in the code):

- The server is the source of truth. Only operations survive offline
  (`OfflineQueue`); every other entity is written straight to Supabase.
- 27 repositories plus ~15 direct call sites, all through one
  `SupabaseManager.shared.client`. The queries are simple: flat selects, `eq`
  almost everywhere, `order`/`limit`, a handful of `in`/`or`/`is`/`gte`, no
  joins; 13 RPCs.
- `PersistenceManager` keeps its files out of the iCloud backup.

## Proposed decision

**Sign-in stays. Each user chooses where the finances live:** on the server
(as today) or only on this iPhone — one step after sign-up, and in Settings.

| Stays on the server in both modes | Only on the iPhone in the local mode |
|---|---|
| profile, avatar, settings, push token, premium, achievements, feature flags, exchange rates (read) | accounts, operations, categories, budgets, goals, challenges, deposits, debts, subscriptions, assets, net worth, settlements, journal, receipts, covers and photos, assistant chats, no-spend days, notification log |

Consent is asked in context (tap «Поделиться счётом» → what will be sent, why,
«Включить» / «Не сейчас»). Turning the server on uploads everything; the user
id is the same, so nothing is rewritten. Turning it off downloads, compares
counts, then deletes the financial rows remotely. Both live in Settings.

**Storage: the phone answers instead of the server.** In local mode requests
for the financial tables are served by an on-device store (SQLite) speaking
the small part of PostgREST the app uses; the repositories and screens stay as
they are. The network keeps an **allow-list** of non-financial tables;
anything else fails closed, and a test asserts no financial table is ever
requested from our host. `UIHarnessStubProtocol` already does the read half.

- *Why not a second implementation per repository:* 27 classes, and one
  forgotten call leaks data.
- *Why not a full local-first rewrite:* far larger, and puts every current
  user's data at risk for a feature they did not ask for.
- *Why not end-to-end encryption on the server:* the data is still on the
  server, and budgets, sharing and the assistant stop working anyway.

Server logic that has to move to the phone: default categories,
`amount_native` filling, subscription charges (catch-up on open),
`create_debt` / `debts_summary`, auto-transfer RPCs, primary account and
order, and the notifications computed from operations (as local ones).
`BudgetMath`, `DebtMath` and `SubscriptionDateEngine` have most of the maths.

## What asks for consent

- **One-time send:** receipt items, bank statement import — that file only.
  The functions store what they get today (`receipt_scans`, a storage bucket)
  and need a «don't keep» switch; they live in the TMA repo.
- **Finances on the server:** shared accounts and budgets, a second device,
  Telegram, the assistant (`assistant-query` reads the database).

## Risks

- **A lost or new phone has no finances — and the person, signed in, will
  expect them.** So in local mode the store goes into the iPhone's iCloud
  backup, «Сохранить копию» writes a file, and the choice says so plainly.
- We cannot repair such a user's data.
- Moving an existing user to local breaks the accounts they share: those must
  be left first.

## Stages

1. The choice, local store, backup copy, turning the server on.
2. Existing users: move to the iPhone, delete the finances from the server.
3. One-time sends; sync through the user's own iCloud.

## Open question (Vladimir)

Can one shared account live on the server while the rest stays local?
Proposed: no at first — transfers between the two halves would exist half on
each side.

## Stage 1 as built (2026-12-11)

- `AkifiIOS/Services/LocalFinance/`: the on-device store answers the
  repositories in PostgREST's own words (`LocalPostgREST`); every query about
  money goes through `SupabaseManager.finances`; `FinanceFirewall` fails the
  rest closed. Guard test: `testNoQueryAboutMoneyNamesTheServer`.
- The choice: a step of the onboarding (only people with nothing on the
  server ever see it); Settings → «Где хранятся финансы» in device mode.
- Copies: a file by hand, or one kept fresh in a folder the person picks (a
  new file each month; never an empty one; a folder on the iPhone itself gets
  a warning). The phone's own iCloud backup takes the store as well.
- Consent (`FinanceServerGate`) instead of: sharing an account or a budget,
  accepting an invite, importing a statement, the assistant.
- The move (`FinanceMove`) is all or nothing: ids are written to a ledger
  before they are sent, and a run that failed takes back what it had sent —
  otherwise an operation corrected between two tries would come back as it
  was, and a person who stayed on the phone would leave money on the server.
- Server side: `supabase/migrations/20261211180000_finance_import.sql` (no
  push per moved operation; old «дни без трат») — applied to prod 2026-12-11.
- Starter categories (`StarterCategories`) are for everyone now: on this
  iPhone they come with the empty store, on the server — with the first
  account, when the person has not one category of their own.

Not yet: server → phone for people who have data there (stage 2), one-time
sends, sync through the person's own iCloud (stage 3).
