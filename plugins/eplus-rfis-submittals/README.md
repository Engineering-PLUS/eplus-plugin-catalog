# eplus-rfis-submittals

Teaches Claude the EPLUS RFI & Submittal processing workflow: deconstruct
the request, delegate the spec lookup to a research subagent, and draft the
response to the house format. It also opens an interactive map of how a topic
connects across the knowledge base. The knowledge
base holds 82,000+ pages of extracted AEC technical documents (Core & Shell
specs, program-specific documentation, product submittals, historical RFIs
and submitted responses, and TIA/NEC codebooks) and is reached through the
`rfi-knowledge-hub` connector, which the desktop bootstrap config delivers as
a **managed connector** — this plugin ships no server definition and no
credential.

## Contents

| Component | Path | Purpose |
|-----------|------|---------|
| Manifest  | [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) | Plugin identity and metadata |
| Skill     | [`skills/rfi/SKILL.md`](skills/rfi/SKILL.md) | Doctrine: deconstruct -> delegate research -> draft in the chat, adapted to each user through memory |
| Reference | [`skills/rfi/reference/tools.md`](skills/rfi/reference/tools.md) | The knowledge base behind the connector, and the exact signatures and parameter rules for its tools |
| Reference | [`skills/rfi/reference/map.md`](skills/rfi/reference/map.md) | The interactive knowledge-base map, loaded only when the user wants to see how a topic connects |
| Reference | [`skills/rfi/reference/degraded.md`](skills/rfi/reference/degraded.md) | The PENDING VERIFICATION shell when the spec database cannot be reached |
| Skill     | [`skills/contract-document-review/SKILL.md`](skills/contract-document-review/SKILL.md) | Folder-based review of RFIs and submittals against the project's own drawings, bulletins and specs: one round of questions, governing-sheet register, delegation by building, citation cross-check, packaging (desktop app only) |
| Skill     | [`skills/pdf-stamping/SKILL.md`](skills/pdf-stamping/SKILL.md) | Apply the firm's Bluebeam review stamps and the ENGINEERING PLUS COMMENTS box to a submittal, as live annotations (desktop app only) |
| Agent     | [`agents/rfi-researcher.md`](agents/rfi-researcher.md) | Sonnet research subagent: runs every spec-database lookup in its own isolated context under a hard budget and returns a compact evidence brief |
| Hooks     | [`hooks/hooks.json`](hooks/hooks.json) | Export-log echo of the researcher's brief; a single PowerShell command with an `EPLUS_NO_*` escape hatch |
| Scripts   | [`scripts/show-researcher-final.ps1`](scripts/show-researcher-final.ps1) | The hook body (Windows host, PowerShell 5.1, ASCII, always exit 0) |

## Research delegation

The main conversation never calls the four read tools itself. Step 2 of the
`rfi` skill composes a 200–300 token input (RFI id, project, CSI section, the
question in one sentence, extracted nouns, any named authority, spec version,
mode) and hands it to `rfi-researcher`, which runs on Sonnet in an isolated
context. The agent works under a hard budget — at most 3 discovery queries,
4 direct corpus reads, 10 local file operations — and returns a brief of at
most 400 words with fixed headings: `Status` (grounded | keyword-miss |
degraded), `Findings`, `Verbatim clauses` (each confirmed with `read_source`
and cited by path, version, and offset), `Queries run`, `Next step`. Only the
brief enters the main thread; the multi-thousand-token reports stay in the
subagent. The agent never drafts, never proposes a disposition, and cannot
call `commit_approved_rfi` (it is in its `disallowedTools`).

One RFI = one agent. Batches run one agent per RFI, at most three at a time,
with drafting sequential in the main thread. If the spawn fails,
the skill stops and tells the user rather than researching inline.

## Historical responses

Manual and background response logging from chat (`commit_approved_rfi`) is
retired. Submitted RFI and submittal responses are captured automatically by
the CA tracker pipeline from Procore / ACC notification emails — only
responses that were actually submitted, never drafts — so there is nothing
for the user to log. Captured responses are published to:

- Hermes: `/home/azureuser/rfi_engine/responses/<Client>/<Project Alias>/<Submittals|RFIs>/<Number>/`,
  with an `index.json` at the root nested the same way (the knowledge graph
  ingests from there);
- SharePoint: the `historical-ca-responses` library on the EPLUS CA site;
- CA tracker: a "View response" link per item and a "Responses" sheet.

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

`show_rfi_graph` opens an interactive graph inline in the chat (an MCP App;
Claude Desktop and claude.ai render it, other hosts show only the text
summary): the RFIs, submittals, code books and spec sections that mention a
topic, how they connect, and the concepts they share. Claude never sees the
graph, only counts, up to five top documents and the themes, and writes one to
three sentences to orient the user. The `rfi` skill calls it from the main
thread when the user wants to see, map or explore a topic, with a 1–3 word
query; a written answer still goes through the researcher.

The user explores on their own: clicking a document shows its project and the
passages that mention the topic, "Expand neighbours" grows the graph in place,
and nothing in the widget posts to the chat. A selection reaches Claude only as
a silent context line naming the node; if the user then asks about "that one",
the skill sends `rfi-researcher` on Haiku straight to that document.
`rfi_graph_data` and `rfi_graph_expand` are the widget's own helpers
(`visibility: ["app"]`), hidden from the model.

The graph is built from the graphify snapshot of the corpus, so newly
submitted responses captured automatically from Procore / ACC appear after
ingestion and a rebuild (the server reloads it without a restart). Claude
Desktop caches the widget: after a widget update, testers need a full quit
and relaunch.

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

## Connector tools (server name: `rfi-knowledge-hub`)

1. `query_hermes_rfi(query: str, project_id: str = "default", csi_section: Optional[str] = None) -> str`
   — dispatches a discovery search to the knowledge graph and returns a
   synthesized context report. Researcher only.
2. `list_sources(category=None, project=None, pattern=None, spec_version=None, max_results=100) -> ...`
   — browses the corpus file listing (categories: codebooks,
   specifications, rfis_historical, submittals, rfis_approved); returns
   paths usable with `read_source`. Researcher only.
3. `read_source(src, offset=0, max_chars=20000) -> ...`
   — returns the verbatim text of one corpus document, with paging and
   the file's spec `version`, for pulling exact clauses and verifying
   excerpts before citing. Researcher only.
4. `grep_corpus(pattern, category=None, project=None, spec_version=None, max_hits=20) -> ...`
   — exact keyword/phrase/regex search across the raw corpus with
   context lines, for locating a part number, spec clause, or RFI
   number across all projects. Researcher only.
5. `show_rfi_graph(query: str, project_id: Optional[str] = None) -> dict`
   — opens the interactive knowledge-base map inline in the chat and returns
   a short summary (status, counts, top documents, themes). Main thread only.
6. `get_tracker_stats` and `download_tracker` — the CA tracker workbook's
   freshness, and a 10-minute download link. Main thread only, and only when
   the user asks about the tracker.

The server's tool list grows over time; the skill does not depend on a count.
`commit_approved_rfi` may still exist on the MCP server, but this plugin no
longer calls it.

## Connector configuration

The `rfi-knowledge-hub` server is delivered to every seat as a **managed
connector** from the desktop bootstrap config. Nothing in this repository
configures it: the plugin no longer ships a `.mcp.json`, and no endpoint,
port, or token lives here. Two requirements on the bootstrap side:

- the server name must be exactly `rfi-knowledge-hub`, so the tool names the
  skill and the agent allowlist rely on hold;
- its `toolPolicy` should allow the read tools (`query_hermes_rfi`,
  `list_sources`, `read_source`, `grep_corpus`, `show_rfi_graph`,
  `get_tracker_stats`). Without it every call shows an approval card on
  first use. `download_tracker` (it mints a public link) and the map's own
  helpers stay unlisted.

## Tool naming

With the managed connector the tools appear as
`mcp__rfi-knowledge-hub__<tool>`. The bundled form
`mcp__plugin_eplus-rfis-submittals_rfi-knowledge-hub__<tool>` may reappear
if the plugin is ever bundled again; the skill and the agent's allowlist
tolerate both.

## Versioning

Explicit semver in `plugin.json` — bump `version` whenever a change
should reach installed machines.

## Changelog

- **0.5.1 (2026-12-01):** Retired the manual response-logging step: submitted responses are captured automatically by the CA tracker pipeline.

## Installation

Delivered to every seat by the bootstrap marketplace (`auto_install`). On a
dev box with the Claude Code CLI:

```bash
claude plugin install eplus-rfis-submittals@eplus-claude-plugins
```

Verify: the skills list shows `rfi`, `contract-document-review` and `pdf-stamping`, the agent list shows
`eplus-rfis-submittals:rfi-researcher`, and with the `rfi-knowledge-hub`
connector active, asking Claude to "review this RFI and draft a response"
delegates the lookup to the researcher instead of answering from memory, and
"map everything we have on ductbanks" opens the knowledge-base map.

For stamping, in a desktop-app session with `pymupdf` installed (`$S` is the
skill path given in the pdf-stamping skill's Setup):

```bash
python3 "$S/scripts/inspect_stamp.py" "$S/stamps/No Exception.pdf"
```

should report `class: review stamp`, `artwork lives in: ANNOTATIONS`, and a
215 x 108 pt ink bbox.
