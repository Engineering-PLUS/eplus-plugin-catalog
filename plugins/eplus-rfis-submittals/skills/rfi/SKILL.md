---
name: rfi
description: Draft a spec-backed RFI or submittal response, find how EPLUS answered the same question before, and map how a topic connects across the EPLUS knowledge base.
when_to_use: Use this skill whenever a task involves RFIs (Requests for Information), submittals, submittal review, RFI response drafting, spec clause lookups, CSI division/section questions, how EPLUS answered something before, pulling an RFI or submittal from the CA tracker, seeing or mapping how a topic connects across documents, or any codebook-knowledge-hub (formerly rfi-knowledge-hub) or ca-tracker tool. Typical requests - "answer RFI 1514", "draft a response to this RFI", "what does the spec say about the IDF rack circuit", "has this come up before", "how did we answer this on Building A", "map everything we have on ductbanks". Always load it before calling any of those tools. When the RFIs or submittals are to be reviewed against the project's own drawings, bulletins, and specifications in a connected folder, load contract-document-review as well; it carries that workflow.
argument-hint: <RFI text, attached document reference, or instructions — e.g. "review this request and draft a response">
---

# EPLUS RFI & Submittal workflow

Rules for processing RFIs and submittals with two **managed connectors** from
the desktop bootstrap config. This plugin bundles no server definition and no
token.

| Connector | Holds | Answers | Tools appear as |
|---|---|---|---|
| `codebook-knowledge-hub` (named `rfi-knowledge-hub` until the rename) | Specifications and code books | What is **required** | `mcp__codebook-knowledge-hub__<tool>`, or `mcp__rfi-knowledge-hub__<tool>` on a seat not yet renamed |
| `ca-tracker` | The RFIs and submittals EPLUS has worked on in Procore and Autodesk ACC, with the responses as submitted and the attached files | What EPLUS **answered before**, and the item being answered | `mcp__ca-tracker__<tool>` |

Same rules whichever name the spec connector has.

When invoked as a slash command, process the following request through
the workflow below:

$ARGUMENTS

When triggered automatically (no slash command), apply the same
workflow to the RFI/submittal request in the conversation.

## Which workflow

- **A question to answer** (one RFI, a few RFIs, a spec lookup, "have we
  answered this before"): this skill, Steps 1–3.
- **A question about the tracker itself** (what is open, what is in EPLUS
  court, what is overdue, what changed this week): see "Tracker questions"
  below. No research, no draft.
- **Seeing how a topic connects** (show, map, visualize or explore it across
  documents), or the user refers to something they selected in a map: read
  [`reference/map.md`](reference/map.md). No research, no draft, unless the
  user also wants a written answer.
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

- Never invent an RFI number, a clause, a citation, or a past response. Cite
  only what was read from the spec database, the CA tracker, or the project's
  own documents.
- **A past response is precedent, never the requirement.** Quote it exactly,
  name its project and item number, and keep it apart from the spec citations.
- Keep backend terms out of anything the user sees (see below).
- Always show the response as visible text in the chat. Thinking is
  invisible to the user, so a response that exists only there has not been
  delivered.

## How this user works (memory)

Keep notes on how this user works, so they never have to teach you the
same thing twice. Save and update them as you go, without asking and
without announcing it. Follow what is already there. Worth saving:

- How they hand over work: what they attach, what they paste, whether they
  name the item and expect it pulled from the CA tracker, how they state
  EPLUS's position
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
Never save the text of a past response: it is read from the CA tracker every
time.

Memory is context, never evidence. It does not replace a lookup, and
nothing recalled from it goes into a citation. If no memory tool is
available, carry on without it.

## User-facing language

In anything the user sees — AskUserQuestion text, draft documents,
status messages, reminders — say "the spec database" or "the EPLUS knowledge
base" for specifications and code books, and "the CA tracker" for RFIs,
submittals and past responses. Never "Hermes," "Graph-RAG," "MCP," "mirror,"
"stub," raw tool names, or an item's internal key (`procore|...`). Name an
item by its project and number.
When reporting failures, lead with a plain-language explanation;
include the verbatim error in a clearly-labeled technical details
section rather than as the message itself.

## Available tools

Exact signatures and parameter rules are in
[`reference/tools.md`](reference/tools.md). Who calls what:

| Tool | Connector | Called by |
|---|---|---|
| `query_hermes_rfi`, `list_sources`, `read_source`, `grep_corpus` | spec database | the `rfi-researcher` agent only (Step 2) |
| `search_responses` | CA tracker | the `rfi-researcher` agent only (Step 2) |
| `list_projects`, `list_items`, `get_item`, `read_attachment` | CA tracker | the main thread, for **the item being answered** (Step 1) and for tracker questions; the researcher, to read the past responses it found |
| `list_changes`, `server_info` | CA tracker | the main thread, for tracker questions |
| `show_rfi_graph` | spec database | the main thread, for the map |

**Do not call** `commit_approved_rfi`: submitted responses reach the CA
tracker on their own from Procore and ACC, only once they are actually
submitted, never as drafts. There is nothing for the user to log. **Do not
call** `get_attachment_links` unless the user asks for a download link, and
then give the link to that user only. **Do not call** `trigger_sync` unless
the user says an item that arrived minutes ago is missing. The CA tracker is
read-only: never say a response was submitted, uploaded or stamped in Procore
or ACC.

## The workflow

### Step 1 — Get the request and take it apart

**If the user attached or pasted the RFI or submittal**, work from that.

**If the user named it instead** ("answer RFI 1605 on Building A"), pull it
from the CA tracker in the main thread:

1. `list_projects(search="<project name or code>")` when you do not have the
   project's code.
2. `list_items(project_id="<code>", number="<number>", state="All", limit=5)`
   to find the item. More than one match: show the candidates and ask.
3. `get_item(intake_key)` for the question, the responses so far and the list
   of attached files.
4. `read_attachment` only for a file the question depends on and that is
   short. It returns two pages unless you ask for more; for a long package,
   ask the user which sheet or section matters.

If the connector is not there, or the item is not found, say so plainly and
ask the user to attach or paste it.

Identify the key engineering attributes:

- Project: the project as printed on the RFI or as the CA tracker names it
  (its code when it has one). Never `"default"`.
- RFI number: the number as printed, leading zeros kept, without an `RFI-` or
  `#` prefix
- CSI division/section (e.g., `26 05 00`)
- Specific equipment/materials involved
- The core technical question being asked
- Whether it is already answered: if the CA tracker shows an EPLUS response on
  this same item, tell the user before drafting another one.

**Capture the project here.** If neither the document nor the conversation
gives the project, ask for it before the lookup: it scopes the spec search. If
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
`rfi-researcher` agent brings back.

**Run the lookup on every RFI**, including a response that only captures
the Owner's position or accepts a change, unless the user says to skip it.
If it finds nothing, the response says so. A memory note that a project is
missing from the knowledge base is not a reason to skip.

**The spec database read tools and `search_responses` are never called
inline in the main thread.** A single discovery report can run thousands of
tokens and stays in this conversation for every later turn; the researcher
(this plugin's agent, on Sonnet) does the lookups in its own isolated context
under a hard budget and returns a brief of at most 600 words. Only the brief
enters this thread.

**Check the connectors before the first spawn in a session.** Confirm a tool
from each connector is in your tool list, or that a ToolSearch for
`codebook-knowledge-hub` (or `rfi-knowledge-hub`) and one for `ca-tracker`
returns one.

- Both there: spawn with mode `determination`.
- Only the spec database: spawn; tell the user that past EPLUS responses
  could not be checked because the CA tracker connector isn't turned on.
- Only the CA tracker: spawn with mode `precedent`; tell the user the spec
  lookup was not performed, and follow
  [`reference/degraded.md`](reference/degraded.md) for the spec side.
- Neither: do not spawn (each spawn costs about 15k tokens before it does
  anything). Tell the user: "The EPLUS knowledge base and CA tracker
  connectors aren't turned on in this chat. Turn them on from the Connectors
  menu, or relaunch the app if they aren't listed." Then offer the PENDING
  VERIFICATION shell from [`reference/degraded.md`](reference/degraded.md).

**Compose the input (200–300 tokens), then spawn the agent** via the
Agent tool (`eplus-rfis-submittals:rfi-researcher`):

- RFI number and project (from Step 1)
- csi_section, if known
- the question in one sentence
- extracted nouns: equipment, materials, systems, standards bodies — the
  words a spec writer, a submittal title or a past response would use; no
  intent phrasing ("spec requirements", "precedent"), no project names, no
  CSI numbers. Both searches are literal, so intent words and project names
  poison them. Put the two or three most distinctive nouns first: the
  researcher uses those for the past-response search.
- any named authority: spec section ("27 05 26 part 2.4"), RFI number,
  device/part number — the agent goes direct on those instead of searching
- spec_version: `latest` unless the user asks otherwise
- mode: `determination` | `precedent` | `changed-between-versions`

Example input:

    RFI: 118  project: PROJECT_A  csi_section: 26 05 00
    Question: Does the IDF rack circuit need to be UPS-backed?
    Nouns: IDF rack UPS dedicated circuit receptacle power
    Authority: none named  spec_version: latest  mode: determination

**Read the brief's `Status` and `Precedent` lines before drafting.**

`Status` is the spec database:

- `grounded` → the requirement is established. Cite only clauses listed under
  Verbatim clauses, with the source path and version the brief gives.
- `keyword-miss` → the database was reached but nothing matched. If the
  brief's Next step proposes a query, resume the same agent with it (one
  more run).
- `degraded` → the database could not be reached. Read
  [`reference/degraded.md`](reference/degraded.md). Never fill the gap from
  memory.
- `not-run` → the mode did not include it.

`Precedent` is the CA tracker:

- `found` → Past EPLUS responses lists what EPLUS said, word for word.
- `none` → searched, nothing matched. Say so in one line; it is not a failure.
- `unavailable` → the CA tracker could not be reached. Say so; do not imply
  that no precedent exists.
- `not-run` → the mode did not include it.

What you may draft from each combination:

| Status | Precedent | Draft |
|---|---|---|
| `grounded` | `found` | A determination from the clauses, checked against the past responses (Step 3) |
| `grounded` | `none` or `unavailable` | A determination from the clauses |
| `keyword-miss` | `found` | A response that follows the past EPLUS response, marked plainly as based on a prior EPLUS response with no spec clause found, for the engineer to confirm |
| `keyword-miss` | `none` | No determination. Tell the user what was searched and ask for a different angle or a named source |
| `degraded` | any | The PENDING VERIFICATION shell; past responses, if found, are shown beside it |

**Resume or spawn anew.** A revision that needs new technical
substance (a different determination, new clauses, changed scope)
resumes the same researcher with the delta — it already holds the
sources. A new RFI, a different project, or a changed-between-versions
question on the same RFI gets a fresh agent with a fresh budget. If the
agent cannot be resumed (no SendMessage tool, or the resume errors), spawn
a fresh researcher with the delta plus the previous brief's Queries run,
Verbatim clause paths and past-response `ref:` values as named authority, so
it goes straight to the direct path.

**The full text of a past response.** The brief quotes up to 80 words. When
the user wants all of it, call `get_item(intake_key, view="responses",
eplus_only=true)` in the main thread with the key from the brief's `ref:`,
and show the text exactly as returned. For a `file:` ref, `read_attachment`
on that page.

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
session or proceed without the lookup.

### Step 3 — Synthesis & draft generation

Draft from the researcher's brief (Findings, Verbatim clauses and Past EPLUS
responses only) a formal, professional engineering RFI response following
EPLUS standards:

- Give a direct, unambiguous determination
- Cite the relevant specification clauses and/or codebook sections
  (TIA/NEC) listed under the brief's Verbatim clauses, with the source path
  and version it gives — never cite from memory
- Name the project of any cited clause that is not this RFI's project
- Note any assumptions, exclusions, or items requiring field verification

**Using what EPLUS said before.** Consistency with our own earlier answers is
the point of the precedent check.

- **It agrees with the clauses:** draft the same direction. Where the past
  response is on this same project or campus, the response may say so the way
  EPLUS does ("consistent with the direction issued in RFI 412").
- **It is on another project:** use it to shape the answer and show it to the
  user, but do not name another project or quote its response in the text
  that goes to the contractor unless the user asks. Different owners and
  different specifications sit behind it.
- **It disagrees with the clauses, or two past responses disagree:** do not
  pick one silently. Draft from the clauses, and put the conflict in front of
  the user in one or two plain sentences before the response. The engineer
  decides.
- **It was relayed by someone else** (the brief says "relayed by"): treat it
  as a lead on EPLUS's position, and say who entered it.
- **It is old or the specification has changed since:** say so. The date is
  in the brief.
- Never cite a past response as the requirement, and never put one in the
  Citations section.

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

By default the chat shows, in this order:

1. The RFI number and project as a one-line header.
2. The numbered responses, determination first.
3. **Citations**: the numbered spec and code clauses the lookup returned.
4. **Precedent (for your review, not part of the response)**: each past EPLUS
   response from the brief, as project, item and number, date, who wrote it,
   and the quote exactly as given. Leave the section out when there is none,
   and say in one line whether none was found or the CA tracker could not be
   checked.

Change or drop sections the user does not want. The Precedent section never
goes into a Word document or onto a stamp unless the user asks.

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

## Tracker questions

When the user asks about the tracker itself, not for an answer to an RFI,
call the CA tracker from the main thread and keep the results small:

- Counts first: `list_items(..., summary=true)` before listing rows.
- Narrow on the server: `project_id` (the code works), `number`,
  `eplus_in_court=true`, `overdue_only=true`, `state`, the date filters.
  `limit` of 10 to 25.
- What changed: `list_changes(since="7d", summary=true)`, then one
  `event_type`.
- `state` (Open or Closed) is the same across every GC; `status` is the GC's
  own wording.

The connector carries its own short playbooks; `get_skills` lists them. Where
one of them describes drafting a response, this skill governs instead.

## Handing off to the stamp

When the response is going onto the RFI or submittal PDF — the user asks to
stamp it, mark it reviewed, or produce an
"EPLUS RESPONSE" copy — load the `pdf-stamping` skill in this plugin and
follow it. The accepted response text becomes the ENGINEERING PLUS COMMENTS
block; the disposition stamp is the user's call, never inferred from the
comments or recalled from memory (in a `contract-document-review` run, the
decision basis the user stated is that call). Stamping is desktop-app only.
The stamp goes on the user's own copy of the PDF, never on a file in the CA
tracker.

Build `comments.txt` as `pdf-stamping` step 1 describes: the header line,
then each numbered response as one plain-text line, with no markdown, no RFI
header and no question. Add the citations as one final `Ref:` line only if
`--plan` shows the block still fits. The Precedent section is never part of
`comments.txt`.

## Failure protocol

If a researcher brief reports the spec database or the CA tracker could not be
reached, or the map tool errors, tell the user in plain language what failed
and which lookup was not performed — never silently skip a lookup or fabricate
spec/code citations or past responses. Include the verbatim error in a
clearly-labeled technical details section for troubleshooting. Never
substitute pre-training knowledge for a failed lookup, and never present the
result of one source as if it covered the other.
