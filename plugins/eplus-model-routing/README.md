# eplus-model-routing

Cost control for the Cowork fleet. Opus and Fable are the two most expensive
tiers, and a single day on them with no delegation has cost hundreds of
dollars. This plugin detects when a session is on an expensive tier, puts the
routing rule in context at that moment, and ships two cheap workers, Sonnet and
Haiku, to hand work to. There is no Opus or Fable worker on purpose: an
expensive thread pushes work down, never sideways. Hard reasoning and review of
client-facing output stay on the main thread, which is already the capable
model.

## How detection works

The desktop app tells the model which model it is in the env block of its
instructions (`Model: claude-opus-5-5[1m]` and similar; seen on Opus and Haiku
main threads on 2026-12-10). Hooks cannot see that text; they see only their
JSON payload, so `route-check.ps1` works it out in this order:

1. **The transcript**: the model of the main thread's last answer. Only
   assistant records count, so a tool result that mentions a model name is
   ignored. Works from the second prompt on.
2. **SessionStart**: `note-model.ps1` records the payload's `model` field if
   there is one. Cowork sends none (2026-09-03, and again 2026-12-10).
3. Otherwise the tier is unknown, which is always the case on the first prompt
   of a Cowork session.

| Detected tier | What route-check injects on the prompt |
|---|---|
| Opus or Fable | the first time it is known (the second prompt, on Cowork) and again after a compaction: the full digest, about 130 tokens; later prompts: a one-line reminder, about 45 tokens. Both tell the model to confirm against its own env `Model:` line. Subagent hand-backs and task notifications get nothing (see below). |
| Sonnet or Haiku | nothing |
| Unknown | a short instruction to check the env `Model:` line and, if it names Opus or Fable, read the skill |

One gap remains: after a user switches from Sonnet up to Opus in the middle of
a session, the first Opus turn gets no note, because the last answer in the
transcript is still Sonnet's. The next prompt gets the full digest.

## Contents

| Component | Path | Purpose |
|---|---|---|
| Skill | `skills/model-routing/SKILL.md` | The policy: read your env Model line, the cost order, the two real cost drivers (tool calls re-read context; context never shrinks), what to delegate to which worker, how to hand work down, how to talk about models. The cost table lives here only. |
| Worker | `agents/sonnet-standard.md` | Sonnet 5.5. Research, reading, drafting, coding, loops. Finishes the task, returns `Result / Assumptions / Gaps / Stakes`, never asks questions. May push one large mechanical sub-step to haiku-fast. |
| Worker | `agents/haiku-fast.md` | Haiku 5.5. Cannot start workers of its own (`disallowedTools: Agent`). Reformatting, extraction, classification, list work, small file checks. Returns `Result / Assumptions / Gaps / Escalate`. |
| Hook | `scripts/note-model.ps1` | SessionStart: after a compaction, re-arms the full digest; records the payload model, when there is one, to `%TEMP%\eplus-model-routing\<session>\model.txt` (and plugin data when set), plus the payload's key names as a diagnostic; emits nothing. |
| Hook | `scripts/route-check.ps1` | UserPromptSubmit: tier detection and the injection above. |
| Hook | `scripts/spawn-gate.ps1` | PreToolUse on Agent: logs every spawn and the decision to `routing.log`; returns `ask` when a spawn names Opus or Fable, and `deny` with the cheaper call to make when a spawn would inherit Opus or Fable. |
| Shared | `scripts/routing-common.ps1` | UTF-8 stdin/stdout, transcript model lookup, tier names. |

Switches: `EPLUS_NO_MODEL_ROUTING=1` disables recording and injection;
`EPLUS_ALLOW_EXPENSIVE_SPAWN=1` disables the gate but keeps the spawn log.

### Hook wiring notes

The prose that used to sit in a top-level `description` field of
`hooks/hooks.json` lives here: the plugins reference documents no such field,
so it is kept out of the file the app parses.

- **Three single-PowerShell wirings**, each with a 30 s timeout.
  (1) `note-model.ps1` on `SessionStart` emits nothing (zero context tokens, one
  short launch per session open, resume, or compaction).
  (2) `route-check.ps1` on `UserPromptSubmit` injects the notes above. It skips
  machine-generated prompts: on Cowork each subagent's `SubagentHandback`
  reaches `UserPromptSubmit` as a queued prompt starting with
  `<agent-message from="...">` (export of 2026-09-23: three parallel workers
  produced three reminders in two seconds, mid-turn), so a prompt starting with
  `<agent-message` or `<task-notification` gets no note.
  (3) `spawn-gate.ps1` on `PreToolUse:Agent` keeps the rule that no worker runs
  on Opus or Fable without a click. It writes one line per spawn to
  `routing.log` in the session folder the exporter zips, and under
  `%TEMP%\eplus-model-routing`.
- **What the gate decides.** A spawn that names Opus or Fable returns `ask`
  (field-verified 2026-09-03: the approval prompt appears in Cowork under auto
  mode). A spawn that names no model and whose agent type inherits the main
  thread's model (`general-purpose`, `claude`, `Explore`, `Plan`, or none)
  returns `deny` when the main thread is on Opus or Fable, with the cheaper
  call to make instead; the model sends it again and the user sees no prompt.
  Until 0.1.8 these passed silently and ran on Opus (seat export
  1796958041995). Plugin agents set their own model and pass, and so do forks
  and spawns made inside a worker.
- **Form.** Every entry uses `"shell": "powershell"` with a direct
  `& "${CLAUDE_PLUGIN_ROOT}\scripts\<name>.ps1"` call, adopted 2026-09-03 after
  a field A/B in the same export: the app's own PowerShell runs the script in
  one process (540 ms measured) instead of launching a second `powershell.exe`
  (907 ms). The single-launch form is the standard for this catalog. All
  scripts always exit 0; decisions travel in the JSON body.

Surfaces: plugin hooks run in Cowork sessions and, since the desktop app
release of 2026-09-11, in the Chat tab too (confirmed by a Chat export of
2026-10-22).

## Worker output shapes

Both workers are written for models that drift: numbered rules first, no
questions allowed, a fixed reply shape, and an explicit escalation line
instead of "trying harder". `sonnet-standard` flags stakes (`review before it
goes out`) rather than judging them, so the main thread always knows what to
read before it leaves the firm. `haiku-fast` escalates to `sonnet-standard`
when a task turns out to need writing or judgment.

## Testing

The test commands live in the `eplus-acceptance` plugin of the
eplus-verification catalog (testing profiles only), not in this plugin.

Fastest path: run `/eplus-acceptance:routing-test` once on an Opus or
Fable session. **Step 4 raises an approval prompt in the Cowork UI; that prompt
is the test, so read it and decline it.** Then export. The
five-row table plus the export's hook attachments and `routing.log` cover
every mechanism. The manual steps below do the same thing piecewise.

1. Run `/eplus-acceptance:model-check` as the first prompt of a session.
   Line 1 shows the env model. Line 2 says `received` on every tier: the first
   prompt always gets the env-check note on Cowork.
2. Run it again as a second prompt. On Opus or Fable the note is now the full
   digest, on Sonnet or Haiku there is none; a third prompt on Opus or Fable
   gets the short reminder.
3. Give a real multi-step task on an Opus or Fable session and export. The
   export's `routing.log` should show `sonnet-standard` and `haiku-fast`
   spawns; the hook attachments show the injected notes.
4. Ask a worker to run on Opus by name. Expect the gate's approval prompt in
   the UI (field-verified 2026-09-03). The model cannot see that prompt, so
   only the person at the keyboard can report it.
5. On an Opus or Fable session, ask for a `general-purpose` subagent without
   naming a model. Expect one refused spawn and a second one on a cheaper
   model, with no prompt in the UI; `routing.log` shows `decision=deny` and
   then `decision=pass`.

Models are referenced by alias (`sonnet`, `haiku`). If the fleet's allowed
models policy blocks an alias, the spawn fails at Agent-tool time; the skill
tells the model to say so rather than doing the work itself silently.

## Versioning

Bump `version` in `.claude-plugin/plugin.json` in every release; the fleet
only syncs on a bump.
