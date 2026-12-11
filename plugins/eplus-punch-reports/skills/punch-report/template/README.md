# <Project>, <Building / area>, punch report

Draft punch report for the <date> site walk, plus the pipeline that generates it.

## Deliverables

| File | What it is |
|---|---|
| `<report>-DRAFT-v0.1.docx` | **The draft.** <N> items, <N> pages, <N> photos. Open in Word; the table of contents updates on open (Ctrl+A then F9 to force). |
| the same name with `-Cover.docx` | The cover, when the report has one of its own; page 1 of the draft is blank for it. |
| `<report>-Review.xlsx` | Bulk-edit sheet, in `_pipeline/build/`. Edit the yellow columns, re-import, re-render. |

The report is a **draft for internal review**, not for issuance. Items that
need a check carry a red `EDITOR'S NOTE` box marked *delete before issuing*.

**The Word file is the file of record.** Issue the report by exporting from Word
when your markup is done; Word recalculates the page-number fields on export.
If a `<report>-convenience.pdf` sits beside it, that is a LibreOffice render
made on request for reading and markup, with its own pagination; do not issue it.

## Scope

<What this report covers, what was excluded, and whether the excluded items are
still open.>

## Where to start

- **Reviewing the report content** to `_pipeline/ISSUES-LIST.md`. Every judgment
  call, ambiguity and gap, with the ones that should be resolved before issuing
  called out.
- **Regenerating or changing the report** to `_pipeline/CLAUDE.md`.
- **Improving the next report run** to `_pipeline/handoff/HANDOFF.md`.

## Editing

**Small edits:** directly in Word. Item headings use Word's own numbering, so
deleting an item renumbers the rest. Every item starts on its own page (extra
photos run onto "(continued)" pages), so inserting one is copy a page, paste,
edit. The table of
contents is a real Word TOC field: *Update Table* (or Ctrl+A then F9) rebuilds
its titles, page numbers and entry count after any such edit.

**Bulk edits:** use the review spreadsheet rather than hand-editing the .docx.

The package does not hold the coversheets, so ask Claude to open it with the
punch-report skill ("change this report"), or rebuild the workspace with the
plugin's `init_workspace.sh <new folder> --from-package <this zip>`. Then:

```bash
cd _pipeline     # after bash scripts/install_deps.sh
python3 scripts/review_sheet.py import build "<the edited sheet>.xlsx"
RENDER_ONLY=1 bash scripts/run_pipeline.sh     # re-renders and rewrites build/<report>-Review.xlsx
```

## Regenerating from scratch

```bash
cd _pipeline
bash scripts/install_deps.sh
<the scope rules recorded in _pipeline/CLAUDE.md> bash scripts/run_pipeline.sh
```

Without the scope rules the run takes every item in the pull.

## Folder map

```
<Task Report>.pdf             source for the drawing pin clips
<pull folder>/                raw PlanGrid pull (base + delta)
_pipeline/
  CLAUDE.md              how the pipeline works, read first
  PROCESS-LOG.md         this run: inputs, decisions, review rounds, verification
  LESSONS-LEARNED.md     what broke and the recommended skill updates
  ISSUES-LIST.md         open questions for the reviewer
  handoff/               session handoff (how to pick the report up again)
  scripts/               the pipeline
  data/                  items.json (facts) + drafted_items.json (judgment)
  build/                 everything the renderer reads, plus the rendered .docx, its
                         cover and the review sheet (<report>-Review.xlsx)
  review/                contact sheets and rendered pages used for checking, and photos
                         a reviewer pasted in Word that still have to be placed
```
