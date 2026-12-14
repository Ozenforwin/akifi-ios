---
type: adr
status: proposed
date: 2026-12-11
tags: [adr, ai-assistant, llm, cost]
---

# ADR-005 — One model, code does the sums, a hard monthly cap

Replaces [[ADR-002-tool-calling-agent]] once `ASSISTANT_AGENT_USERS` is `*`.

## Context

The review of 2026-12-11: about 3 of 25 ordinary questions got a right answer.

- A classifier put each question into one of ~40 intents before anything else;
  whatever it guessed wrong could not be answered right.
- Only the last 90 days were loaded. «Средний доход за год» was impossible.
- A second model rewrote the finished answer, adding praise and advice.

There is no paid plan, so each question is paid by the owner.

## Decision

`supabase/functions/assistant-query/agent/`:

| File | What |
|---|---|
| `load.ts` | The user's whole history, complete sets (ADR-003), once per question |
| `report.ts`, `overview.ts`, `operations.ts`, `finance-math.ts` | All arithmetic: pure functions over that data |
| `actions.ts` | Builds the button for a change; the app and `assistant-action` execute it as before |
| `tools.ts` | The tools the model sees, and reading its input leniently |
| `prompt.ts` | `RULES` (the same for everyone, cached) and `situation` (this user, today) |
| `loop.ts` | Question → tools → answer; at most 8 steps and 45 s |
| `grounding.ts` | Every amount of 100 and up in the answer must be in a tool result; otherwise the model gets one chance to correct it |
| `limits.ts` + migration `20261211200000` | The two limits |
| `handler.ts` | The request path, called from `index.ts` |

- **One model**, `claude-haiku-5-5` (`ASSISTANT_MODEL`), through the official SDK.
  It chooses dates, filters and grouping and writes the sentence. It never adds.
- **Limits, in the database, before the model is called** (`ai_usage_take`):
  30 questions a person and $10 for the whole app per calendar month (UTC).
  Each question reserves $0.03, replaced by its real cost. A failure can only
  stop the assistant early. Voice transcription and receipt scanning are separate
  (OpenAI) and are **not** under this cap.

## Secrets

| Name | Default | |
|---|---|---|
| `ASSISTANT_AGENT_USERS` | empty | user ids, or `*`; empty keeps everyone on the old path |
| `ASSISTANT_MODEL` / `ASSISTANT_EFFORT` | `claude-haiku-5-5` / `medium` | |
| `ASSISTANT_USER_MONTHLY_QUESTIONS` | 30 | |
| `ASSISTANT_APP_MONTHLY_USD` | 10 | |

## Checking a change

```bash
(cd supabase/functions/assistant-query && deno test --allow-env)
(cd supabase/functions/assistant-query/agent && deno run -A eval/run.ts --repeat=2)
```

The eval asks 70 questions on invented data (`fixture.ts`) and grades numbers,
buttons and style. Without `ANTHROPIC_API_KEY` it goes through the `claude`
command line. Run it before every change of the prompt, a tool or the model.

## Rollout

1. Apply the migration. 2. Deploy `assistant-query`. 3. `ASSISTANT_AGENT_USERS` =
the owner. 4. `*`. 5. Delete the old path: `intent-parser`, `nlg`,
`response-builders`, `coaching-builders`, `analysis-llm`, `tool-agent`,
`conversation-summary`, `data-context-builder`.
