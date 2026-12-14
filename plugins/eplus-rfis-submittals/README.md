# eplus-rfis-submittals

Teaches Claude the EPLUS RFI & Submittal processing workflow: get the request
(attached, pasted, or pulled from the CA tracker by number), delegate the
lookup to a research subagent, and draft the response to the house format.
The lookup has two parts: what the specifications and code books **require**,
and what EPLUS **answered before** on the same topic. It also opens an
interactive map of how a topic connects across the knowledge base.

Two **managed connectors** from the desktop bootstrap config carry the data.
This plugin ships no server definition and no credential.

| Connector | Holds | Used for |
|---|---|---|
| `codebook-knowledge-hub` (named `rfi-knowledge-hub` until the rename) | Specifications and code books | Requirement text and citations |
| `ca-tracker` | The RFIs and submittals EPLUS has worked on in Procore and Autodesk ACC, with the responses as submitted and the text of the attached files | Past EPLUS responses, quoted word for word; the item being answered |

## Contents

| Component | Path | Purpose |
|-----------|------|---------|
| Manifest  | [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) | Plugin identity and metadata |
| Skill     | [`skills/rfi/SKILL.md`](skills/rfi/SKILL.md) | Doctrine: get the request -> delegate research -> draft in the chat, adapted to each user through memory |
| Reference | [`skills/rfi/reference/tools.md`](skills/rfi/reference/tools.md) | What each connector holds, and the exact signatures and parameter rules for its tools |
| Reference | [`skills/rfi/reference/map.md`](skills/rfi/reference/map.md) | The interactive knowledge-base map, loaded only when the user wants to see how a topic connects |
| Reference | [`skills/rfi/reference/degraded.md`](skills/rfi/reference/degraded.md) | What to deliver when the spec database or the CA tracker cannot be reached |
| Skill     | [`skills/contract-document-review/SKILL.md`](skills/contract-document-review/SKILL.md) | Folder-based review of RFIs and submittals against the project's own drawings, bulletins and specs: one round of questions, governing-sheet register, delegation by building, citation cross-check, packaging (desktop app only) |
| Skill     | [`skills/pdf-stamping/SKILL.md`](skills/pdf-stamping/SKILL.md) | Apply the firm's Bluebeam review stamps and the ENGINEERING PLUS COMMENTS box to a submittal, as live annotations (desktop app only) |
| Agent     | [`agents/rfi-researcher.md`](agents/rfi-researcher.md) | Sonnet research subagent: runs every spec-database and past-response lookup in its own isolated context under a hard budget and returns a compact evidence brief |
| Hooks     | [`hooks/hooks.json`](hooks/hooks.json) | Export-log echo of the researcher's brief; a single PowerShell command with an `EPLUS_NO_*` escape hatch |
| Scripts   | [`scripts/show-researcher-final.ps1`](scripts/show-researcher-final.ps1) | The hook body (Windows host, PowerShell 5.1, ASCII, always exit 0) |

## Research delegation

The main conversation never calls the spec database read tools or the
past-response search itself. Step 2 of the `rfi` skill composes a 200–300
token input (RFI id, project, CSI section, the question in one sentence,
extracted nouns, any named authority, spec version, mode) and hands it to
`rfi-researcher`, which runs on Sonnet in an isolated context under a hard
budget:

- spec database: at most 3 discovery queries and 4 direct reads;
- CA tracker: at most 3 searches and 4 reads, plus one project and one item
  lookup;
- 10 local file operations.

It returns a brief of at most 600 words with fixed lines and headings:
`Status` for the spec database (grounded | keyword-miss | degraded | not-run),
`Precedent` for the CA tracker (found | none | unavailable | not-run),
`Findings`, `Verbatim clauses` (each confirmed with `read_source` and cited by
path, version, and offset), `Past EPLUS responses` (each read with `get_item`
or `read_attachment` and quoted exactly, with project, item number, date and
author), `Queries run`, `Next step`. Only the brief enters the main thread.
The agent never drafts, never proposes a disposition, and cannot call
`commit_approved_rfi`, `trigger_sync` or `get_attachment_links` (they are in
its `disallowedTools`).

Modes: `determination` (both sources, the default), `precedent` (CA tracker
only), `changed-between-versions` (spec database only).

One RFI = one agent. Batches run one agent per RFI, at most three at a time,
with drafting sequential in the main thread. If the spawn fails,
the skill stops and tells the user rather than researching inline.

## Past responses and precedent

Submitted RFI and submittal responses reach the CA tracker on their own from
Procore and Autodesk ACC, only once they are actually submitted, never as
drafts. There is nothing for the user to log, and this plugin does not call
`commit_approved_rfi`.

How the plugin uses them:

- **Quoted exactly.** The researcher reads the response text, or the comment
  block on the stamped PDF, and copies it. A search snippet is never the
  quote.
- **Precedent, never the requirement.** Past responses sit in their own
  Precedent section of the draft, apart from the spec citations, and are never
  cited as what the specification requires.
- **Ours only.** The search keeps responses EPLUS wrote and responses that
  mention EPLUS; another firm's answer is not EPLUS precedent. A response
  relayed by someone else is labelled as relayed.
- **Same project in the response, other projects for the engineer.** A prior
  answer on the same project or campus may be referenced in the response by
  its RFI number. A prior answer on another project shapes the draft and is
  shown to the user, but is not named in text that goes to the contractor
  unless the user asks.
- **Conflicts go to the user.** Where a past response disagrees with the
  clauses, or two past responses disagree, the skill drafts from the clauses
  and tells the user.

The main thread can also pull the item being answered from the CA tracker by
project and number, so the user does not have to attach it.

## Researcher hook

A `SubagentStop` hook scoped to `^eplus-rfis-submittals:rfi-researcher$`,
appends the researcher's full brief (with a 220-character excerpt header) to
`<session project dir>/<session_id>/subagent-final-messages.log`, the
directory the session exporter zips. On Cowork the brief travels in the
researcher's `SubagentHandback` call and its last plain message is only a
stub such as "Report delivered.", so the hook takes the message of the last
`SubagentHandback` call from the subagent's own transcript and falls back to
`last_assistant_message` only when none is found; the entry header says which
(`source=handback` or `source=last_message`). A real user prompt after a
handback (a resumed researcher) clears it, so a resumed run is not logged with
the previous brief. Parallel researchers retry a locked log briefly instead of
dropping entries. Disable with `EPLUS_NO_RFI_SUBAGENT_ECHO=1`. There is no
`SessionStart` hook and no per-message banner: the fleet is Windows-only and
each hook is one single-launch PowerShell call (`"shell": "powershell"`), so
only this one is wired. The hook exists for forensics only; nothing in the
workflow depends on it.

### Hook wiring notes

The prose that used to sit in a top-level `description` field of
`hooks/hooks.json` lives here. The field is documented as optional for Claude
Code, but it is kept out of the file the app parses because Cowork's tolerance
of it is unverified.

- **One single-PowerShell hook** (the EPLUS fleet is Windows-only and the app
  runs hooks on the Windows host, in Cowork and, since the desktop release of
  2026-09-11, in Chat-tab sessions too; no sh half, no SessionStart).
  `SubagentStop` scoped to `^eplus-rfis-submittals:rfi-researcher$` (plugin
  agents report the plugin-scoped `agent_type`, so the matcher is anchored):
  `scripts/show-researcher-final.ps1` appends the researcher's full evidence
  brief, with a 220-character excerpt header, to
  `<session project dir>/<session_id>/subagent-final-messages.log`, the
  directory the session exporter zips. No `displayContent` banner: that needs
  a `MessageDisplay` drain firing on every message, which this plugin does not
  wire. Disable with `EPLUS_NO_RFI_SUBAGENT_ECHO=1`.
- **Form.** `show-researcher-final.ps1` reads stdin as UTF-8 bytes, because
  the hook console code page on the seats (IBM437) mangles non-ASCII text in
  a brief, and appends the log as UTF-8 without a BOM. It never
  emits `additionalContext` or `decision` on `SubagentStop`, and always exits 0.
  The entry uses `"shell": "powershell"`
  with a direct `& "${CLAUDE_PLUGIN_ROOT}\scripts\<name>.ps1"` call, adopted
  2026-09-03 after a field A/B in the same export: the app's own PowerShell
  runs the script in one process (540 ms measured) instead of launching a
  second `powershell.exe` (907 ms). The single-launch form is the standard for
  this catalog.

## Reviews against a Contract Document set

When the evidence is a folder rather than the knowledge base (IFC drawing sets
per building, drawing bulletins, a shared specification set, dozens of
submittal packages), the `rfi` skill hands off to `contract-document-review`.
It carries the review rules a user otherwise has to type into the prompt
(what counts as a Contract Document, bulletin precedence, conflicts go to the
Engineer of Record, product data vs shop drawing criteria, the stamp decision
basis) and adds two controls from a 2026-09-13 field session, where a review
cited tag numbers from an equipment list a bulletin had replaced:

- **Governing-sheet register first.** Before any analysis, bulletins are found
  by title block and revision list (not file name) and every sheet is mapped
  to the document that governs it. Worker prompts cite the register.
- **Citation cross-check before packaging.** Every sheet, tag and model cited
  in a comment is checked against the governing list; nothing is stamped while
  a mismatch is open.

Findings come back from one worker per building, the main thread reconciles
them into a single `FINAL_CONTENT.md`, and every stamp and Word document is
built from that file, so revisions rebuild rather than patch.

## Knowledge-base map

`show_rfi_graph` (a spec database tool) opens an interactive graph inline in
the chat (an MCP App; Claude Desktop and claude.ai render it, other hosts show
only the text summary): the spec sections and code books that mention a topic,
how they connect, and the concepts they share. Claude never sees the graph,
only counts, up to five top documents and the themes, and writes one to three
sentences to orient the user. The `rfi` skill calls it from the main thread
when the user wants to see, map or explore a topic, with a 1–3 word query; a
written answer still goes through the researcher.

Past RFIs and submittals are no longer in the knowledge base, so the map no
longer shows them once it has been rebuilt. "How did we answer this across
projects" is the past-response search, not the map.

The user explores on their own: clicking a document shows its project and the
passages that mention the topic, "Expand neighbours" grows the graph in place,
and nothing in the widget posts to the chat. A selection reaches Claude only as
a silent context line naming the node; if the user then asks about "that one",
the skill sends `rfi-researcher` on Haiku straight to that document.
`rfi_graph_data` and `rfi_graph_expand` are the widget's own helpers
(`visibility: ["app"]`), hidden from the model.

Claude Desktop caches the widget: after a widget update, testers need a full
quit and relaunch.

## Memory

The skills keep notes on how each user works: how they hand over work, where
their files live, how they edit responses, and chat or Word preferences. Notes
are saved without asking. Technical values are not saved,
because they differ between drawing sets, and memory never replaces a lookup
or appears in a citation.

## Stamping submittals and RFIs

When an RFI or submittal arrives as a PDF, the draft ends with one plain line
offering to stamp it, unless memory says otherwise. Memory records one of
three preferences: stamp every time, offer each time, or never offer. The
stamp itself is chosen each time.

`skills/pdf-stamping` produces an `EPLUS RESPONSE - <file>.pdf` reference copy
carrying **live** annotations — a `/Stamp` annot with the firm's artwork and a
`/FreeText` comment block — so the reviewer can adjust them in Bluebeam before
issuing. Geometry matches an issued response: the review stamp at 286 pt wide,
the comment box the same width 5 pt beneath it, Helvetica 6pt text. Comments
are house red by default; `--comment-color <hex>` sets the text and border
colour without touching the stamp. `--batch manifest.json` stamps many
submittals in one process (plan the whole batch with `--plan`, resume a
cut-off run with `--skip-existing`), writing one JSON result line per job.

Eight stamps ship with the skill in [`skills/pdf-stamping/stamps`](skills/pdf-stamping/stamps),
in two classes the script refuses to interchange:

| Class | Names | Applied to |
|---|---|---|
| Review stamp (`--stamp`) | Exceptions As Noted · No Exception · Rejected (Resubmit) · Review Required · For Record · For Information Only | one page |
| Watermark (`--watermark`) | Draft · For Reference Only | every page |

Placement is planned before anything is written (`--plan` reports ranked
candidates with the ink each would cover); if nothing sits on blank paper the
skill tries the other pages, then asks rather than covering the drawing. The
script never overwrites an existing output without `--overwrite`, normalises
rotated pages in the stamped copy, and saves atomically. Requires PyMuPDF and
the desktop sandbox — **desktop app only**, and the stamps are controlled
documents that must not be edited in place.

## Connector tools

Full signatures are in [`skills/rfi/reference/tools.md`](skills/rfi/reference/tools.md).

**Spec database, server name `codebook-knowledge-hub`** (formerly
`rfi-knowledge-hub`):

1. `query_hermes_rfi(query, project_id="default", csi_section=None)` —
   discovery search over the knowledge graph; returns a synthesized context
   report. Researcher only.
2. `list_sources(category=None, project=None, pattern=None, spec_version=None, max_results=100)`
   — browses the corpus file listing (categories: codebooks, specifications).
   Researcher only.
3. `read_source(src, offset=0, max_chars=20000)` — the verbatim text of one
   document, with paging and the file's spec `version`. Researcher only.
4. `grep_corpus(pattern, category=None, project=None, spec_version=None, max_hits=20)`
   — exact keyword/phrase/regex search across the raw corpus. Researcher only.
5. `show_rfi_graph(query, project_id=None)` — opens the knowledge-base map.
   Main thread only.

`commit_approved_rfi`, `get_tracker_stats` and `download_tracker` may still
exist on that server; this plugin calls none of them.

**CA tracker, server name `ca-tracker`:**

1. `search_responses(query, project=None, item_type=None, spec_section=None, eplus="any", match_in="any", state="All", ...)`
   — text search over responses, questions and attached files. Researcher
   only.
2. `get_item(intake_key, view="full" | "responses", eplus_only=false)` — one
   item; `view="responses"` returns the exact response texts. Researcher for
   precedent, main thread for the item being answered.
3. `read_attachment(intake_key, attachment_id, page_start=1, page_end=2)` —
   the text and markup comments of one file, with the pages that carry EPLUS
   text. Same callers.
4. `list_projects`, `list_items`, `list_changes`, `server_info` — finding an
   item and answering questions about the tracker. Main thread.
5. `get_attachment_links` and `trigger_sync` — only when the user asks.

The servers' tool lists grow over time; the skill does not depend on a count.

## Connector configuration

Both servers are delivered to every seat as **managed connectors** from the
desktop bootstrap config. Nothing in this repository configures them: the
plugin ships no `.mcp.json`, and no endpoint, port, or token lives here. Three
requirements on the bootstrap side:

- the spec server's name must be exactly `codebook-knowledge-hub` (the old name
  `rfi-knowledge-hub` is still accepted for one release), and the tracker
  server's name exactly `ca-tracker`, so the tool names the skill and the
  agent allowlist rely on hold. A connector added by hand under another name
  works in the main thread but not in the researcher, whose tools are listed
  by exact name;
- the spec server's `toolPolicy` should allow `query_hermes_rfi`,
  `list_sources`, `read_source`, `grep_corpus` and `show_rfi_graph`;
- the tracker server's `toolPolicy` should allow `search_responses`,
  `get_item`, `read_attachment`, `list_projects`, `list_items`,
  `list_changes`, `server_info` and `get_skills`. Without it every call shows
  an approval card on first use. `get_attachment_links` (it returns permanent
  download links) and `trigger_sync` stay unlisted.

## Tool naming

With the managed connectors the tools appear as
`mcp__codebook-knowledge-hub__<tool>` and `mcp__ca-tracker__<tool>`. The
agent's allowlist and the skill also accept `mcp__rfi-knowledge-hub__<tool>`
for seats that have not picked up the rename; that form is removed in the
release after the rename is complete. The plugin-bundled form
(`mcp__plugin_eplus-rfis-submittals_...`) is no longer listed: the plugin has
not bundled a server since 2026-09.

## Versioning

Explicit semver in `plugin.json` — bump `version` whenever a change
should reach installed machines.

## Changelog

- **0.6.0 (2026-12-14):** Precedent from the CA tracker. The researcher now looks up what EPLUS answered before (`ca-tracker`: `search_responses`, `get_item`, `read_attachment`) alongside the spec lookup, and quotes it word for word in a separate Precedent section. The spec connector is renamed `codebook-knowledge-hub` (the old name still works for one release). The item being answered can be pulled from the CA tracker by project and number. Removed: the tracker workbook tools and the plugin-bundled tool-name form.
- **0.5.1 (2026-12-01):** Retired the manual response-logging step: submitted responses are captured automatically by the CA tracker pipeline.

## Installation

Delivered to every seat by the bootstrap marketplace (`auto_install`). On a
dev box with the Claude Code CLI:

```bash
claude plugin install eplus-rfis-submittals@eplus-claude-plugins
```

Verify: the skills list shows `rfi`, `contract-document-review` and `pdf-stamping`, the agent list shows
`eplus-rfis-submittals:rfi-researcher`, and with the `codebook-knowledge-hub`
and `ca-tracker` connectors active, asking Claude to "review this RFI and draft
a response" delegates the lookup to the researcher instead of answering from
memory, "have we answered this before" returns past EPLUS responses quoted
exactly, and "map everything we have on ductbanks" opens the knowledge-base
map.

For stamping, in a desktop-app session with `pymupdf` installed (`$S` is the
skill path given in the pdf-stamping skill's Setup):

```bash
python3 "$S/scripts/inspect_stamp.py" "$S/stamps/No Exception.pdf"
```

should report `class: review stamp`, `artwork lives in: ANNOTATIONS`, and a
215 x 108 pt ink bbox.
