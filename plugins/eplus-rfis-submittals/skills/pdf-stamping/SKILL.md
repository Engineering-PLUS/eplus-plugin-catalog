---
name: pdf-stamping
description: Stamp submittal and RFI PDFs with the EPLUS Bluebeam review stamps and comment block, editable in Bluebeam.
when_to_use: Use whenever the user asks to stamp a submittal or an RFI, add a DRAFT or FOR REFERENCE ONLY watermark, apply "Exceptions As Noted" / "No Exception" / "Rejected (Resubmit)" / "Review Required" / "For Record" / "For Information Only", add the ENGINEERING PLUS COMMENTS box to a drawing, change the comment colour or add a general note on already-stamped copies, stamp a batch of submittals, or mark a submittal reviewed. Produces an "EPLUS RESPONSE - " copy with live, Bluebeam-editable annotations. Desktop app only — it needs PyMuPDF and a real filesystem. Handles Bluebeam annotation stamps, which a plain PDF merge silently fails to render.
---

# EPLUS submittal stamping

Produces a stamped **reference copy** of a submittal: the firm's review stamp,
the ENGINEERING PLUS COMMENTS box beneath it (house red unless the user names
another colour), and optionally a DRAFT watermark on every page.

## Scope and status

- **Desktop app only.** The script needs PyMuPDF and local file access. In a chat
  session with no filesystem, say so and stop — do not describe the stamp in
  prose as a substitute.
- **The output is a reference copy, not an issued document.** The reviewer
  opens it in Bluebeam, adjusts, and issues. Everything this skill writes is a
  **live annotation** so it stays editable there.
- Proven on Letter-size submittals. Pages with a `/Rotate` are normalised in
  the stamped copy, so the stamp lands upright where the plan says; the
  script warns when it does this. Landscape and scanned sheets are less
  tested: scanned pages rarely have a clean spot (see step 2).

## Setup

**Where the scripts are.** From bash in the sandbox this skill is at
`/sessions/<session>/mnt/.local-plugins/marketplaces/eplus-claude-plugins/plugins/eplus-rfis-submittals/skills/pdf-stamping/`
(`ls /sessions` gives `<session>`). The "Base directory" line of this file is
the host-side path for Read and Grep; bash cannot see it. Set it once and use
it in every command:

```bash
S=/sessions/<session>/mnt/.local-plugins/marketplaces/eplus-claude-plugins/plugins/eplus-rfis-submittals/skills/pdf-stamping
python3 -c "import pymupdf; print(pymupdf.__version__)"
```

Install PyMuPDF only if that import fails. The sandbox runs **Python 3.10**
at `/usr/bin/python3` and needs the `--break-system-packages` flag:

```bash
python3 -m pip install -r "$S/requirements.txt" --break-system-packages
```

If no sandbox shell is available, `python3 --version` fails, or pip cannot
reach the package index, say stamping needs the desktop sandbox on this
machine and stop. Do not install packages on the Windows host.

`stamp_pdf.py` checks Python and PyMuPDF capabilities on startup and prints the
fix if either is too old — run it once before promising the user an output.
Nothing else is required: no numpy, no poppler.

`scripts/` and `stamps/` ship with the skill. `stamp_pdf.py` finds the bundled
stamps on its own (`../stamps` relative to the script); pass `--stamps-dir`
only when the user points somewhere else.

**Paths.** The script runs in the Linux sandbox, so every path you pass is the
one the shell sees (`/sessions/<session>/mnt/...`), never `C:\...`. The script
refuses Windows paths.

## Which stamp

Two classes, and they are not interchangeable. The script refuses to swap them.

| Class | Names | Applied to |
|---|---|---|
| **Review stamp** (`--stamp`) | Exceptions As Noted · No Exception · Rejected (Resubmit) · Review Required · For Record · For Information Only | one page |
| **Watermark** (`--watermark`) | Draft · For Reference Only | every page |

Ask which review stamp if the user hasn't said. Do not infer a disposition from
the review comments — that is the engineer's call, and it is the one thing on
the page a contractor acts on. The one exception: in a document-set review
(`contract-document-review` skill) where the user has stated a decision basis — which
findings earn No Exception, Exceptions As Noted, or Rejected (Resubmit) — apply
that basis and write it into the comment block, so the engineer can see why.

## Inputs to establish first

- **Source PDF** — the submittal or RFI.
- **Review stamp** — ask if not stated. A stamp recalled from memory is not a
  stated disposition.
- **Comments** — the ENGINEERING PLUS COMMENTS list, if there is one.
- **Comment colour** — house red (`FF0000`) unless the user names another.
  Pass it as `--comment-color <hex>`; it colours the comment text and border
  only, never the review stamp. A name like "light violet" is not a colour
  value: pick the hex, say which one you picked, and use it for every file.
- **Watermark** — usually `Draft`, when the copy is for internal reference.
  Do **not** reach for `--watermark-opacity` to lighten it: the stamp file
  already carries its own transparency (Draft is 40% grey) and the flag
  compounds with it. Leave it at the default 1.0 unless the user wants it
  lighter than the stamp as authored.
- **Reviewer name** — fills the `&[User]` cell. **Required**; the script aborts
  rather than shipping a raw `&[User]` token. Use the name the user gave or
  memory records. If neither has it, ask once and save it to memory. Do not
  assume it is the stamp owner or derive it from a login. The stamp font
  draws Latin letters only; if the script refuses the name, ask the user for
  a plain-Latin spelling.
- **Date** — fills `&[Date]`, `MM/DD/YYYY`. Always pass `--date` with the
  user's local date from your context; the script's default comes from the
  sandbox clock.
- **Which page** the review stamp goes on. Usually the first sheet of actual
  content, which is often not page 1. Work it out yourself from the document
  and the plan in step 2. Ask only if you cannot tell.

## Procedure

### 1. Write the comments to a file

One line per numbered comment, opening with the header line:

```
ENGINEERING PLUS COMMENTS:
1. EC shall confirm ...
2. Contractor to provide ...
```

Use `--comments-file`. It keeps quoting and line breaks intact, which inline
`--comments` does not.

A standing note that applies to the whole submittal (a basis-of-review or
GENERAL NOTE the user supplies) goes on its own unnumbered line directly under
the header, before comment 1. It is part of the block, not a numbered comment:

```
ENGINEERING PLUS COMMENTS:
GENERAL NOTE: This submittal is reviewed solely for ...
1. EC shall confirm ...
```

### 2. Plan the placement before writing anything

```bash
python3 "$S/scripts/stamp_pdf.py" "<submittal>.pdf" \
    --watermark "Draft" \
    --stamp "Exceptions As Noted" --stamp-page 3 \
    --comments-file comments.txt --plan
```

`--plan` writes nothing. Give it the same `--watermark`, `--stamp-scale` and
comment options as the real run, or the plan and the run will disagree. It
reports the block size and ranked candidate placements, each with `clean`
(sits entirely on blank paper) and `covers_ink_pct`. If the plan says the
block does not fit the page at any scale, shorten or split the comments
rather than asking about overlap.

**If `clean_placement_exists` is true**, take the best clean candidate and go.
Prefer the house placement — `auto-blank:top`, which reproduces the top-left
position of the issued example — unless a different clean candidate is
obviously better for the sheet.

**Turning a candidate into flags** for step 3 (always pass the candidate's
`stamp_scale` as `--stamp-scale`):

| Candidate `anchor` | Flags |
|---|---|
| `auto-blank:top` | `--stamp-fit auto` |
| `auto-blank:bottom` | `--stamp-fit auto --blank-bias bottom` |
| `top-left`, `top-right`, `bottom-left`, `bottom-right` | `--stamp-fit <that corner>` (plus `--allow-overlap` if the candidate is not clean) |

`--allow-overlap` only works with a corner: `--stamp-fit auto` always needs a
fully blank spot.

**If no candidate is clean, run the plan on the other pages first** and take
the best page with a clean placement, usually the cover sheet or a following
sheet. Say in the report where it landed.

**If no page has a clean placement, stop and ask the user.** Do not pick for
them and do not quietly cover their drawing. Present the real options with
`AskUserQuestion`, using the numbers from the plan:

1. **A smaller block at the least-damaging corner** — the corner candidate
   with the lowest `covers_ink_pct` at a scale below 1.0:
   `--stamp-fit <corner> --stamp-scale <its stamp_scale> --allow-overlap`
   (add `--comment-fill none` if the user wants the drawing to show through).
   Say what it covers.
2. **Full size at the least-damaging corner, with a see-through box** —
   `--stamp-fit <corner> --allow-overlap --comment-fill none`; name the
   corner and the `covers_ink_pct` from the plan. The drawing shows through
   the comment text; the stamp artwork itself still covers what is under it.
3. **Full size, white box over content** (the house box style, and the
   default fill) — `--stamp-fit <corner> --allow-overlap`. This *hides*
   whatever is underneath the comment box. **Last resort.** Say plainly what
   it will obscure.

Never pass `--allow-overlap` until the user has chosen one of these.

### 3. Apply

```bash
python3 "$S/scripts/stamp_pdf.py" "<submittal>.pdf" \
    --watermark "Draft" \
    --stamp "Exceptions As Noted" --stamp-page 3 --stamp-fit auto \
    --comments-file comments.txt \
    --reviewer "<reviewer>" --date MM/DD/YYYY
```

Replace `--stamp-fit auto` with the flags for the candidate you chose (table
in step 2). A single-file run prints only the output path; keep the chosen
candidate's `rect` from the plan for step 4.

Output is `EPLUS RESPONSE - <submittal>.pdf` next to the original. If the
source is a chat upload, or is not in a folder the user chose, pass
`--out-dir /sessions/<session>/mnt/outputs` instead, then present the stamped
file with `present_files` where that tool exists. When the user asks for a
different naming convention, pass `--out` with the full path as the shell
sees it.

The script refuses to overwrite an existing output. Re-stamping a copy you
produced in this session uses `--overwrite`; say which files were replaced.
Ask first only when the existing copy may have been edited in Bluebeam.

If the source PDF is digitally signed, the script warns that the stamped
copy will show the signature as invalid (the original is untouched). Relay
that warning.

### 3a. Several submittals: batch mode

More than two or three files go through one `--batch` run, not a loop of
single calls. One process loads each stamp once, and the run writes a JSON
line per job as it finishes, so a shell timeout part-way through still leaves
a record of what completed.

```json
{
  "defaults": {"reviewer": "<reviewer>", "date": "MM/DD/YYYY",
               "comment-color": "FF0000"},
  "jobs": [
    {"input": "A/sub-001.pdf", "stamp": "Rejected (Resubmit)",
     "comments-file": "comments/001.txt", "out": "A/sub-001 - EPLUS.pdf"},
    {"input": "B/sub-014.pdf", "stamp": "Exceptions As Noted", "stamp-page": 2,
     "comments-file": "comments/014.txt", "out": "B/sub-014 - EPLUS.pdf"}
  ]
}
```

- Any single-file option works as a job or `defaults` key, with hyphens or
  underscores. Precedence: job, then `defaults`, then the command line. An
  unknown key fails that job by name, so a typo cannot silently fall back to a
  default.
- Relative paths inside the manifest resolve against the manifest's folder;
  relative paths on the command line resolve against the current directory.
- Values are type-checked: `allow-overlap` and `overwrite` take a real JSON
  `true`/`false`, never a string.
- `--batch manifest.json --plan` plans every job and writes nothing. Run it
  first; any job whose plan has no clean candidate goes back to the user
  exactly as in step 2, and gets its chosen `stamp-fit` / `stamp-scale` /
  `allow-overlap` in the manifest before the real run.
- A job that cannot be placed fails with its candidates in the result line;
  the other jobs still run. The exit code is 1 if any job failed.
- Large packages take a while to save. If the shell tool has a short timeout,
  run the batch in the background with its output redirected to a log file,
  then read the log. If a run is cut off, re-run with `--skip-existing` to
  pick up where it stopped. `--skip-existing` is only for resuming the same
  cut-off run, never for a revision re-stamp (use `"overwrite": true`
  there).

### 3b. Changing issued comments (colour, a new note, revised text)

Re-stamp from the **original** submittal with the updated comments file and
options. Never patch colours or text inside an already-stamped copy with an
ad-hoc script: the colour lives in five places in the annotation (see
LESSONS-LEARNED section 12), and a partial patch leaves a box that renders one
way here and another way when someone edits it in Bluebeam. Re-stamping over
a copy this session produced uses `--overwrite`; ask first only when the
existing copy may have been edited in Bluebeam.

### 4. Verify visually — every time, no exceptions

Render the stamp block close up (the 6 pt comment text is unreadable on a
whole-sheet render) plus a small whole-page thumbnail, using the `rect` of
the plan candidate you applied (in batch mode, the `rect` in the job's result
line):

```bash
python3 -c "import pymupdf,sys,json; d=pymupdf.open(sys.argv[1]); p=d[int(sys.argv[2])-1]; \
r=pymupdf.Rect(json.loads(sys.argv[3]))+(-10,-10,10,10); \
p.get_pixmap(dpi=200,clip=r).save('check.png'); p.get_pixmap(dpi=45).save('check-page.png')" \
"EPLUS RESPONSE - <submittal>.pdf" 3 "[42,42,328,300]"
```

Then **look at `check.png` and `check-page.png`** and confirm, explicitly:

- the review stamp is actually there and is not squashed or stretched;
- the reviewer/date cell shows real values, not `&[User] &[Date]`;
- the comment box sits directly under the stamp at the same width, and no
  comment line is cut off at the bottom border;
- the stamp and box do not cover anything the user needs to read.

A PDF that saves without error is **not** evidence the stamp rendered — these
are annotation stamps and the naive approach fails silently. Any warning the
script prints on stderr is a real finding; relay it.

### 5. Report

Give the output path, the stamp and watermark applied, the page, the reviewer
and date, and where the block landed. If anything was covered, say what.

## Rules

- Never overwrite or modify the original submittal. The script refuses, but do
  not work around it.
- Never edit the files in `stamps/` — they are the firm's controlled documents.
  If a stamp needs changing, say so and let the stamp owner change it in Bluebeam.
- Never ship a file that still shows `&[User]` or `&[Date]`.
- Never choose the disposition stamp yourself, and never invent comment text —
  the comments come from the engineer or from an approved RFI response.
- The watermark goes on before the review stamp so the stamp can never land on
  top of it. Do not reorder the operations.

## Not covered

- Yellow `EPLUS:` point callouts on interior pages — add those in Bluebeam.
- Different review stamps on different pages of one submittal in one pass
  (batch mode stamps many submittals, one review stamp each).

## Reference

- `reference/LESSONS-LEARNED.md` — why `bake()` is required, the measured house
  geometry, the three PyMuPDF traps, and the open questions. Read it before
  changing `scripts/stamp_pdf.py`.
- `scripts/inspect_stamp.py` — structure dump for any stamp PDF. Run it first
  whenever a new stamp is added to `stamps/`; it reports the class, whether the
  artwork is raster or vector, the token fields, and the ink bbox.
- `scripts/stamp_pdf.py` — `load_stamp()`, `ink_bbox()`, `InkMap`,
  `find_blank()`, `plan_placement()`, `add_stamp_annot()`, and
  `add_comment_box()` are importable if a task needs something the CLI doesn't
  cover.
