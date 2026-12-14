# Tool reference: the spec database and the CA tracker

Exact signatures of the tools this plugin uses on its two managed connectors.
The tool list of either server is not fixed; check the session's tool list
rather than assuming a count.

## 1. The spec database (`codebook-knowledge-hub`)

Tools appear as `mcp__codebook-knowledge-hub__<tool>`. Until a seat picks up
the rename they appear as `mcp__rfi-knowledge-hub__<tool>`; it is the same
server and the same rules.

**What it holds.** Extracted AEC technical documents indexed as a graph:
Core & Shell specifications, program-specific documentation, and the TIA and
NEC code books. It is the only source of requirement text. Past RFIs and
submitted responses are **not** here any more; they are in the CA tracker
(section 2).

**The graph matcher is LITERAL**: it matches query words against node
labels, with no semantic understanding. Query quality lives or dies on
keyword choice: topic nouns that would appear in document titles and spec
language. Intent phrasing ("spec requirements", "clarification on"), project
names, and CSI numbers in the query text seed the search on the wrong nodes
and poison retrieval.

### Read tools (researcher only)

- `query_hermes_rfi(query, project_id="default", csi_section=None)` —
  dispatches a search query to the graph engine and returns a synthesized
  context report. Read-only.
  - `query`: **topic keywords only** — equipment, materials, systems, and
    the technical subject (e.g. `"telecom ductbank fiber routing separation
    outside plant"`). Never put project names, CSI/section numbers, or
    meta-words in it.
  - `project_id`: the project name goes HERE — it biases which documents are
    read. When set, the engine runs a second project-scoped retrieval pass;
    each entry in the response's `sources` is labeled `"pass": "general"` or
    `"pass": "project"`.
  - `csi_section`: the CSI section goes HERE (e.g. `"27 05 26"`).
  - The response's `additional_candidates` lists relevant documents that
    were found but NOT read this time. If the answer looks incomplete, draw
    the next query's keywords from those titles — or read them directly
    with `read_source` — instead of guessing.

**Direct corpus tools — no synthesis models involved, instant.** Prefer these
over `query_hermes_rfi` whenever you already know WHAT document you need; use
the graph query when you need to DISCOVER what exists on a topic.

- `list_sources(category=None, project=None, pattern=None,
  spec_version=None, max_results=100)` — browse the corpus file listing.
  `category`: `codebooks` or `specifications`. `pattern`: case-insensitive
  substring on the path ("270526", "ductbank"). Returns paths usable with
  `read_source`.
- `read_source(src, offset=0, max_chars=20000)` — the exact text of one
  document, verbatim ground truth. Use it to pull a specific spec part or
  clause, to page through a long document (`total_chars` in the response
  tells you when to page), and to VERIFY any excerpt from a query report
  before citing it in a draft.
- `grep_corpus(pattern, category=None, project=None, spec_version=None,
  max_hits=20)` — exact keyword/phrase/regex search across the raw corpus
  with context lines. The fastest way to find every mention of a part
  number, spec clause ("27 05 26-2.4"), or device model.

**Spec versions:** specification files exist as the baseline issue and an
authoritative 2025-08 update. All three direct tools accept `spec_version`:
`"latest"` (the update where one exists — default choice for determinations),
`"baseline"` (the original issue), `"all"` (both — use when the user asks what
changed between versions). `read_source` reports the file's `version` so
citations can name it.

### Map tool (main thread only)

- `show_rfi_graph(query, project_id=None)` — opens an interactive graph of
  the documents that mention a topic inline in the chat. How to use it:
  [`map.md`](map.md).
- `rfi_graph_data`, `rfi_graph_expand` — the widget's own helpers, hidden
  from the model. Never call them.

### Retired on this server

The server may still expose `commit_approved_rfi`, `get_tracker_stats` and
`download_tracker`. This plugin calls none of them: responses are captured on
their own, and the tracker workbook those two tools point at has been replaced
by the CA tracker.

## 2. The CA tracker (`ca-tracker`)

Tools appear as `mcp__ca-tracker__<tool>`. All are read-only towards Procore,
Autodesk ACC and SharePoint.

**What it holds.** Every RFI and submittal on the projects EPLUS is signed in
to in Procore and Autodesk ACC, kept current every half hour or so: the
question, the full response thread with who wrote each entry and when, the
attached files, and the text inside those files including the markup comments
on stamped PDFs. Any EPLUS engineer can read any project in it, whether or not
they are on that GC's portal.

**An item's key** looks like `procore|<project id>|<item id>` or
`autodesk|<project id>|<item id>`. Tools take it as `intake_key`. It is an
internal id: never show it to the user.

**A project's code** is the short name the PMs gave it in the tracker. Any
`project` or `project_id` parameter takes the code or the id.

### Finding what EPLUS answered before (researcher only)

- `search_responses(query, project=None, item_type=None, spec_section=None,
  eplus="any", match_in="any", state="All", date_after=None,
  date_before=None, limit=10, offset=0)` — searches the text of responses,
  questions and attached files.
  - `query`: words, `"quoted phrases"` and `prefix*`. **Every word must be
    present**, in any order, so two or three distinctive nouns find more than
    a sentence does. Quote a spec section or tag: `"27 05 26"`, `"MH-95"`.
  - `eplus`: `"any"` (default) keeps responses EPLUS wrote and responses that
    mention EPLUS; `"author"` keeps only those EPLUS wrote; `"all"` keeps
    every firm's.
  - `match_in`: `"response"`, `"file"`, `"question"` or `"any"`.
  - `item_type`: `"RFI"` or `"Submittal"`. `state`: `"Open"`, `"Closed"`,
    `"All"`. `limit` at most 25.
  - Returns rows of `intake_key`, `project`, `type`, `number`, `title`,
    `state`, `kind`, `ref`, `date`, `author`, `company`, `eplus`, `official`,
    `snippet`, plus `total`. At most two rows per item. EPLUS-written
    responses rank first.
  - `kind` and `ref` say where the match is: `response` with
    `response:<seq>`, `file` with `file:<attachment_id>:p<page>`, or
    `question`.
  - `snippet` is up to 300 characters around the match. It is cut short:
    read the source before quoting.

### Reading an item (researcher for precedent; main thread for the item being answered)

- `get_item(intake_key, include_download_urls=false, view="full",
  eplus_only=false)`
  - `view="responses"` returns the header and the response entries only, each
    with `seq`, `date`, `author_name`, `author_company`, `eplus`
    (`author` or `mentioned`, absent for other firms), `official` on RFIs,
    `attachment_ids`, and the full `body`. Add `eplus_only=true` to keep only
    EPLUS's entries. This is the exact text of what was submitted.
  - `view="full"` adds the question, spec section, dates, ball in court, a
    cached summary where the GC's portal provides one, and the attached files
    with their `attachment_id`, section (`question`, `response`, `submittal`)
    and size.
  - Leave `include_download_urls` false.
- `read_attachment(intake_key, attachment_id, page_start=1, page_end=2,
  max_chars=10000)` — the text of a mirrored file, page by page, with markup
  comments under `[Annotations]`. Returns `total_pages` and
  `eplus_or_annotated_pages`, the pages that carry EPLUS text or markups, so
  a long package can be read at the right page. For a search hit
  `file:<id>:p12`, pass `page_start=12, page_end=12`. Scanned pages have no
  text and say so.
- On a submittal, EPLUS's entry in the thread is often only the status
  ("Approved as Noted"). The comments are on the stamped file that entry
  points to through `attachment_ids`.

### Finding an item and tracker questions (main thread)

- `list_projects(platform=None, search=None, tracked_only=true)` — projects
  with their `code`, company and name.
- `list_items(project_id=None, platform=None, item_type=None, state="Open",
  eplus_in_court=None, number=None, ball_in_court=None, spec_section=None,
  has_files=None, overdue_only=false, due_before=None, due_after=None,
  created_after=None, created_before=None, updated_after=None,
  updated_before=None, resolved_after=None, resolved_before=None,
  search=None, sort_by="updated_desc", summary=false, limit=25, offset=0)` —
  `summary=true` returns counts only. `search` matches number, title, ball in
  court and spec section, not the response text. To find one item, pass
  `project_id`, `number` and `state="All"`.
- `list_changes(since="7d", until=None, event_type=None, project_id=None,
  platform=None, item_type=None, eplus_in_court=None, summary=false,
  limit=25, offset=0)` — what was added, closed, reopened, responded to or
  handed over in a window.
- `server_info()` — how fresh the tracker is and how much it holds.
- `get_skills(name=None)` — the connector's own short playbooks. Where one
  describes drafting a response, this plugin's `rfi` skill governs.

### Not called without the user asking

- `get_attachment_links(intake_key)` — permanent download links to the files.
  Only when the user asks for a link, and only shown to that user.
- `trigger_sync(wait=false)` — only when the user says an item that arrived
  minutes ago is missing.
