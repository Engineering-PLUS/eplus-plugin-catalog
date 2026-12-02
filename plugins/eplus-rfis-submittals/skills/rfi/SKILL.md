---
name: rfi
description: Draft a spec-backed RFI or submittal response and map how a topic connects across the EPLUS knowledge base.
when_to_use: Use this skill whenever a task involves RFIs (Requests for Information), submittals, submittal review, RFI response drafting, spec clause lookups, CSI division/section questions, seeing, mapping, visualizing or exploring how a topic connects across projects and documents, or any rfi-knowledge-hub tool. Typical requests - "answer RFI 1514", "draft a response to this RFI", "what does the spec say about the IDF rack circuit", "has this come up before", "map everything we have on ductbanks". Always load it before calling any rfi-knowledge-hub tool. When the RFIs or submittals are to be reviewed against the project's own drawings, bulletins, and specifications in a connected folder, load contract-document-review as well; it carries that workflow.
argument-hint: <RFI text, attached document reference, or instructions — e.g. "review this request and draft a response">
---

# EPLUS RFI & Submittal workflow (rfi-knowledge-hub)

Rules for processing RFIs and submittals through the `rfi-knowledge-hub`
server, delivered as a **managed connector** from the desktop bootstrap
config (this plugin bundles no server definition and no token). Its
tools appear as `mcp__rfi-knowledge-hub__<tool>`; the bundled form
`mcp__plugin_eplus-rfis-submittals_rfi-knowledge-hub__<tool>` is
tolerated wherever it still appears. Same server, same rules.

When invoked as a slash command, process the following request through
the workflow below:

$ARGUMENTS

When triggered automatically (no slash command), apply the same
workflow to the RFI/submittal request in the conversation.

## Which workflow

- **Questions answered from the EPLUS knowledge base** (one RFI, a few RFIs,
  a spec lookup): this skill, Steps 1–3.
- **Seeing how a topic connects** (show, map, visualize or explore it across
  projects and documents), or the user refers to something they selected in
  a map: read [`reference/map.md`](reference/map.md). No research, no draft,
  unless the user also wants a written answer.
- **A review against the project's own Contract Documents in a folder** (IFC
  drawing sets, drawing bulletins, a specification set; often many RFIs and
  submittals across several buildings, with stamped PDFs and a summary as
  deliverables): load the `contract-document-review` skill and follow it. The
  house response format and the user-facing language rules below still apply
  there, and Step 2 applies only as the lead-finding use that skill describes,
  because the evidence is the folder, not the knowledge base.

## What is fixed and what adapts

The steps below are defaults, not a script. Fit them to how this user
works: what they hand you, what they want back, and how much they want to
be asked. When memory or the user says otherwise, follow them. Use your
judgment when a step does not fit the request, and try another approach
when one is not working.

These rules do not adapt:

- Never invent an RFI number, a clause, or a citation. Cite only what was
  read from the spec database or the project's own documents.
- Keep backend terms out of anything the user sees (see below).
- Always show the response as visible text in the chat. Thinking is
  invisible to the user, so a response that exists only there has not been
  delivered.

## How this user works (memory)

Keep notes on how this user works, so they never have to teach you the
same thing twice. Save and update them as you go, without asking and
without announcing it. Follow what is already there. Worth saving:

- How they hand over work: what they attach, what they paste, how they
  state EPLUS's position
- Where their files live and how folders and files are named
- How they edit your responses: what they cut, add or reword
- Whether they want the response in the chat or as a Word document
- What they want after a PDF response: stamp it every time (still ask which
  stamp), offer the stamp each time, or never offer it
- How much they want to be asked

Save project facts only when they change how the work runs. Do not save
technical values such as mounting heights, note numbers, clause values,
dimensions or part numbers: they differ between drawing sets, so they are
read from the project's own sheet or the knowledge base every time. Never
save which disposition stamp a user chose: that is decided per submittal.

Memory is context, never evidence. It does not replace a lookup, and
nothing recalled from it goes into a citation. If no memory tool is
available, carry on without it.

## User-facing language

In anything the user sees — AskUserQuestion text, draft documents,
status messages, reminders — say "the EPLUS knowledge base" or "the
spec database," never "Hermes," "Graph-RAG," "MCP," "stub," or raw
tool names. Backend terminology is for reasoning and tool calls only.
When reporting failures, lead with a plain-language explanation;
include the verbatim error in a clearly-labeled technical details
section rather than as the message itself.

## Available tools

The `rfi-knowledge-hub` tools, their exact signatures and parameter rules,
and a description of the knowledge base behind them live in
[`reference/tools.md`](reference/tools.md). Four are read-only —
`query_hermes_rfi` (discovery search with a synthesized report),
`list_sources`, `read_source` (verbatim text, the only citable source),
`grep_corpus` (exact/regex search) — and **only the `rfi-researcher`
agent calls them** (Step 2). `show_rfi_graph` opens the interactive
knowledge-base map; the main thread calls it. The tracker tools are used
only when the user asks about the CA tracker (see tools.md).

**Do not call `commit_approved_rfi`.** Submitted RFI and submittal
responses are captured automatically from Procore / ACC after submission
by the CA tracker pipeline — only responses that were actually submitted,
never drafts — so there is nothing for the user to log and nothing for
this plugin to commit. If a user asks how responses get into the EPLUS
knowledge base, tell them submitted responses are logged automatically
from Procore / ACC after submission, so there is nothing they need to do.

## The workflow

### Step 1 — Request deconstruction & context analysis

Parse the user's prompt or attached RFI document. Identify the key
engineering attributes:

- Project code: the short project code (e.g. `NVA05D`) as printed on the
  RFI (title block, header, file or folder name), else as the user gives
  it; uppercase, no spaces. Never `"default"`. The researcher's `Project:`
  line confirms it.
- RFI number: the number as printed on the RFI, leading zeros kept, without
  an `RFI-` or `#` prefix
- CSI division/section (e.g., `26 05 00`)
- Specific equipment/materials involved
- The core technical question being asked

**Capture the project here.** If neither the document nor the conversation
gives the project, ask for it before the lookup: it scopes the search. If
only the RFI number is missing, do not stop: draft first, then end the reply
with one plain line asking for the number for the response header.

**Never invent an identifier.** Do not offer a synthesized placeholder such as
`<PROJECT>-<TOPIC>-<DATE>` as an option. If the number genuinely does not
exist yet, draft the response without inventing an RFI number.

If the RFI is too ambiguous to look up, ask. Otherwise work from what you
have and note your assumptions.

### Step 2 — Delegate research to rfi-researcher

**Do NOT answer the RFI from general pre-training memory.** All
substantive technical claims must be grounded in evidence the
`rfi-researcher` agent brings back from the spec database.

**Run the lookup on every RFI**, including a response that only captures
the Owner's position or accepts a change, unless the user says to skip it.
If it finds nothing for that project, the response says so. A memory note
that a project is missing from the knowledge base is not a reason to skip.

**The four read tools are never called inline in the main thread.** A
single discovery report can run thousands of tokens and stays in this
conversation for every later turn; the researcher (this plugin's agent,
on Sonnet) does the lookups in its own isolated context under a hard
budget — at most 3 discovery queries, 4 direct reads, 10 local file
operations — and returns a brief of at most 400 words. Only the brief
enters this thread.

**Check the connector before the first spawn in a session.** Confirm an
`rfi-knowledge-hub` tool is in your tool list, or that a ToolSearch for
`rfi-knowledge-hub` returns one. If none is there, do not spawn (each spawn
costs about 15k tokens before it does anything). Tell the user: "The EPLUS
knowledge base connector isn't turned on in this chat. Turn it on from the
Connectors menu, or relaunch the app if it isn't listed." Then offer the
PENDING VERIFICATION shell from
[`reference/degraded.md`](reference/degraded.md).

**Compose the input (200–300 tokens), then spawn the agent** via the
Agent tool (`eplus-rfis-submittals:rfi-researcher`):

- RFI number and project code (from Step 1)
- csi_section, if known
- the question in one sentence
- extracted nouns: equipment, materials, systems, standards bodies — the
  words a spec writer or submittal title would use; no intent phrasing
  ("spec requirements", "precedent"), no project names, no CSI numbers.
  The database's matcher is literal: it matches these words against
  document labels, so intent words and project names poison the search.
- any named authority: spec section ("27 05 26 part 2.4"), RFI number,
  device/part number — the agent goes direct on those instead of searching
- spec_version: `latest` unless the user asks otherwise
- mode: `determination` | `precedent` | `changed-between-versions`

Example input:

    RFI: 118  project_id: PROJECT_A  csi_section: 26 05 00
    Question: Does the IDF rack circuit need to be UPS-backed?
    Nouns: IDF rack dedicated circuit UPS receptacle power
    Authority: none named  spec_version: latest  mode: determination

**Read the brief's `Status` before drafting:**

- `grounded` → draft (Step 3) from the Findings and Verbatim clauses
  only. Cite only clauses listed under Verbatim clauses, with the source
  path and version the brief gives. Nothing the brief did not confirm
  goes into a citation.
- `keyword-miss` → the database was reached but nothing matched. If the
  brief's Next step proposes a query, resume the same agent with it (one
  more run). If that also misses, tell the user what was searched and
  ask for a different angle or a named source — do not draft a
  determination.
- `degraded` → the database could not be reached or returned no real
  content (the researcher already tried the direct tools). Read
  [`reference/degraded.md`](reference/degraded.md) and follow it: the
  PENDING VERIFICATION shell. Never fill the gap
  from memory.

**Resume or spawn anew.** A revision that needs new technical
substance (a different determination, new clauses, changed scope)
resumes the same researcher with the delta — it already holds the
sources. A new RFI, a different project, or a changed-between-versions
question on the same RFI gets a fresh agent with a fresh budget. If the
agent cannot be resumed (no SendMessage tool, or the resume errors), spawn
a fresh researcher with the delta plus the previous brief's Queries run and
Verbatim clause paths as named authority, so it goes straight to the
direct path.

**Batches.** N RFIs = one researcher per RFI, at most 3 running at once;
launch them together, then draft each RFI in this thread, one at a
time. Never one agent for several RFIs — the
budget and the brief are per question — and never a second agent for a
single follow-up lookup on an RFI that already has one: resume it. Each
spawn costs about 15k tokens before it does anything (measured 2026-09-03),
so the unit of delegation is the RFI, never the lookup.

**If the spawn fails** (agent not found, model alias blocked, Agent tool
unavailable), tell the user in one line what failed and STOP. Do not
research inline and do not draft: the user decides whether to fix the
session or proceed without the database.

### Step 3 — Synthesis & draft generation

Draft from the researcher's brief (Findings and Verbatim clauses only) a
formal, professional engineering RFI response following EPLUS standards:

- Give a direct, unambiguous determination
- Cite the relevant specification clauses and/or codebook sections
  (TIA/NEC) listed under the brief's Verbatim clauses, with the source path
  and version it gives — never cite from memory
- Name the project of any cited clause that is not this RFI's project
- A prior EPLUS response may be named as precedent, never cited as the
  requirement
- Note any assumptions, exclusions, or items requiring field verification

**House response format — write to it from the first draft.** These
responses are not letters. They get typed into an RFI response field, or
into the red ENGINEERING PLUS COMMENTS box beneath the review stamp on a
submittal, where they render as 6pt text in a box about 286 pt wide. That
box is the real constraint on length.

- **Two to four sentences per response.** Determination first, then the
  reason, then any action required of the contractor.
- No letterhead, salutation, or closing paragraph. No restated question or
  preamble before the answer.
- Multiple questions get numbered responses, each self-contained.
- Where a response will be stamped onto a drawing, keep the whole comment
  block to roughly 25 lines at that width — beyond that it stops fitting
  next to the stamp.
- Citations stay in their own section beneath the responses, not woven into
  the sentences.

Writing long and cutting back wastes a review cycle. Write short first; the
user can always ask for more. This is the default format: a user's own
format, from the conversation or memory, replaces it.

By default the chat shows the RFI number and project as a one-line header,
then the numbered responses (determination first), then the numbered
citations section referencing the exact clauses the lookup returned. Change
or drop sections the user does not want.

**The markdown response in the chat is always the source of truth.** If a
docx is produced, it is built FROM this markdown.

**The response always appears in the chat.** Write the full response as
ordinary message text, never only in thinking and never only in a file.

Then, depending on what you know about this user:

- **They want Word** (said so here, attached a docx template to match, or
  memory says so): load the docx skill if one is available and follow it to
  build a .docx from the markdown. Apply EPLUS branding per the
  `eplus-branding` skill (portable fonts — RFI responses get issued as PDFs
  and reopened in Bluebeam). Present the file when done (`present_files`
  where that tool exists, otherwise by path). If no docx skill or
  file-creation tools are available, say so.
- **They want it stamped** (said so here, or memory says stamp every time):
  follow "Handing off to the stamp" below, and ask which stamp.
- **They want it in the chat** (said so here, or memory says so): stop there.
- **The RFI or submittal came as a PDF and memory says offer each time, or
  says nothing yet:** end with one plain line such as "Want me to stamp the
  PDF with this response? If so, which stamp?" Do not use `AskUserQuestion`
  for it. Save to memory only which of the three the user wants (stamp
  every time, offer each time, never offer); a single "no" for one RFI is
  not a "never". Never save which stamp they chose.
- **You don't know yet and there is no PDF:** stop there. Make a Word
  document only if they ask for one.

## Handing off to the stamp

When the response is going onto the RFI or submittal PDF — the user asks to
stamp it, mark it reviewed, or produce an
"EPLUS RESPONSE" copy — load the `pdf-stamping` skill in this plugin and
follow it. The accepted response text becomes the ENGINEERING PLUS COMMENTS
block; the disposition stamp is the user's call, never inferred from the
comments or recalled from memory (in a `contract-document-review` run, the
decision basis the user stated is that call). Stamping is desktop-app only.

Build `comments.txt` as `pdf-stamping` step 1 describes: the header line,
then each numbered response as one plain-text line, with no markdown, no RFI
header and no question. Add the citations as one final `Ref:` line only if
`--plan` shows the block still fits.

## Failure protocol

If a researcher brief reports the spec database could not be reached, or the
map tool errors, tell the user in plain language what failed and that no
spec lookup was performed — never silently skip the lookup or fabricate
spec/code citations. Include the verbatim error in a clearly-labeled
technical details section for troubleshooting. Never substitute pre-training
knowledge for a failed lookup.
