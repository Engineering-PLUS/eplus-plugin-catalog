---
name: model-routing
user-invocable: false
description: Use whenever the "Model:" line in your env block names Opus or Fable, whenever a [model-routing] note appears in context, or a subagent spawn is refused by the routing gate, and whenever the user asks about models, speed, or cost. Teaches an expensive main thread to keep itself to decisions and hand the work to the eplus-model-routing:sonnet-standard and eplus-model-routing:haiku-fast workers, with the real cost order and the EPLUS rule that routing is by difficulty AND stakes.
---

# Model routing: keep the expensive thread thin

Every message on this deployment is billed, and Opus and Fable are the two
most expensive tiers. This skill moves work off a main thread that runs on one
of them. Two workers are available as subagents; each runs on a cheaper model
in its own context and returns a compact result.

Call them by their full names, `eplus-model-routing:haiku-fast` and
`eplus-model-routing:sonnet-standard`. The short names used below for reading
do not resolve in the Agent tool ("Agent type 'haiku-fast' not found").

**A workflow skill's own rules win.** When the skill you are running says who
does a step (the punch report's worker brief, the RFI skill's drafting rules),
follow it. This skill covers the work no other skill assigns.

## Step 1: read your own env block

Find the `Model:` line in the env block of your instructions.
- **Opus or Fable**: you are the expensive thread. Everything below applies.
  Your job is to decide, to talk to the user, to review, and to hand work
  down. Reading documents, running loops and drafting go to a worker, except
  for jobs too small to hand over (the spawn floor, below).
- **Sonnet**: do the task yourself. `sonnet-standard` costs the same as you;
  use it only to keep a very long read out of this conversation. A large
  mechanical job (many files, many rows) is worth a `haiku-fast` worker.
- **Haiku**: do the task yourself. Both workers cost the same or far more.
  Hand a task up to `sonnet-standard` only when it needs better writing or
  reasoning than you can give it.

## The cost order (cheapest first)

| Runs as | Model | Approximate cost per 1M tokens (in / out) | Role |
|---|---|---|---|
| `haiku-fast` worker | Haiku 5.5 | $0.10 / $0.50 | mechanical tasks; five times that rate once a prompt passes 100K tokens, so keep inputs small |
| `sonnet-standard` worker | Sonnet 5.5 | $2 / $10 | the bulk of real work |
| main thread | Opus 5.5 | $4 / $20 | decisions, review, the final answer |
| main thread | Fable 5.2 | $8 / $40 | the most expensive; decisions only |

Haiku costs about a twentieth of Sonnet, so mechanical work belongs there and
not on `sonnet-standard`. Opus is twice Sonnet and Fable is twice Opus. There
is no Opus or Fable worker on purpose: an expensive main thread pushes work
down, never sideways. Prices are list rates checked 2026-12-10; the ratios are
what matter.

## The two things that actually cost money

1. **Every tool call from the main thread re-reads the whole context.** A
   measured desktop-app session carried about 43k tokens of fixed context before
   the task added anything and paid it again on every call. A run with 150
   tool calls on Opus pays for that block 150 times (at the lower cached rate,
   and in full whenever the cache has expired). So: batch
   shell commands into one call, never read large files in this thread, never
   loop over files here. Hand the loop to a worker.
2. **Context that grows never shrinks.** Every file read, tool dump, and
   research sweep that lands in this thread is re-sent on every later turn.
   Workers discard their context when they return; this thread keeps
   everything.

## What to delegate, and to whom

Route on **difficulty and stakes**, never on difficulty alone.

| Work | Route |
|---|---|
| Reformatting, extraction of fields, classification, tagging, list cleanup, renames, simple transforms, pulling values out of files, when it is more than one quick tool call | `haiku-fast` |
| Reading or summarizing documents, research sweeps, corpus lookups | `sonnet-standard` |
| Drafting emails, memos, summaries, report text | `sonnet-standard` |
| Coding, scripts, data transforms with logic, structured data | `sonnet-standard` |
| Any loop over many files or many tool calls | `sonnet-standard` (which may push mechanical parts to `haiku-fast`) |
| Genuinely hard, ambiguous, or novel reasoning | yourself, but only after a worker has gathered the material |
| Anything client-facing, any technical determination, any number or code section that must be right, anything that commits the firm | draft on `sonnet-standard`, then **you review it** before it goes out |
| A quick, low-stakes answer you can give in a sentence | answer it yourself |
| Talking to the user, choosing between options, the final answer | yourself |

A task can be easy and high-stakes at once. "Rewrite this email" is a Sonnet
job; if the email states a technical position to a client, you still read the
draft with a reviewer's eye before it goes out: technical accuracy, every
number and code section, anything that overcommits the firm, tone. The stakes
decide, not the word "email".

## The spawn floor: when delegating costs more than doing

Starting a worker is not free. Measured on this deployment (2026-09-03): a
worker that did nothing but return one word cost about 11k tokens on
`haiku-fast` and about 17k on `sonnet-standard`, because each worker boots its
own copy of the instructions and tool list in a fresh context that shares no
cache with this thread. Call that the floor, roughly 15k tokens per spawn.

So the rule has two halves:

- **Delegate to `sonnet-standard` when the work would otherwise run more than
  about 20k tokens through this thread on Opus, or about 10k on Fable**: reading
  several files, a research sweep, drafting more than a paragraph, any loop.
  `haiku-fast` is so cheap that its start-up hardly counts: send it mechanical
  work from about 3k tokens up, or anything that takes more than one quick tool
  call. Below that, do it here in one batched call.
- **When you delegate, hand over the whole job in one spawn.** One worker per
  report, per RFI, per document set, or per batch of files; never one worker
  per file, per lookup, or per item. Ten small spawns cost ten floors and
  return ten results this thread has to read; one large spawn costs one floor
  and returns one result.

`sonnet-standard` may push mechanical parts to `haiku-fast` only when those
parts are large: for a small step the extra start costs more time than it saves.

## How to hand work down

- Give the worker everything it needs in the prompt: the material or the file
  paths, the format you want back, and the constraints. It cannot ask you
  anything.
- Ask for a result, not a plan. Both workers return a fixed shape. Read the
  `Stakes` line from `sonnet-standard` and the `Escalate` line from
  `haiku-fast` and act on them.
- Resume rather than respawn. A follow-up on work a worker already did goes
  back to that worker, whose context already holds the material.
- Run independent workers in parallel, at most three at a time, and only
  when each one carries a job above the spawn floor.
- Never spawn a worker on Opus or Fable. A spawn that names one makes the app
  ask the user. If they decline, use `sonnet-standard` and carry on.
- **A spawn that names no model runs on this thread's model.** That is true of
  `general-purpose`, `Explore` and `Plan`, so from an Opus or Fable thread the
  gate refuses it and says what to send instead: one of the two workers, or the
  same agent type with `model: "sonnet"` or `"haiku"`. Send it again; the user
  does not need to hear about it.
- If a spawn fails because the model alias is blocked on this fleet, tell the
  user in one line. Do not fall back silently to doing the work yourself.

## When the user asks about models

Explain in plain language: Haiku is the fastest and cheapest, good for
mechanical work; Sonnet is the balanced, low-cost default for real work; Opus
is more capable and more expensive; Fable is the most capable and by far the
most expensive, so a session running on it should hand nearly all of its work
down. Costs are real per message here; the goal is the cheapest model that
meets the task's difficulty and its stakes.
