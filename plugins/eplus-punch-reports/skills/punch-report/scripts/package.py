#!/usr/bin/env python3
"""
package.py -- bundle a finished punch report workspace and deliver it.

The pipeline never works inside the user's selected project folder. It runs in
the session's own workspace, and the ONLY write to the project folder is the
single delivery this script performs at the end: the rendered .docx and its
cover, placed so the reviewer does not have to unzip anything to start
reading, and one zip holding the workspace (pipeline, sources, data, build,
handoff, the review sheet, the client profile). Three files, nothing else:
field result 2026-10-22, a delivery of five files (body, cover, review sheet,
package, client-profile.json) left the user unsure which one was the report.

    python3 scripts/package.py <workspace> <destination> [--name <stem>] [--dry-run]
                               [--replace] [--pdf] [--review-sheet]

<workspace>    the folder that holds _pipeline/ and the report inputs
<destination>  the user's selected project folder (or any folder to deliver to)
--name         zip stem; defaults to the rendered .docx stem, or the workspace
               folder name if no .docx has been rendered
--dry-run      list what would be packaged and delivered, write nothing
--replace      overwrite an earlier delivery that has the SAME stem instead of
               suffixing the new one -2, -3, ... Only when the user has said
               the earlier copy should be replaced; the default never touches
               an existing file. A file somebody changed since it was delivered,
               and a report another chat delivered under the same name, are
               kept in the new package under previous-versions/.
--pdf          also place the report's .pdf from _pipeline/build/ beside the zip
               (only when the user asked for a PDF; it is a convenience copy):
               the stapled one, else the body's and the cover's
--review-sheet also place the review .xlsx beside the zip (only when the user
               asked for it; it is always inside the zip under _pipeline/build/)

Where the deliverables are found: the newest body .docx under _pipeline/build/
(the renderer writes there), its -Cover.docx when one exists, and the newest
.xlsx under _pipeline/build/ (review_sheet.py writes there; _pipeline/ and the
workspace root are accepted for older layouts).

What the zip holds, and what it does not. The package is the reviewer's copy
of the workspace and the next run's starting point, so it carries the inputs,
the data, the build the renderer read, the docs and the scripts, and nothing
that was superseded during the run. Field result 2026-09-14: a 26.6 MB, 252
file package carried the same 13 photos twice, a template stamped into the
wrong place, a whole build/v0.2/ duplicate tree, the previous version's docx,
and worker probe files. Excluded now, and each exclusion is printed:

  - node_modules/, __pycache__/, _scratch/, .DS_Store, Thumbs.db, ~$ lock files
  - _pipeline/covers/ (the blank coversheets; init_workspace.sh supplies them
    from the plugin on every run, so a package never needs its own copy)
  - *.bak.json (review_sheet.py's backups)
  - any file or folder whose name starts with "_", except _pipeline itself
    (worker scratch such as _write_probe.py; scratch belongs in _scratch/)
  - _pipeline/template/ and _pipeline/templates/ (a template stamped into the
    wrong place; the real template files live at the workspace root)
  - subfolders of _pipeline/build/ other than assets/, thumbs_uniform/ and
    sheet_clips_jpg/ (a build/v0.2/ style duplicate tree)
  - plangrid_mcp/photos/ and plangrid_mcp/pdf_photos/ when plangrid_pull/photos/
    exists (adapt_mcp_pull.py already copied them; the MCP json stays)
  - every .docx and .xlsx except the three delivered (earlier renders are
    reproducible from the data and clutter the reviewer's view) and the copies
    set aside because somebody had edited them (*-edited-<date>_<time>)
  - photos in plangrid_pull/photos/ that no item in data/items.json uses (a
    project-wide pull carries every visit's photos; field result 2026-10-06:
    a 36-item report packaged all 163 photos of a 94-task project, 127 MB)

How it is written. The zip is built in _pipeline/build/_scratch/ and checked
there (every entry counted, every CRC read back), and only a finished, checked
zip is copied into the destination, as <name>.part, which takes the final name
once the copy is complete (a folder that refuses renames and deletes keeps an empty
.part, which --prune clears). A run cut short never leaves a half-written file
under a report's name, nor a broken one in place of the delivery it replaces.
Photos, PDFs and Office files are stored, not recompressed: they are already
compressed, and deflating them only costs time. Field result 2026-10-06: deflating a 130 MB package straight into
a mounted project folder took five minutes, the next delivery was cut off at
the shell's time limit, and two truncated zips (183 MB, 35 MB) were left in
the folder.

Re-delivery: a render under a NEW output_filename (v0.1 -> v0.2) has a new
stem and never collides. Earlier versions of the same report already in the
destination (their body, cover and review sheet) are written INTO the new
package under previous-versions/ and then removed from the folder, so the
folder shows the current version and the inputs (the Task Report PDF, and a
client-profile.json an older delivery left there) only; field result
2026-09-23: a v0.2 delivery left ten files. A file is removed only after the new zip is verified to hold an
identical copy (size and CRC). An earlier PACKAGE (.zip) is never put inside
the new one: each package would carry every earlier package and the size
compounds (field result 2026-10-06: v0.2 had to carry v0.1's 130 MB zip). The
new package is the current workspace, so an earlier package is superseded:
its name is listed in previous-versions/SUPERSEDED.txt and it is removed from
the folder with the earlier body, cover and review sheet. The versions that
only the earlier package still held (its own previous-versions/, and its body
and cover if they are no longer in the folder) are written into the new one
first: until 0.9.18 they went with it, so v0.1 was gone once v0.3 was delivered.
An earlier package of a DIFFERENT walk (it reports pins this workspace knows
nothing about) is not superseded: it and its report files stay where they are,
and so does one that cannot be told apart (the same numbers, other words) or
cannot be opened. A report file, cover or review sheet somebody edited since it
was delivered is named (compared with its package, or with this workspace's copy
when the package is not in the folder; when neither can tell, that is said): its
edits are in previous-versions/ and, unless they were imported
(data/review_sheet.json, data/reviewed_docx.json), not in the new report. The
desktop app allows deletes in a connected folder only after the user grants it once per folder; until then the script prints
CLEANUP PENDING with the files and the follow-up command,
`package.py --prune <destination>`, which removes exactly the files the newest
package holds a verified copy of. --keep-previous leaves earlier versions where
they are. If the stem itself is taken, every delivered file gets the next free
"-2", "-3", ... suffix; with --replace, files of the same stem are overwritten
in place instead.

Whose delivery it is. Every package carries data/deliveries.json, the ids of the
deliveries its workspace made or came from. Two chats can work on one report, so
nothing is delivered over a package of this report that another chat made since
(--keep-previous leaves that one in the folder and goes on).

Exit status is non-zero if the workspace has no _pipeline/, if the destination
is missing, if no rendered .docx exists, if the report in build/ is from before
the last change of its data, if another chat's delivery is in the way, or if the
zip written does not contain every file that was counted.
"""
import argparse
import base64
import hashlib
import html
import io
import json
import os
import re
import shutil
import sys
import uuid
import zipfile

# Paperwork a person has to write before the package leaves. Each entry is a
# file (relative to the workspace) and the template text that proves it was
# never touched. Field result 2026-09-14: a package shipped with the scope
# decision, the precedent pass and the README scope paragraph still reading
# as the template. --allow-placeholders overrides, for a dry run or a test.
REQUIRED_PAPERWORK = [
    ("_pipeline/PROCESS-LOG.md", "<What was included, what was excluded"),
    ("_pipeline/PROCESS-LOG.md", "- Tools used and roughly how many calls"),
    ("_pipeline/ISSUES-LIST.md", "### Item <N> (PlanGrid #<N>)"),
    ("README.md", "<What this report covers, what was excluded"),
    ("_pipeline/CLAUDE.md", "<State what was excluded and by whose direction"),
]

EXCLUDE_DIRS = {"node_modules", "__pycache__", "_scratch"}
EXCLUDE_SUFFIXES = (".bak.json",)
EXCLUDE_NAMES = {".DS_Store", "Thumbs.db"}
BUILD_KEEP_DIRS = {"assets", "thumbs_uniform", "sheet_clips_jpg"}
# Already compressed: stored as is. Deflating them is slow and saves nothing.
STORED_SUFFIXES = (".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".pdf", ".zip",
                   ".docx", ".xlsx", ".pptx", ".gz")
STRAY_PIPELINE_DIRS = {"template", "templates"}
PIPELINE_SUPPLIED_DIRS = {"covers"}
PREV = "previous-versions/"
SUPERSEDED = PREV + "SUPERSEDED.txt"
SAVED = "review/edited/"       # under _pipeline/: the edited files a delivery found, where the import can read them
DELIVERIES = "_pipeline/data/deliveries.json"
# export_pdf.py's copies (and their stapled form); a PDF the user exported from Word is theirs
CONVENIENCE_RE = re.compile(r"-convenience(?:-stapled|-\d+)*\.pdf$", re.I)
# a file somebody edited, moved aside by run_pipeline.sh before the render that would have
# replaced it: always packaged, never taken for the deliverable
EDITED_RE = re.compile(r"-edited-\d{8}_\d{6}(?:-\d+)?\.(?:docx|xlsx)$", re.I)


def newest(paths):
    paths = [p for p in paths if os.path.isfile(p)]
    return max(paths, key=os.path.getmtime) if paths else None


def find_deliverables(ws):
    """The body .docx the config names (else the newest one) and the newest .xlsx.

    The config first: a reviewer's returned .docx saved into the workspace is
    newer than the render and used to be delivered as the report."""
    build = os.path.join(ws, "_pipeline", "build")
    pipe = os.path.join(ws, "_pipeline")
    docx, xlsx = [], []
    for d in (build, pipe, ws):
        if not os.path.isdir(d):
            continue
        for f in os.listdir(d):
            if f.startswith("~$") or EDITED_RE.search(f):
                continue
            p = os.path.join(d, f)
            if f.lower().endswith("-cover.docx"):
                continue  # the cover is paired with its body below, never the deliverable itself
            if f.lower().endswith(".docx"):
                docx.append(p)
            elif f.lower().endswith(".xlsx"):
                xlsx.append(p)
    try:
        with open(os.path.join(build, "report.config.json"), encoding="utf-8") as f:
            named = os.path.join(build, json.load(f).get("output_filename") or "")
    except (OSError, ValueError, AttributeError):
        named = ""
    return (named if os.path.isfile(named) else newest(docx)), newest(xlsx)


def collect(ws, keep_files):
    """(files to zip, [(reason, relpath), ...] excluded). keep_files are the
    delivered .docx/.xlsx, kept even though every other office file is not."""
    files, skipped = [], []
    build = os.path.join(ws, "_pipeline", "build")
    pipe = os.path.join(ws, "_pipeline")
    live_photos = os.path.isdir(os.path.join(ws, "plangrid_pull", "photos"))
    keep_abs = {os.path.abspath(p) for p in keep_files if p}
    pull_photos = os.path.abspath(os.path.join(ws, "plangrid_pull", "photos"))
    used = scope_photos(ws)

    def rel(p):
        return os.path.relpath(p, ws).replace(os.sep, "/")

    for dirpath, dirnames, filenames in os.walk(ws):
        pruned = []
        for d in list(dirnames):
            full = os.path.join(dirpath, d)
            reason = None
            if d in EXCLUDE_DIRS:
                reason = "cache or scratch"
            elif d.startswith("_") and full != pipe:
                reason = "name starts with _ (worker scratch)"
            elif dirpath == ws and d == PREV.rstrip("/"):
                reason = "earlier versions, carried on their own"
            elif dirpath == pipe and d in STRAY_PIPELINE_DIRS:
                reason = "template stamped into the wrong place"
            elif dirpath == pipe and d in PIPELINE_SUPPLIED_DIRS:
                reason = "blank coversheets, supplied by the plugin on every run"
            elif dirpath == build and d not in BUILD_KEEP_DIRS:
                reason = "extra build subfolder (duplicate render tree)"
            elif live_photos and os.path.basename(dirpath) == "plangrid_mcp" \
                    and os.path.dirname(dirpath) == ws and d in ("photos", "pdf_photos"):
                reason = "raw photos already copied to plangrid_pull/photos"
            if reason:
                pruned.append(d)
                skipped.append((reason, rel(full) + "/"))
        dirnames[:] = [d for d in dirnames if d not in pruned]

        for f in filenames:
            full = os.path.join(dirpath, f)
            low = f.lower()
            reason = None
            if f in EXCLUDE_NAMES or f.startswith("~$"):
                reason = "editor lock or OS file"
            elif f.endswith(EXCLUDE_SUFFIXES):
                reason = "review sheet backup"
            elif f.startswith("_"):
                reason = "name starts with _ (worker scratch)"
            elif low.endswith((".docx", ".xlsx")) and os.path.abspath(full) not in keep_abs and not EDITED_RE.search(f):
                reason = "earlier render, not the delivered file"
            elif dirpath == build and CONVENIENCE_RE.search(low) and os.path.abspath(full) not in keep_abs:
                reason = "convenience PDF, not delivered"
            elif used and os.path.abspath(dirpath) == pull_photos and f not in used:
                reason = "photo of a pin outside this report's scope"
            if reason:
                skipped.append((reason, rel(full)))
            else:
                files.append(full)
    return files, skipped


def scope_photos(ws):
    """File names of the photos the report's items use (data/items.json), or an
    empty set when there is no items.json yet (then every photo is kept)."""
    try:
        with open(os.path.join(ws, "_pipeline", "data", "items.json"), encoding="utf-8") as f:
            items = json.load(f)
    except (OSError, ValueError):
        return set()
    items = items.get("items", items) if isinstance(items, dict) else items
    return {os.path.basename(str(ph.get("path") or "")) for it in items if isinstance(it, dict)
            for ph in (it.get("photos") or []) if isinstance(ph, dict) and ph.get("path")}


def unfilled_paperwork(ws):
    """(file, placeholder) pairs whose template text is still present."""
    hits = []
    for rel, marker in REQUIRED_PAPERWORK:
        p = os.path.join(ws, rel)
        if not os.path.isfile(p):
            continue
        try:
            with open(p, encoding="utf-8") as f:
                if marker in f.read():
                    hits.append((rel, marker))
        except OSError:
            pass
    return hits


def free_suffix(dest, stem, names):
    """Smallest suffix such that none of <stem><suffix><ext> already exist in dest."""
    n = 1
    while True:
        suffix = "" if n == 1 else f"-{n}"
        if not any(os.path.exists(os.path.join(dest, f"{stem}{suffix}{ext}")) for ext in names):
            return suffix
        n += 1


DRAFT_STEM_RE = re.compile(r"^(?P<base>.+?)-DRAFT-v(?P<a>\d+)\.(?P<b>\d+)$", re.I)
# <Project>-Punch-Report[-<walk date>[-to-<last walk date>]], the date since 0.9.20
WALK_RE = re.compile(r"(?<=-Punch-Report)-(\d{4}-\d{2}-\d{2}(?:-to-\d{4}-\d{2}-\d{2})?)(?=-DRAFT-v|$)", re.I)


def walk_dates(inspection_date):
    """The walk date(s) of report.config.json as they stand in a file name: one day, the first and the
    last of several, "" when none is known (a made-up date would be worse than none)."""
    from datetime import date
    days = []
    for d in inspection_date if isinstance(inspection_date, list) else [inspection_date]:
        try:
            days.append(date.fromisoformat(str(d or "").strip()[:10]).isoformat())
        except ValueError:
            pass
    days = sorted(set(days))
    return "" if not days else days[0] if len(days) == 1 else f"{days[0]}-to-{days[-1]}"


def with_walk(fname, inspection_date):
    """fname with the walk date in it: X-Punch-Report-DRAFT-v0.1.docx -> X-Punch-Report-2026-12-09-DRAFT-v0.1.docx."""
    day = walk_dates(inspection_date)
    return re.sub(r"(-Punch-Report)(?=-DRAFT-v)", lambda m: m[1] + (f"-{day}" if day else ""), WALK_RE.sub("", fname), count=1, flags=re.I)


def base_of(name):
    """X-Punch-Report-2026-12-09-DRAFT-v0.2-2.zip -> X-Punch-Report-2026-12-09"""
    return re.split(r"-DRAFT-v\d", os.path.basename(name), flags=re.I)[0]


def packages(dest, project):
    """[(path, base, (a, b))] of the packages in dest of this project's punch reports, of any walk."""
    out = []
    for f in sorted(os.listdir(dest)) if os.path.isdir(dest) else []:
        m = re.fullmatch(r"(.+?)-DRAFT-v(\d+)\.(\d+)(?:-\d+)?\.zip", f, re.I)
        if m and WALK_RE.sub("", m[1]).lower() == WALK_RE.sub("", project).lower():
            out.append((os.path.join(dest, f), m[1], (int(m[2]), int(m[3]))))
    return out


def shares_history(zip_path, ws):
    """True when a package and this workspace have a delivery in common: one report, gone on in two chats."""
    ids = [{d["id"] for d in deliveries(p) if not d.get("left")} for p in (zip_path, ws)]
    return bool(ids[0] & ids[1])


def renamed(dest, stem, ws):
    """[(path, base, version)]: packages in dest that hold THIS report under another name.

    The walk date became part of the name in 0.9.20, and a date the user gives or corrects changes it.
    It is this report when this workspace delivered that package or was rebuilt from it, or when the name
    has no date and every pin in it is here too. A package with a pin of its own never is."""
    base, out = base_of(stem).lower(), []
    for z, b, v in packages(dest, base):
        if b.lower() == base:
            continue
        ours = bool(deliveries(z)) and not foreign(z, ws)
        older = not WALK_RE.search(b) and not shares_history(z, ws)
        if (ours or older) and not why_kept(z, ws):
            out.append((z, b, v))
    return out


def other_walks(dest, stem, ws):
    """{package: what to say} for this project's packages under another name that stay, where the name
    alone leaves a doubt: one without a date, and one that shows pins of this report under another date."""
    base, out, mine = base_of(stem).lower(), {}, [z for z, _, _ in renamed(dest, stem, ws)]
    for z, b, _ in packages(dest, base):
        if b.lower() == base or z in mine:
            continue
        why = why_kept(z, ws)
        if why is None:                              # every pin of it is known here, which a later visit's report has too
            theirs, ours = shown_pins(z), shown_pins(ws)
            both = sum(any(same_pin(t, o) == 2 for o in ours) for t in theirs)
            if both == len(theirs) == len(ours):
                out[z] = "it holds the same pins as this report, under another walk date; tell the user that there are two"
            elif both:
                out[z] = f"{both} of its {len(theirs)} pins are in this report too, which shows {len(ours)}"
        elif not WALK_RE.search(b):
            out[z] = why
    return out


def versions_here(dest, fname, ws):
    """{(a, b)}: the versions of THIS report in dest, under this name or an earlier one. Another
    deliverable's -DRAFT-v3.2 (an RFI log beside the report) is not one of them."""
    b = re.escape(base_of(os.path.splitext(fname)[0]))
    found = [re.match(b + r"-DRAFT-v(\d+)\.(\d+)(?!\d).*\.(?:docx|zip)$", f, re.I) for f in os.listdir(dest)]
    return {(int(m[1]), int(m[2])) for m in found if m} | {v for _, _, v in renamed(dest, fname, ws)}


def last_name(ws):
    """The name (without extension) of the last delivery this workspace made or was rebuilt from; None
    when it has none, or one from before 0.9.20, which did not record it."""
    return next((d.get("name") for d in reversed(deliveries(ws)) if not d.get("left")), None)


def has_cover(cfg):
    """Whether this report has a cover the pipeline makes: as fill_cover.py decides it."""
    return (cfg.get("cover_mode") or ("none" if cfg.get("include_cover") is False else "template")) == "template"


def is_open(dest, name):
    """Whether somebody has this file open in Word or Excel: their lock file stands beside it."""
    return name.lower().endswith((".docx", ".xlsx")) \
        and any(f.startswith("~$") and f[2:] in (name, name[2:]) for f in os.listdir(dest))


def untouched(dest, stem, ws, cfg):
    """None when the delivery called stem in dest is this workspace's own and nobody changed or opened
    it since, so the answers to the closing questions can go into the same version; else why not."""
    z, ours = os.path.join(dest, stem + ".zip"), {x for d in deliveries(ws) for x in d.get("files", [])}
    staged = os.path.join(ws, "_pipeline", "build", "_scratch", stem + ".zip")
    cut_short = os.path.isfile(z) and not zipfile.is_zipfile(z) and zipfile.is_zipfile(staged)      # main() takes the staged one
    if not os.path.isfile(z) or not cut_short and (not deliveries(z) or foreign(z, ws)):
        return "this chat has not delivered it there"
    here = os.listdir(dest)
    if re.search(r"-DRAFT-v\d+\.\d+-\d+$", stem, re.I):
        return f"{stem} stands beside another report of that name"
    if any(f.lower().startswith(stem.lower()) and CONVENIENCE_RE.search(f) for f in here):
        return f"a PDF was delivered with {stem} and would not have the answers (export and deliver it again: run-order.md, section 8)"
    if not has_cover(cfg) and stem + "-Cover.docx" in here:
        return "the report was delivered with a cover it no longer has"
    for tail in (".docx", "-Cover.docx"):
        name = stem + tail
        if name not in here:
            if tail == ".docx":
                return f"{name} is no longer in the folder"
            continue
        if is_open(dest, name):
            return f"{name} is open in Word"
        if md5_of(os.path.join(dest, name)) not in ours:
            return f"{name} was changed since it was delivered"
    return None


def superseded(dest, stem, keep_names, ws):
    """Earlier deliveries of the same report in dest: every version up to this one,
    as (files to carry under previous-versions/, earlier packages to retire, and
    {package: why it stays} for those of another walk, left alone with their files).
    Earlier .zip packages are never carried: see the module docstring.

    Field result 2026-09-23: after a v0.2 delivery the project folder held ten
    files, v0.1's body, cover, review sheet and package beside v0.2's. The
    reviewer should see the current version and the inputs; earlier versions
    travel inside the new package under previous-versions/.
    """
    m = DRAFT_STEM_RE.match(stem)
    if not m or not os.path.isdir(dest):
        return [], [], {}
    base, cur = m.group("base"), (int(m.group("a")), int(m.group("b")))
    # the same report under an earlier name (before its walk date was known, say): that delivery's files go too
    was = [(z, b) for z, b, v in renamed(dest, stem, ws) if v <= cur]
    were = {delivery_stem(os.path.basename(z)) for z, _ in was}
    # an unversioned review sheet is this report's only when no other walk goes by that name
    going = [z for z, _ in was]
    only = {o for _, o in was if all(z in going for z, n, _ in packages(dest, base) if n.lower() == o.lower())}
    b = re.escape(base)
    versioned = re.compile(rf"^{b}-DRAFT-v(\d+)\.(\d+)(?:-\d+)?(?:(?:-Cover|-Review)?\.(?:docx|zip|xlsx)"
                           r"|(?:-Cover)?-convenience(?:-stapled|-\d+)*\.pdf)$", re.I)
    sheet = re.compile(rf"^{b}-Review(?:-\d+)?\.xlsx$", re.I)
    out, zips = [], []
    for f in sorted(os.listdir(dest)):
        if f in keep_names or f.startswith("~$"):
            continue
        mv = versioned.match(f)
        if mv:
            if (int(mv.group(1)), int(mv.group(2))) <= cur:
                (zips if f.lower().endswith(".zip") else out).append(os.path.join(dest, f))
        elif sheet.match(f):
            out.append(os.path.join(dest, f))
        elif delivery_stem(f) in were and re.search(r"\.(?:docx|zip|xlsx)$|-convenience(?:-stapled|-\d+)*\.pdf$", f, re.I) \
                or any(re.fullmatch(re.escape(o) + r"-Review(?:-\d+)?\.xlsx", f, re.I) for o in only):
            (zips if f.lower().endswith(".zip") else out).append(os.path.join(dest, f))
    # a file the package being replaced already holds as an earlier version, left here because it was open: its own
    # package is gone, so nothing else tells whose it is
    held = set()
    for z in zips + [os.path.join(dest, stem + ".zip")]:
        if zipfile.is_zipfile(z) and not why_kept(z, ws):
            with zipfile.ZipFile(z) as zf:
                held |= {n[len(PREV):].lower() for n in zf.namelist() if n.startswith(PREV)}
    stand = {f.lower() for f in os.listdir(dest)}
    for f in sorted(os.listdir(dest)):
        p = os.path.join(dest, f)
        own = any(n.lower() == f.lower()[:-len("-Review.xlsx")] for _, n, _ in packages(dest, base)) if f.lower().endswith("-review.xlsx") \
            else delivery_stem(f) + ".zip" in stand
        if f.lower() in held and f.lower().endswith((".docx", ".xlsx")) and f not in keep_names and p not in out and not own:
            out.append(p)
    other = {z: why_kept(z, ws) for z in zips}
    other = {z: why for z, why in other.items() if why}
    stems = {delivery_stem(os.path.basename(z)) for z in other}
    # with another walk's report in the folder, an unversioned review sheet may be that walk's
    out = [p for p in out if delivery_stem(os.path.basename(p)) not in stems
           and not (other and sheet.match(os.path.basename(p)))]
    return out, [z for z in zips if z not in other], other


def member(zf, name):
    try:
        return zf.read(name)
    except (KeyError, zipfile.BadZipFile, OSError):
        return None


def plain(v):
    return re.sub(r"[\W_]+", " ", str(v or "")).strip().lower()


def pin_records(read):
    """(the pins a report shows, every pin it knows, its items.json), each pin with what tells it
    from another. `read` gives a workspace's or a package's JSON by its path under _pipeline/."""
    def rows(rel):
        doc = read(rel)
        doc = doc.get("items") if isinstance(doc, dict) else doc
        return [r for r in doc if isinstance(r, dict)] if isinstance(doc, list) else []

    def record(n, item, texts):
        uid = str(item.get("uid") or "")
        photos = [p for p in item.get("photos") or [] if isinstance(p, dict)]
        day = str(item.get("created_at") or next((t["created_at"] for t in texts if t.get("created_at")), "") or "")
        return {"n": n, "notes": uid.startswith("note-"),
                # note-3 and pdftask-3 only repeat the number; PlanGrid's own uid is the task
                "uid": "" if re.match(r"(note|pdftask)-", uid) else uid,
                "day": day[:10], "room": plain(item.get("room")),
                "raw": [day] + [plain(item.get(k)) for k in ("title", "description", "room", "sheet_name")]
                       + sorted(plain(p.get("title")) for p in photos),
                "shots": {plain(p.get("title")) for p in photos} - {""},
                "photos": {str(p["uid"]) for p in photos if p.get("uid") and not re.match(r"(note|pdfphoto)-", str(p["uid"]))},
                "words": ({plain(item.get("description"))}
                          | {plain(t.get(k)) for t in texts for k in ("description", "field_note")}) - {""},
                "titles": {plain(t.get("title")) for t in texts} - {""}}

    def of(source, n, uid, shared):
        same = [r for r in source if str(r.get("number", r.get("plangrid_ref"))).lstrip("#") == str(n)]
        return [r for r in same if uid and r.get("uid") == uid] or ([] if shared else same[:1])

    items, drafts, master = (rows(r) for r in ("data/items.json", "data/drafted_items.json",
                                               "build/master_report_items.json"))
    every = []
    for i in items:
        n, uid = i.get("number"), i.get("uid")
        shared = sum(x.get("number") == n for x in items) > 1
        every.append(record(n, i, of(drafts, n, uid, shared) + of(master, n, uid, shared)))
    known = {str(i.get("number")) for i in items}
    # a pin a narrower scope left out of items.json keeps its draft
    every += [record(d.get("number"), {}, [d]) for d in drafts if str(d.get("number")) not in known]
    shown = []
    for m in master:
        n = str(m.get("plangrid_ref") or "").lstrip("#")
        if n.isdigit():
            shared = sum(x.get("plangrid_ref") == m["plangrid_ref"] for x in master) > 1
            item = (of(items, n, m.get("uid"), shared) or [{}])[0]
            shown.append(record(int(n), item, [m] + of(drafts, n, item.get("uid"), shared)))
    return shown or every, every, items


def same_pin(a, b):
    """2 the same finding, 0 another one, 1 the same number with nothing that settles it."""
    if a["uid"] and a["uid"] == b["uid"]:
        return 2
    notes = a["notes"] or b["notes"]             # a notes report counts every walk from 1, so there the words decide
    numbered = str(a["n"]) == str(b["n"])
    if not notes and not numbered:
        return 0
    if numbered and a["raw"] == b["raw"] and any(a["raw"]):
        return 2                                 # reworded, but the record it was written from is the same one
    if a["day"] and b["day"] and not (a["day"] == b["day"] if notes else same_day(a["day"], b["day"])):
        return 0
    if a["words"] & b["words"] or (not notes and (a["titles"] & b["titles"] or a["photos"] & b["photos"])):
        if notes and a["room"] and b["room"] and a["room"] != b["room"]:
            return 0
        return 1 if notes and a["shots"] and b["shots"] and not a["shots"] & b["shots"] else 2
    return 1 if numbered else 0


def shown_pins(path):
    """The pins the report of a workspace or a package shows."""
    def read(rel):
        try:
            if os.path.isdir(path):
                with open(os.path.join(path, "_pipeline", rel), encoding="utf-8") as f:
                    return json.load(f)
            with zipfile.ZipFile(path) as zf:
                return json.loads(member(zf, "_pipeline/" + rel) or b"[]")
        except (OSError, ValueError, zipfile.BadZipFile):
            return []
    return pin_records(read)[0]


def compare_pins(zip_path, ws):
    """(same, other, unsure): the pins an earlier package reports that this workspace has too, knows
    nothing about, or cannot tell. None when the package cannot be opened."""
    def from_ws(rel):
        try:
            with open(os.path.join(ws, "_pipeline", rel), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return []

    try:
        with zipfile.ZipFile(zip_path) as zf:
            def from_zip(rel):
                try:
                    return json.loads(member(zf, "_pipeline/" + rel) or b"[]")
                except ValueError:
                    return []
            theirs, _, their_items = pin_records(from_zip)
    except (OSError, zipfile.BadZipFile):
        return None
    _, ours, our_items = pin_records(from_ws)

    def facts(items):
        return [[i.get(k) for k in ("number", "uid", "created_at", "title", "description")]
                + [os.path.basename(str(p.get("path") or "")) for p in i.get("photos") or [] if isinstance(p, dict)]
                for i in items]
    if their_items and facts(their_items) == facts(our_items):
        return [t["n"] for t in theirs], [], []           # built from the same pins, however they were reworded
    best = [(t["n"], max([same_pin(t, o) for o in ours] or [0])) for t in theirs]
    return tuple(sorted(n for n, k in best if k == want) for want in (2, 0, 1))


def why_kept(zip_path, ws):
    """Why an earlier package is NOT replaced by the new one; None when it is.

    Any pin of its own is enough: it is another walk's, or it holds written items the
    new one has in no form. A notes report numbers every walk from 1, so the number
    and the date alone say nothing: two walks a day apart took each other's place."""
    def refs(pins):
        return ", ".join("#" + str(n) for n in pins[:6]) + (", ..." if len(pins) > 6 else "")

    found = compare_pins(zip_path, ws)
    if found is None:
        return "it cannot be opened, so nobody can say what would be lost with it"
    same, other, unsure = found
    if other:
        return f"it is another walk's report ({len(other)} of its pins are nowhere in this one: {refs(other)})"
    if unsure:
        return (f"it may be another walk's report: {refs(unsure)} there has the same number but other words, and nothing "
                "else tells the two apart")
    return None if same else "it does not say which pins it reports, so it may be another walk's report"


def same_day(a, b):
    """Within a day: the PDF route and the connector can disagree by a time zone."""
    from datetime import date
    try:
        return abs((date.fromisoformat(a) - date.fromisoformat(b)).days) <= 1
    except ValueError:
        return a == b


def md5_of(path):
    with open(path, "rb") as f:
        return hashlib.md5(f.read()).hexdigest()


def render_inputs(ws):
    """Checksum of what a render reads: the pins, the drafts, the order and added rows of the review sheet,
    the drawings cut, and the config without the keys no page shows. review_sheet.py records it with every
    render; when it differs now, the report in build/ is from before the last change."""
    def read(rel):
        try:
            with open(os.path.join(ws, "_pipeline", rel), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}
    cfg, sheet = read("build/report.config.json"), read("data/review_sheet.json")
    what = [read("data/items.json"), read("data/drafted_items.json"), sheet.get("order"), sheet.get("added"),
            read("build/sheet_clip_dims_jpg.json"),
            {k: v for k, v in cfg.items() if k[:1] != "_" and k not in ("delivery_folder", "fact_sources")}]
    return hashlib.md5(json.dumps(what, sort_keys=True).encode("utf-8")).hexdigest()


def not_rendered(ws):
    """True when something changed since the last render, or that render or a later update_report.py
    call stopped. A report rendered here by 0.9.18 or before has no record, and nothing is said about it."""
    try:
        with open(os.path.join(ws, "_pipeline", "build", "rendered.json"), encoding="utf-8") as f:
            was = json.load(f).get("inputs")
    except (OSError, ValueError):
        was = None
    return was is not None and was != render_inputs(ws)


def deliveries(path):
    """DELIVERIES of a workspace or of a package (.zip): one entry per delivery it made, was rebuilt from
    or replaced, a package's own one last, each with an id and the checksums of the files placed beside
    the package. [] when there is none (0.9.18 and before)."""
    try:
        if os.path.isdir(path):
            with open(os.path.join(path, DELIVERIES), encoding="utf-8") as f:
                return json.load(f)
        with zipfile.ZipFile(path) as zf:
            return json.loads(zf.read(DELIVERIES))
    except (OSError, ValueError, KeyError, zipfile.BadZipFile):
        return []


def foreign(zip_path, ws, seen=False):
    """True when this package says which delivery it is and this workspace neither made it nor comes from it."""
    theirs = deliveries(zip_path)
    return bool(theirs) and theirs[-1]["id"] not in [d["id"] for d in deliveries(ws) if seen or not d.get("left")]


def made_elsewhere(dest, stem, ws):
    """What to say when the folder holds this report as another chat changed it; None when it does not.

    Delivering over it would retire what was approved there. That is a newer version, one with the same
    number (a delivery cut off here, or --replace there), and any other one when this workspace has
    delivered before. A report built anew over an older one is a normal run."""
    m, best = DRAFT_STEM_RE.match(stem), None
    if not m:
        return None
    mine = int(m["a"]), int(m["b"])
    # under a name this workspace has not delivered yet, what it left alone before is not settled
    moved = base_of(last_name(ws) or stem).lower() != m["base"].lower()
    for z, b, theirs in packages(dest, m["base"]):
        if b.lower() != m["base"].lower() and not shares_history(z, ws) and (WALK_RE.search(b) or why_kept(z, ws)):
            continue                                 # another walk's report
        # a package from before 0.9.19 does not say whose it is, so there only a higher version counts
        other = foreign(z, ws, seen=True) and (theirs >= mine or deliveries(ws)) if deliveries(z) else theirs > mine
        other = other or moved and foreign(z, ws) and not why_kept(z, ws)
        if other and (compare_pins(z, ws) or [0])[0]:
            best = max(best or (theirs, 0, z), (theirs, os.path.getmtime(z), z))
    if not best:
        return None
    return (f"the folder already holds {os.path.basename(best[2])}, "
            + ("newer than this version" if best[0] > mine else "which another chat delivered")
            + f" (v{mine[0]}.{mine[1]} here). What was changed or approved there is not in this workspace. Rebuild from that "
            "package, then repeat there what was changed here since this workspace's last delivery:\n"
            f"  bash \"<plugin skill>/scripts/init_workspace.sh\" <new workspace> --from-package \"{best[2]}\"\n"
            "(the script in the plugin, not this workspace's copy; reference/revising.md, \"In a new session\". Only if the user "
            "wants to go on from the report here: add --keep-previous and leave out --replace; the other one then stays in the folder)")


def changed_there(path, src, again, ws):
    """True when the delivered file --replace is about to overwrite is neither the new file, nor one this
    workspace delivered, nor one the package it came with (`again`) still holds: somebody changed it there."""
    if not os.path.isfile(path) or md5_of(path) in [x for d in deliveries(ws) for x in d.get("files", [])]:
        return False
    crc = crc_of(path)
    if crc == crc_of(src):
        return False
    for z in again:
        try:
            with zipfile.ZipFile(z) as zf:
                return crc not in {i.CRC for i in zf.infolist() if not i.filename.startswith(PREV)}
        except (OSError, zipfile.BadZipFile):
            pass
    return True


def delivery_stem(name):
    """X-DRAFT-v0.2-2-Cover.docx -> x-draft-v0.2-2, the name one delivery's files share."""
    return re.sub(r"(?:-Cover|-Review|-convenience.*)?\.\w+$", "", name, flags=re.I).lower()


def accepted(xml):
    """A .docx part as it reads with its tracked changes accepted: what was deleted or moved away with
    Track Changes on is still in the file, pictures too. Word's own non-breaking hyphen is a hyphen."""
    xml = re.sub(r"<w:(del|moveFrom)(?: [^>]*)?(?<!/)>.*?</w:\1>", "", xml, flags=re.S)
    return re.sub(r"<w:noBreakHyphen ?/>", "<w:t>-</w:t>", xml)


def render_id(z):
    """The id gen_report.js stamped on the render this open .docx came from, or None."""
    m = re.search(r'name="PunchRender"[^>]*>\s*<[^>]*>([0-9a-f]+)<', (member(z, "docProps/custom.xml") or b"").decode("utf-8", "replace"))
    return m[1] if m else None


def around_items(z):
    """What an open body .docx shows around the items: [its lines before the first one, the pictures there,
    the lines of the headers and footers, the most pictures in one of them]. The contents list and
    the page numbers are Word's own to rewrite, and the red note above the list is there to be deleted."""
    def read(xml):
        xml = re.sub(r"<mc:Fallback>.*?</mc:Fallback>", "", xml, flags=re.S)
        # what a field shows, a page number say, is filled in when Word saves
        xml = re.sub(r'<w:fldChar [^>]*"separate".*?(?=<w:fldChar [^>]*"end")|<w:fldSimple .*?</w:fldSimple>', "", xml, flags=re.S)
        lines = [" ".join(html.unescape("".join(re.findall(r"<w:t(?: [^>]*)?>([^<]*)</w:t>", p))).split()) for p in xml.split("</w:p>")]
        return [t for t in lines if t], len(re.findall(r"<w:(?:drawing|pict|object)[ >]", xml))

    xml = accepted(z.read("word/document.xml").decode("utf-8", "replace"))
    front, toc = xml[:max(xml.find('w:val="Heading1"'), 0)], re.search(r"<w:instrText[^>]*>\s*TOC\b", xml)
    start = xml.rfind("<w:fldChar ", 0, toc.start()) if toc else -1
    if 0 <= start < len(front):
        depth, end = 0, len(front)
        for m in re.finditer(r'<w:fldChar [^>]*"(begin|end)"', front[start:]):
            depth += 1 if m[1] == "begin" else -1
            if not depth:
                end = start + m.start()
                break
        front = front[:start] + front[end:]
    lines, pictures = read(front)
    ours = r"DELETE PRIOR TO PRINTING, click any entry .* manually\." + ("" if toc else r"|Item \d+\..*")    # a list made plain text
    lines = [t for t in lines if not re.fullmatch(ours, t)]
    parts = [read(accepted(z.read(n).decode("utf-8", "replace"))) for n in z.namelist() if re.fullmatch(r"word/(?:header|footer)\d*\.xml", n)]
    return [lines, pictures, sorted({t for found, _ in parts for t in found}), max([n for _, n in parts] or [0])]


def grey(picture):
    """32x32 greyscale pixels of a picture (a path or an open file): what stays the same when Word compresses it."""
    from PIL import Image
    with Image.open(picture) as im:
        return im.convert("L").resize((32, 32)).tobytes()


def signature(picture):
    """Those pixels scaled by their own std so exposure differences do not dominate. Pure Python
    on purpose: numpy is not a pipeline dependency."""
    vals = [float(v) for v in (picture if isinstance(picture, bytes) else grey(picture))]
    mean = sum(vals) / len(vals)
    std = (sum((v - mean) ** 2 for v in vals) / len(vals)) ** 0.5 or 1.0
    return [v / std for v in vals]


def distance(a, b):
    """Mean squared difference between two signatures."""
    return sum((x - y) ** 2 for x, y in zip(a, b)) / len(a)


def same_pictures(a, b):
    """True when every item of report_text()'s lists `a` and `b` shows the same pictures in the same places,
    None when one of them is a kind that cannot be opened here, so that nobody can tell."""
    if [len(item) for item in a] != [len(item) for item in b]:
        return False
    pairs = [(x, y) for p, q in zip(a, b) for x, y in zip(p, q) if x != y]
    if any(distance(*(signature(base64.b64decode(v)) for v in pair)) > 0.05 for pair in pairs if "?" not in pair[0] + pair[1]):
        return False
    return None if any("?" in x + y for x, y in pairs) else True


def report_text(data):
    """What a person can have changed in a body .docx: its words from the first item on, the pictures of
    each item (their grey pixels, or "?" and a checksum for one that cannot be opened), the number of
    comments, and what stands around the items."""
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        xml = accepted(z.read("word/document.xml").decode("utf-8", "replace"))
        comments, around = member(z, "word/comments.xml") or b"", around_items(z)
        files = {}
        for rel in re.findall(r"<Relationship [^>]*>", (member(z, "word/_rels/document.xml.rels") or b"").decode("utf-8", "replace")):
            rid, target = re.search(r'\bId="([^"]+)"', rel), re.search(r'\bTarget="([^"]+)"', rel)
            if rid and target:
                files[rid[1]] = target[1][1:] if target[1].startswith("/") else "word/" + target[1]

        def pixels(rid):
            found = member(z, files.get(rid, "")) or b""
            try:
                return base64.b64encode(grey(io.BytesIO(found))).decode()
            except Exception:                        # a metafile or another kind Pillow cannot open
                return "?" + hashlib.md5(found).hexdigest()
        at = xml.find('w:val="Heading1"')
        xml = xml[max(at, 0):]
        pictures = [[pixels(rid) for rid in re.findall(r'r:embed="([^"]+)"', item)] for item in xml.split('w:val="Heading1"')]
    words = re.sub(r"\s+", "", html.unescape("".join(re.findall(r"<w:t(?: [^>]*)?>([^<]*)</w:t>", xml))))
    return words, pictures, comments.count(b"<w:comment "), around


def cover_text(data):
    """What a person can have changed on a cover: its words and the pictures it shows. Word keeps a
    fallback copy of every text box and renames parts when it saves, so neither is compared."""
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        words, shown = [], []
        for part in z.namelist():
            if not re.fullmatch(r"word/(document|header\d*|footer\d*)\.xml", part):
                continue
            xml = re.sub(r"<mc:Fallback>.*?</mc:Fallback>", "", accepted(z.read(part).decode("utf-8", "replace")), flags=re.S)
            words.append(re.sub(r"\s+", "", html.unescape("".join(re.findall(r"<w:t(?: [^>]*)?>([^<]*)</w:t>", xml)))))
            rels = (member(z, part.replace("word/", "word/_rels/") + ".rels") or b"").decode("utf-8", "replace")
            for rel in re.findall(r"<Relationship [^>]*>", rels):
                rid, target = re.search(r'Id="([^"]+)"', rel), re.search(r'Target="(media/[^"]+)"', rel)
                if rid and target and f'"{rid[1]}"' in xml:
                    shown.append(hashlib.md5(member(z, "word/" + target[1]) or b"").hexdigest())
    return sorted(w for w in words if w), sorted(shown)


def edited_since(path, zips, ws):
    """True when the body, cover or review sheet at `path` differs from the copy its package
    holds, "comments" when only Word comments were added, "around" when only what stands around the
    items changed (page 1, the contents page, the header or footer) and "both" when that did too, "pictures"
    when all that differs is a picture that cannot be opened here. With no package in the folder to compare
    with, this workspace's own copy serves; "unknown" when there is none, or when it differs and
    nothing says it is the render that was delivered."""
    name = os.path.basename(path)
    if not name.lower().endswith((".docx", ".xlsx")) or md5_of(path) in [x for d in deliveries(ws) for x in d.get("files", [])]:
        return False                                 # the very file this workspace put there
    inner = re.sub(r"(-DRAFT-v\d+\.\d+)-\d+(?=(?:-Cover)?\.docx$)", r"\1", name, flags=re.I)
    with open(path, "rb") as f:
        now = f.read()

    def copies():
        """(the file as it may have been delivered, whether it surely was)"""
        # an older version put back in the folder is compared with the one the package carries
        places = ("_pipeline/build/" + inner, PREV + name)
        for z in sorted(zips, key=lambda z: delivery_stem(os.path.basename(z)) != delivery_stem(name)):
            try:
                with zipfile.ZipFile(z) as zf:
                    yield from ((b, True) for b in [next(filter(None, (member(zf, p) for p in places)), None)] if b)
            except (OSError, zipfile.BadZipFile):
                continue
        for p in places:
            if os.path.isfile(os.path.join(ws, p)):
                with open(os.path.join(ws, p), "rb") as f:
                    yield f.read(), False

    if name.lower().endswith(".xlsx"):
        try:
            from review_sheet import has_edits, read_sheet
            if read_sheet(path, ())[2]:              # it holds its own values as exported
                return has_edits(path)
        except (Exception, SystemExit):
            pass
        inner = re.sub(r"-DRAFT-v\d+\.\d+(?:-\d+)?(?=-Review)", "", name, flags=re.I)
        return False if any(b == now for b, _ in copies()) else "unknown"
    for was, sure in copies():
        if was == now:
            return False
        try:
            if name.lower().endswith("-cover.docx"):
                if cover_text(now) == cover_text(was):
                    return False
            else:
                with zipfile.ZipFile(io.BytesIO(now)) as a, zipfile.ZipFile(io.BytesIO(was)) as b:
                    sure = sure or render_id(a) == render_id(b) is not None
                a, b = report_text(now), report_text(was)
                shown = same_pictures(a[1], b[1])
                if shown:
                    a = (a[0], b[1], *a[2:])           # the same ones, at most compressed by Word
                if a == b:
                    return False
                if sure and shown is None and a[:1] + a[2:] == b[:1] + b[2:]:
                    return "pictures"
                if sure and a[:2] + a[3:] == b[:2] + b[3:] and a[2] > b[2]:
                    return "comments"
                if sure and a[3] != b[3]:
                    return "around" if a[:3] == b[:3] else "both"
            if sure:
                return True
        except (KeyError, zipfile.BadZipFile):
            continue
    return "unknown"


def imported_from(ws, path):
    """What an import of this very file left open ([] when all of it came over); None when the
    file was never imported. Edited again after the import, it counts as a new one."""
    def read(rel):
        try:
            with open(os.path.join(ws, "_pipeline", rel), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def settled(p):
        """The point was acted on since: the saved photo is gone, or the draft now reads as asked."""
        if p.get("photo"):
            return not os.path.isfile(os.path.join(ws, "_pipeline", p["photo"]))
        if p.get("dropped"):
            return not out & set(p["dropped"])
        if p.get("row"):                         # a row added in the review sheet, taken out there
            return p["row"] not in [a.get("plangrid_ref") for a in read("data/review_sheet.json").get("added", [])]
        if p.get("photos_out"):
            return set(p["photos_out"]) <= {u for d in drafts for u in d.get("removed_photos") or []}
        if p.get("gone"):                        # each pin with the names it can have in omit or merges
            return sum(bool((out | merged) & set(names)) for names in p["gone"]) >= p.get("n", len(p["gone"]))
        now = next((d for d in drafts if p.get("key") in (str(d.get("uid")), str(d.get("number")))), {})
        return any(k in p and plain(now.get(p.get("field"))) == plain(p[k]) for k in ("want", "was"))

    with open(path, "rb") as f:
        md5 = hashlib.md5(f.read()).hexdigest()
    if path.lower().endswith(".xlsx"):
        return [] if md5 in read("data/review_sheet.json").get("imported", []) else None
    drafts = read("data/drafted_items.json")
    doc = drafts if isinstance(drafts, dict) else {"items": drafts}
    drafts = doc.get("items", [])
    out, merged = ({str(x).strip().lstrip("#") for x in named} for named in (
        doc.get("omit") or [], [m.get("from") for m in doc.get("merges") or []]))
    hit = [r for r in read("data/reviewed_docx.json").get("imported", []) if r.get("md5") == md5]
    return [p["text"] for p in hit[-1].get("open", []) if not settled(p)] if hit else None


def has_comments(path):
    try:
        with zipfile.ZipFile(path) as z:
            return b"<w:comment " in (member(z, "word/comments.xml") or b"")
    except (OSError, zipfile.BadZipFile):
        return False


def say_open(ws, path, how):
    """One line for an earlier file somebody has open: what is typed there and not saved cannot be seen here."""
    n = os.path.basename(path)
    if n.lower().endswith("-cover.docx"):
        return (f"WARNING     : {n} is open in Word. It stays in the folder, and what was changed in it is NOT in this version. ASK the "
                "user whether they changed it. A cover cannot be imported: a fact typed there (a name, an address, a date) goes in with "
                "update_report.py --set ... --deliver --fill-in; anything else they copy onto the new cover in Word")
    left = imported_from(ws, path)
    if left is not None:
        return ((f"WARNING     : {n} is still open in Word or Excel. Its wording as last saved was imported, so do not import it again; these "
                 f"points were left open, check each one before telling the user: {'; '.join(left)}." if left else
                 f"note        : {n} is still open in Word or Excel. What was saved in it was imported, so this version has it.")
                + " Only what was typed since is not here. If nobody has it open, the leftover ~$ file beside it can be deleted")
    return (f"WARNING     : {n} is open in Word or Excel. It stays in the folder, and what was changed in it"
            + (", the part already saved included," if how else "") + " is NOT in this version. ASK the user whether they "
            "changed it; if so, to save and close it, and then bring the edits into this version (run-order.md, section 8)")


def say_edited(ws, path, how, replaced=False):
    """One line for a delivered file somebody changed: what became of the change. replaced: this delivery
    puts a new file under the same name."""
    n = os.path.basename(path)
    kept = f"The edited file is kept inside the new package as {PREV}{n}."
    if not how:
        return f"note        : {n} was changed since it was delivered, at least saved again. {kept}"
    if how == "unknown" and imported_from(ws, path) is None:
        return (f"WARNING     : nobody can tell whether {n} was edited after it was delivered: its package is not in this folder "
                f"and nothing here is surely the file as it was delivered. If somebody edited it, those edits are NOT in this version. {kept} "
                f"Tell the user, and ask whether it was edited. If so: {bring_in(n, replaced)}")
    if n.lower().endswith("-cover.docx"):
        return (f"WARNING     : {n} was edited after it was delivered, and this version has the generated cover, without those "
                f"edits. {kept} Tell the user. A fact typed there (a name, an address, a date) goes in with update_report.py --set ... "
                f"--deliver --fill-in; anything else (a logo, a line of their own) they copy onto the new cover in Word. The edited cover: {SAVED}{n}")
    comments = " It carries Word comments: check that each one is in this version (scripts/read_comments.py)." \
        if n.lower().endswith(".docx") and has_comments(path) else ""
    left = imported_from(ws, path)
    if left:
        return (f"WARNING     : {n} was edited after it was delivered. Its wording was imported, so do not import it again; these "
                f"points were left open, check each one before telling the user: {'; '.join(left)}. {kept}{comments}")
    if left is not None:
        looks = " A change of looks alone (bold, a colour, a logo put in place of another) is not compared." if n.lower().endswith(".docx") else ""
        return (f"note        : {n} was edited after it was delivered; those edits were imported, so this version has them."
                f"{looks} {kept}{comments}")
    if how == "pictures":
        return (f"WARNING     : {n} was saved again after it was delivered, and it holds a picture that cannot be opened here, so "
                f"its photos could not be compared. If somebody replaced one, that is NOT in this version. {kept} Tell the user, and ask")
    if how == "comments":
        return (f"WARNING     : {n} got Word comments after it was delivered. Check that every change they ask for is in this "
                f"version before telling the user (scripts/read_comments.py {SAVED}{n}). {kept}")
    around = "" if how not in ("around", "both") else (       # an import only names it
        " What was put on page 1, on the contents page or in the header or footer is NOT in this version and cannot be imported: "
        "copy it over in Word.")
    if how == "around":
        return f"WARNING     : {n} was edited after it was delivered.{around} {kept} Tell the user.{comments}"
    return (f"WARNING     : {n} was edited after it was delivered, and those edits are NOT in this version. {kept} "
            f"Tell the user, ASK them to save the file if it is still open, and whether to bring the edits into this version. "
            f"On yes: {bring_in(n, replaced)}{around}{comments}")


def bring_in(name, replaced):
    """How the edits of a delivered file get into the version just delivered."""
    again = "" if replaced else " (or the file in the folder, when it is there again: that one was saved later)"
    script = "review_sheet.py import build" if name.lower().endswith(".xlsx") else "import_reviewed_docx.py"
    return (f"python3 scripts/{script} {SAVED}{name}{again} and then "
            "python3 scripts/update_report.py --deliver \"<this folder>\" --fill-in (run-order.md, section 8).")


def carried(ws, old, zips, again, overwritten, staged=""):
    """[(name, bytes)] for previous-versions/: what only a package about to be retired
    (`zips`) or overwritten (`again`) still holds, plus what this workspace was restored
    with. `old` are the folder's own files, written under their own names, never repeated.
    `staged` is this workspace's copy of the package being replaced, for when the one in the
    folder was cut short."""
    import zlib
    sums = {os.path.basename(p): crc_of(p) for p in old}
    out = []

    def add(name, data, unless_held=False):
        crc = zlib.crc32(data) & 0xFFFFFFFF
        stem, ext = os.path.splitext(name)
        n = 2
        if unless_held and (name in sums or crc in sums.values()):
            return                                       # the folder's own copy goes along already
        while name in sums:
            if sums[name] == crc:
                return
            name, n = f"{stem} ({n}){ext}", n + 1        # same name, other content: keep both
        sums[name] = crc
        out.append((name, data))

    for path in overwritten:
        with open(path, "rb") as f:
            add(os.path.basename(path), f.read())
    for z in zips + again:
        if z in again and not zipfile.is_zipfile(z) and zipfile.is_zipfile(staged):
            print(f"note        : {os.path.basename(z)} in the folder is incomplete; the earlier versions come from this "
                  "workspace's own copy of it")
            z, again = staged, again + [staged]
        try:
            with zipfile.ZipFile(z) as zf:
                for info in zf.infolist():
                    f = info.filename
                    if f.startswith(PREV) and not f.endswith("/") and f != SUPERSEDED:
                        add(f[len(PREV):], zf.read(info))
                    elif z not in again and (re.fullmatch(r"_pipeline/build/[^/]+-DRAFT-v[^/]+\.docx", f, re.I)
                                             or EDITED_RE.search(f)):
                        add(f.rsplit("/", 1)[1], zf.read(info), unless_held=True)
        except (OSError, zipfile.BadZipFile):
            print(f"WARNING     : {os.path.basename(z)} cannot be read; nothing could be carried over from it")
    mine = os.path.join(ws, PREV)
    for f in sorted(os.listdir(mine)) if os.path.isdir(mine) else []:
        if f != os.path.basename(SUPERSEDED) and os.path.isfile(os.path.join(mine, f)):
            with open(os.path.join(mine, f), "rb") as fh:
                add(f, fh.read())
    return out


def place(src, target):
    """Copy src into the destination: a .part first, and only a complete one takes the name.

    A copy cut off by a full disk, a dropped share or the shell's time limit then never
    stands under a report's name, and never in place of the delivery it was to replace."""
    part, size = target + ".part", os.path.getsize(src)

    def clear():
        try:
            os.remove(part)
        except OSError:
            if os.path.exists(part):
                place.one_left = True            # one leftover is enough: the other files go straight in
                try:
                    open(part, "wb").close()     # never a second full copy of the report beside the first
                except OSError:
                    pass
                print(f"note        : this folder would not let {os.path.basename(part)} be removed; it is an empty leftover of "
                      "the copy, not a report, and --prune clears it once deletes are allowed")
    if place.one_left and not os.path.exists(target):
        part = target
    try:
        shutil.copyfile(src, part)
        if os.path.getsize(part) != size:
            raise OSError("the copy came out short")
    except OSError as e:
        clear()
        sys.exit(f"ERROR: {os.path.basename(target)} could not be copied into {os.path.dirname(target)} ({e}). What was "
                 "there is untouched. Check the free space and that the folder is still connected, then deliver again.")
    try:
        if part != target:
            os.replace(part, target)
        return
    except OSError as e:
        why = e
    try:                                      # a folder that takes new files but no renames
        shutil.copyfile(src, target)
        if os.path.getsize(target) != size:
            raise OSError("the copy came out short")
    except OSError as e:
        sys.exit(f"ERROR: {os.path.basename(target)} could not be written ({e}; and the rename said: {why}). Is it open in "
                 f"Word or Excel? A complete copy is beside it as {os.path.basename(part)}. Close the file and deliver again.")
    clear()


place.one_left = False


def superseded_names(zf):
    """Earlier package names the new package lists as retired by it."""
    try:
        return [n.strip() for n in zf.read(SUPERSEDED).decode("utf-8").splitlines() if n.strip()]
    except KeyError:
        return []


def folder_name(dest):
    """How report.config.json names a delivery folder: its path below the session's mnt folder ("CTX2",
    "Projects/CTX2"), else its own name. None for the session outputs folder, which is no project folder."""
    import glob
    dest = os.path.normpath(os.path.abspath(dest))
    for mnt in [os.path.join(os.path.expanduser("~"), "mnt"), *glob.glob("/sessions/*/mnt")]:
        if dest.startswith(os.path.normpath(mnt) + os.sep):
            rel = os.path.relpath(dest, mnt).replace(os.sep, "/")
            return None if rel.split("/")[0] == "outputs" else rel
    return None if os.path.basename(dest) == "outputs" else os.path.basename(dest)


def crc_of(path):
    import zlib
    crc = 0
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            crc = zlib.crc32(chunk, crc)
    return crc & 0xFFFFFFFF


def only_holder(old_zip, held):
    """True when old_zip has an earlier version whose content is not among `held` (CRCs).
    A package made by 0.9.18 or before lists the one it replaced without taking those over."""
    try:
        with zipfile.ZipFile(old_zip) as zf:
            return any(i.filename.startswith(PREV) and not i.filename.endswith("/") and i.filename != SUPERSEDED
                       and i.CRC not in held for i in zf.infolist())
    except (OSError, zipfile.BadZipFile):
        return False


def prune(dest, zip_path=None):
    """Remove files from dest that sit, byte for byte, in a package's previous-versions/.

    Nothing is removed unless the package holds an identical copy (size and CRC); an
    earlier package goes only when the newer one also holds the earlier versions in it.
    A leftover .part of a delivered file goes too. Returns (removed, blocked) lists of file names.
    """
    if zip_path is None:
        # each report's package with the highest version; a same-version re-delivery (-2) wins by mtime
        best = {}
        for f in os.listdir(dest):
            m = re.search(r"^(.*)-DRAFT-v(\d+)\.(\d+)(?:-\d+)?\.zip$", f, re.I)
            if m:
                p = os.path.join(dest, f)
                key = (int(m.group(2)), int(m.group(3)), os.path.getmtime(p))
                if m.group(1) not in best or key > best[m.group(1)][0]:
                    best[m.group(1)] = (key, p)
        done = [prune(dest, p) for _, p in best.values() if os.path.isfile(p)]       # one may have retired the next
        return [n for r, _ in done for n in r], [n for _, b in done for n in b]
    removed, blocked = [], []
    with zipfile.ZipFile(zip_path) as zf:            # this report's names: the one it has, and those it had
        bases = tuple({(base_of(n) + "-DRAFT-v").lower() for n in [zip_path, *superseded_names(zf)]})
    for f in os.listdir(dest):
        # a copy cut short, or one this folder would not rename; never the only complete one
        if f.lower().startswith(bases) and f.lower().endswith(".part") and os.path.isfile(os.path.join(dest, f[:-5])) \
                and (not f.lower().endswith(".zip.part") or zipfile.is_zipfile(os.path.join(dest, f[:-5]))):
            try:
                os.remove(os.path.join(dest, f))
                removed.append(f)
            except OSError:
                blocked.append(f)
    with zipfile.ZipFile(zip_path) as zf:
        held = {i.CRC for i in zf.infolist()}
        for name in superseded_names(zf):
            p = os.path.join(dest, name)
            if "/" in name or os.path.abspath(p) == os.path.abspath(zip_path) or not os.path.isfile(p):
                continue
            if only_holder(p, held):
                print(f"kept        : {name} (it holds earlier versions that {os.path.basename(zip_path)} does not)")
                continue
            try:
                os.remove(p)
                removed.append(name)
            except OSError:
                blocked.append(name)
        for info in zf.infolist():
            if not info.filename.startswith(PREV) or info.filename.endswith("/") \
                    or info.filename == SUPERSEDED:
                continue
            name = info.filename[len(PREV):]
            p = os.path.join(dest, name)
            if "/" in name or not os.path.isfile(p) or delivery_stem(name) == delivery_stem(os.path.basename(zip_path)):
                continue                             # this package's own report never leaves
            if os.path.getsize(p) != info.file_size or crc_of(p) != info.CRC:
                continue
            if is_open(dest, name):
                print(f"kept        : {name} stays in the folder, somebody has it open; the next delivery tidies it away")
                continue
            try:
                os.remove(p)
                removed.append(name)
            except OSError:
                blocked.append(name)
    return removed, blocked


def report_cleanup(dest, zip_path, removed, blocked):
    zname = os.path.basename(zip_path)
    for n in removed:
        if n.lower().endswith(".part"):
            print(f"removed     : {n} (a leftover of an earlier copy)")
        elif n.lower().endswith(".zip"):
            print(f"replaced    : {n} (an earlier package; {zname} holds the current working files)")
        else:
            print(f"moved       : {n} -> {zname}:{PREV}{n}")
    parts = [n for n in blocked if n.lower().endswith(".part")]
    if len(blocked) > len(parts):
        folder = os.path.basename(os.path.normpath(dest))
        print(f"CLEANUP PENDING: {len(blocked) - len(parts)} earlier file(s) are safely inside {zname} under {PREV} "
              + (f"and {len(parts)} .part leftover(s) of a copy can go, " if parts else "")
              + f"but this folder does not allow deletes yet: {', '.join(blocked)}")
        # The permission prompt the app shows names one file and says nothing about
        # why. Field result 2026-09-23: the model asked with "I'll tidy them out of
        # the folder", and a user could not tell what was about to be deleted. So
        # the exact message is written here and posted BEFORE the permission call.
        print("  STEP 1. Post this message to the user, as written, before asking for permission:")
        print("  ----")
        print(f"  Claude is about to ask you to allow file deletion in the \"{folder}\" folder. Here is exactly "
              f"what I will delete, and why:")
        for n in blocked:
            print(f"  - {n}" + (" (a leftover of the copying, not a report)" if n in parts else ""))
        pkgs = [n for n in blocked if n.lower().endswith(".zip")]
        print(f"  These are the previous version of the report. The report files have identical copies "
              f"inside {zname}, in its {PREV} folder, so nothing is lost."
              + (f" The earlier package{'s' if len(pkgs) > 1 else ''} ({', '.join(pkgs)}) "
                 f"{'are' if len(pkgs) > 1 else 'is'} replaced by {zname}, which holds the current working "
                 f"files." if pkgs else "")
              + f" I delete only these {len(blocked)} file(s); nothing else in the folder is touched (your "
              f"Task Report and client-profile.json stay). If you decline, they simply stay in the folder.")
        print("  ----")
        print("  STEP 2. Ask for delete permission once (the allow_cowork_file_delete tool with the path of "
              f"{os.path.join(dest, blocked[0])}).")
        print("  STEP 3. If it was allowed, run:")
        print(f"  python3 scripts/package.py --prune \"{dest}\"")


def deliver_template(docx, dest, args):
    """An empty fill-in report: the body and its cover, nothing else. There is no
    data worth a package, and the user asked for the two Word files only. Never
    overwrites: an existing name gets the next free -2, -3, ... suffix."""
    stem = args.name or os.path.splitext(os.path.basename(docx))[0]
    cover = re.sub(r"\.docx$", "-Cover.docx", docx, flags=re.I)
    pairs = [(docx, ".docx")] + ([(cover, "-Cover.docx")] if os.path.isfile(cover) else [])
    suffix = free_suffix(dest, stem, [".docx"])
    print(f"destination : {dest}  (template only: body and cover, no package)")
    for src, tail in pairs:
        name = f"{stem}{suffix}{tail}"
        if args.dry_run:
            print(f"would deliver: {name}")
            continue
        place(src, os.path.join(dest, name))
        print(f"delivered   : {name}")
    return 0


def pick_pdfs(build, docx):
    """The PDFs --pdf delivers: the stapled one, else the newest of the body and of the cover.
    Until 0.9.19 the newest file won, which was the cover's one page when it was exported last."""
    mine = re.escape(os.path.splitext(os.path.basename(docx))[0])
    found = {}
    for f in os.listdir(build) if os.path.isdir(build) else []:
        m = re.fullmatch(mine + r"(?!\d)(.*)\.pdf", f, re.I)
        if m and "-edited-" not in m[1].lower():
            tail = m[1].lower()
            kind = "stapled" if "-stapled" in tail else "cover" if tail.startswith("-cover") else "body"
            found.setdefault(kind, []).append(os.path.join(build, f))
    body, cover, stapled = (newest(found.get(k, [])) for k in ("body", "cover", "stapled"))
    if stapled and body and os.path.getmtime(stapled) < os.path.getmtime(body):
        print(f"note        : {os.path.basename(stapled)} is older than {os.path.basename(body)}, so it is not delivered; "
              "staple again if the user wants the cover in front")
        stapled = None
    pdfs = [stapled] if stapled else [p for p in (body, body and cover) if p]
    if pdfs and os.path.getmtime(pdfs[0]) < os.path.getmtime(docx):
        print(f"WARNING     : {os.path.basename(pdfs[0])} is older than {os.path.basename(docx)}, so it may not have the last "
              "changes; run scripts/export_pdf.py on the report again, then deliver")
    return pdfs


def main():
    if "--prune" in sys.argv:
        ap = argparse.ArgumentParser(description="remove earlier versions already inside the newest package")
        ap.add_argument("--prune", required=True, metavar="DESTINATION")
        a = ap.parse_args()
        dest = os.path.abspath(a.prune)
        removed, blocked = prune(dest)
        for n in removed:
            print(f"removed     : {n} " + ("(a leftover of an earlier copy)" if n.lower().endswith(".part") else
                                           "(an earlier package, replaced by the newest one)" if n.lower().endswith(".zip")
                                           else f"(a copy is inside the newest package, {PREV})"))
        if blocked:
            print(f"ERROR: still not allowed to delete in {dest}: {', '.join(blocked)}")
            return 1
        if not removed:
            print("nothing to prune: no earlier version in this folder matches a copy inside the newest package")
        return 0

    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("workspace")
    ap.add_argument("destination")
    ap.add_argument("--keep-previous", action="store_true",
                    help="leave earlier versions beside the new delivery instead of moving them into "
                         "its package under previous-versions/")
    ap.add_argument("--name", default=None)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--replace", action="store_true",
                    help="overwrite an earlier delivery with the same stem instead of suffixing "
                         "(only when the user has asked for the earlier copy to be replaced)")
    ap.add_argument("--pdf", action="store_true",
                    help="also place the report's .pdf from _pipeline/build/ beside the zip "
                         "(only when the user asked for a PDF; it is a convenience copy)")
    ap.add_argument("--review-sheet", action="store_true",
                    help="also place the review .xlsx beside the zip (only when the user asked for it; "
                         "it is always inside the package)")
    ap.add_argument("--allow-placeholders", action="store_true",
                    help="deliver even though PROCESS-LOG, ISSUES-LIST, README or CLAUDE.md still "
                         "carry template text (tests and dry runs only)")
    ap.add_argument("--template-only", action="store_true",
                    help="an empty fill-in report (blank_template.py): deliver the body and the cover "
                         "only; no package, no review sheet, no client profile, no paperwork check")
    args = ap.parse_args()

    ws = os.path.abspath(args.workspace)
    dest = os.path.abspath(args.destination)
    if not os.path.isdir(os.path.join(ws, "_pipeline")):
        sys.exit(f"ERROR: {ws} has no _pipeline/ folder; is this the workspace?")
    if not os.path.isdir(dest):
        sys.exit(f"ERROR: destination {dest} does not exist")

    docx, xlsx = find_deliverables(ws)
    if not docx:
        sys.exit("ERROR: no rendered .docx under _pipeline/build/; render before delivering")
    if args.template_only:
        return deliver_template(docx, dest, args)
    stem = args.name or os.path.splitext(os.path.basename(docx))[0]
    for stop in (
            None if args.keep_previous else made_elsewhere(dest, stem, ws),
            "the report in _pipeline/build/ is from before the last changes (wording, order, facts or pins), or the last render or "
            "update_report.py call stopped with an error. If that call's changes are still missing, repeat it. Then render from "
            "_pipeline/ and deliver again:\n  RENDER_ONLY=1 bash scripts/run_pipeline.sh" if not_rendered(ws) else None):
        if stop and not args.dry_run:
            sys.exit(f"ERROR: nothing was delivered: {stop}")
        if stop:
            print(f"WARNING     : the delivery would stop: {stop}")
    unfilled = unfilled_paperwork(ws)
    if unfilled and not (args.allow_placeholders or args.dry_run):
        lines = "\n".join(f"  {rel}: still contains {marker!r}" for rel, marker in unfilled)
        sys.exit("ERROR: the paperwork still carries template text; write these sections before delivering "
                 "(scope decision, precedent pass, issues, README scope):\n" + lines +
                 "\n--allow-placeholders overrides for tests and dry runs.")
    if unfilled:
        for rel, marker in unfilled:
            print(f"WARNING     : {rel} still contains {marker!r}")
    # The cover is a separate file when cover_mode is "template"; deliver it
    # beside the body under the same suffix so the two stay paired.
    # With the reviewer's own cover, one a render made before that was said is not the report's.
    cfg_path = os.path.join(ws, "_pipeline", "build", "report.config.json")
    try:
        with open(cfg_path, encoding="utf-8") as f:
            cfg = json.load(f)
    except (OSError, ValueError):
        cfg = {}
    cover = re.sub(r"\.docx$", "-Cover.docx", docx, flags=re.I)
    cover = cover if os.path.isfile(cover) and has_cover(cfg) else None

    pdfs = pick_pdfs(os.path.join(ws, "_pipeline", "build"), docx) if args.pdf else []
    files, skipped = collect(ws, [docx, cover, xlsx, *pdfs])
    total = sum(os.path.getsize(f) for f in files)

    # One suffix for the whole delivery, so the zip and the .docx always share a
    # name and never collide with an earlier delivery.
    exts = [".zip", ".docx"] + (["-Cover.docx"] if cover else []) + ([".xlsx"] if xlsx and args.review_sheet else [])
    suffix = "" if args.replace else free_suffix(dest, stem, exts)
    zip_path = os.path.join(dest, f"{stem}{suffix}.zip")
    theirs = args.replace and zipfile.is_zipfile(zip_path) and foreign(zip_path, ws) and why_kept(zip_path, ws)
    if theirs:
        sys.exit(f"ERROR: nothing was delivered: {os.path.basename(zip_path)} in the folder is not this report: {theirs}. "
                 "Deliver without --replace; this one then takes the next free name.")
    beside = [(docx, f"{stem}{suffix}.docx")]
    if cover:
        beside.append((cover, f"{stem}{suffix}-Cover.docx"))
    if xlsx and args.review_sheet:
        xstem = os.path.splitext(os.path.basename(xlsx))[0]
        xname = f"{xstem}{suffix}.xlsx"
        # The review sheet's name carries no version (<report>-Review.xlsx), so a
        # v0.2 delivery found v0.1's sheet there and left it stale (field result
        # 2026-09-23). A later version's sheet takes the body's versioned stem.
        if not args.replace and os.path.exists(os.path.join(dest, xname)):
            xname = f"{stem}{suffix}-Review.xlsx"
        beside.append((xlsx, xname))
    if args.pdf:
        for pdf in pdfs:
            pstem = os.path.splitext(os.path.basename(pdf))[0]
            beside.append((pdf, f"{pstem}{suffix}.pdf"))
        if not pdfs:
            print(f"WARNING: --pdf given but _pipeline/build/ holds no PDF of {os.path.basename(docx)}; "
                  "run scripts/export_pdf.py on it first")

    print(f"workspace   : {ws}")
    print(f"destination : {dest}")
    print(f"package     : {os.path.basename(zip_path)}  ({len(files)} files, {total / 1048576:.1f} MB)")
    print(f"report      : {os.path.relpath(docx, ws)} -> {beside[0][1]}")
    if cover:
        print(f"cover       : {os.path.relpath(cover, ws)} -> {stem}{suffix}-Cover.docx  (separate file; body page 1 is blank for it)")
    else:
        print("cover       : none written (the reviewer's own cover; see cover_mode in the config)")
    if xlsx and args.review_sheet:
        xname = next(n for s, n in beside if s == xlsx)
        print(f"review sheet: {os.path.relpath(xlsx, ws)} -> {xname}")
    elif xlsx:
        print(f"review sheet: inside the package, {os.path.relpath(xlsx, ws).replace(os.sep, '/')}  "
              "(--review-sheet puts it beside the report)")
    else:
        print("review sheet: (none found; review_sheet.py export not run)")
    for pdf in pdfs:
        print(f"pdf         : {os.path.relpath(pdf, ws)} -> {next(n for s, n in beside if s == pdf)}  "
              "(convenience copy, LibreOffice pagination)")
    if skipped:
        by_reason = {}
        for reason, p in skipped:
            by_reason.setdefault(reason, []).append(p)
        for reason, paths in by_reason.items():
            shown = ", ".join(paths[:4]) + (f", +{len(paths) - 4} more" if len(paths) > 4 else "")
            print(f"not packaged: {len(paths)} ({reason}): {shown}")
    if suffix:
        print(f"note        : an earlier delivery exists; this one carries the '{suffix}' suffix. Nothing is overwritten.")
    if args.replace:
        existing = [n for _, n in beside if os.path.exists(os.path.join(dest, n))]
        if os.path.exists(zip_path):
            existing.append(os.path.basename(zip_path))
        if existing:
            print(f"note        : --replace overwrites {len(existing)} earlier file(s): {', '.join(existing)}")
    # Earlier versions of this report in the destination go INTO the new package
    # (previous-versions/<file>) and leave the folder, so the folder shows the
    # current version and the inputs only. They are removed only once the new zip
    # is verified to hold an identical copy of each.
    keep_names = {n for _, n in beside} | {os.path.basename(zip_path), "client-profile.json"}
    old, old_zips, other = ([], [], {}) if args.keep_previous else superseded(dest, stem, keep_names, ws)
    for z, why in {**other, **({} if args.keep_previous else other_walks(dest, stem, ws))}.items():
        print(f"kept        : {os.path.basename(z)} and its report files stay in the folder: {why}")
    # --replace overwrites this version's own files: what only they hold is carried too
    again = [zip_path] if args.replace and os.path.isfile(zip_path) else []
    staged = os.path.join(ws, "_pipeline", "build", "_scratch", os.path.basename(zip_path))
    edited = [(p, how) for p, how in ((p, edited_since(p, old_zips, ws)) for p in old) if how]
    lost = [os.path.join(dest, n) for src, n in beside if args.replace and changed_there(os.path.join(dest, n), src, again, ws)]
    edited += [(p, edited_since(p, again, ws)) for p in lost]
    others = [z for z in again if foreign(z, ws)]     # another chat's report under this name: kept like an earlier version
    back = carried(ws, old, old_zips + others, [z for z in again if z not in others], lost, staged)
    if old:
        print(f"earlier     : {len(old)} file(s) of earlier versions go inside the new package under {PREV}: "
              + ", ".join(os.path.basename(p) for p in old))
    if back:
        print(f"carried over: {len(back)} file(s) of versions before those go along, under {PREV}: "
              + ", ".join(n for n, _ in back))
    for p, how in edited:
        if p in lost or not is_open(dest, os.path.basename(p)):      # lost: this delivery takes its name, open or not
            print(say_edited(ws, p, how, p in lost))
    for p in old:
        if is_open(dest, os.path.basename(p)):
            print(say_open(ws, p, dict(edited).get(p)))
    if old_zips:
        print(f"superseded  : {len(old_zips)} earlier package(s), replaced by this one and never packed into it: "
              + ", ".join(os.path.basename(p) for p in old_zips))
    if args.dry_run:
        for f in files:
            print("  ", os.path.relpath(f, ws))
        return 0

    # The edited files leave the folder, so the import finds them here (never packaged: the package has them).
    for p, _ in edited:
        os.makedirs(os.path.join(ws, "_pipeline", SAVED), exist_ok=True)
        shutil.copyfile(p, os.path.join(ws, "_pipeline", SAVED, os.path.basename(p)))

    # On record before anything is placed: a delivery cut off half way is still this workspace's own.
    made = deliveries(ws)
    made += [d[-1] for d in map(deliveries, old_zips) if d and d[-1]["id"] not in [x["id"] for x in made]]
    # packages this delivery leaves in the folder (another walk's, --keep-previous): settled, so no stop for them next time
    made += [{"id": d[-1]["id"], "left": True} for d in (deliveries(os.path.join(dest, f)) for f in sorted(os.listdir(dest)) if f.lower().endswith(".zip"))
             if d and d[-1]["id"] not in [x["id"] for x in made]]
    made.append({"id": uuid.uuid4().hex[:12], "name": f"{stem}{suffix}", "files": [md5_of(src) for src, _ in beside]})
    # the folder too, for a later `update_report.py --deliver` without one
    folder = folder_name(dest)
    if cfg and folder and cfg.get("delivery_folder") != folder:
        with open(cfg_path, "w", encoding="utf-8") as f:
            json.dump({**cfg, "delivery_folder": folder}, f, indent=2)
    record = os.path.join(ws, *DELIVERIES.split("/"))
    os.makedirs(os.path.dirname(record), exist_ok=True)
    with open(record, "w", encoding="utf-8") as f:
        json.dump(made, f, indent=1)
    files = [f for f in files if os.path.abspath(f) != record] + [record]

    # Built and checked in the workspace; only a finished zip reaches the destination.
    staging = os.path.dirname(staged)
    os.makedirs(staging, exist_ok=True)
    building = staged + ".part"               # the staged copy of an earlier try may be the last holder of a version
    expected = len(files) + len(old) + len(back) + (1 if old_zips else 0)

    def method(path):
        return zipfile.ZIP_STORED if path.lower().endswith(STORED_SUFFIXES) else zipfile.ZIP_DEFLATED

    with zipfile.ZipFile(building, "w", zipfile.ZIP_DEFLATED) as zf:
        for f in files:
            zf.write(f, os.path.relpath(f, ws), compress_type=method(f))
        for p in old:
            zf.write(p, PREV + os.path.basename(p), compress_type=method(p))
        for name, data in back:
            zf.writestr(PREV + name, data, compress_type=method(name))
        if old_zips:
            zf.writestr(SUPERSEDED, "\n".join(os.path.basename(p) for p in old_zips) + "\n")
    with zipfile.ZipFile(building) as zf:
        n = len(zf.namelist())
        bad = zf.testzip()
    if n != expected or bad:
        sys.exit(f"ERROR: the package built in {staging} holds {n} entries of {expected} counted"
                 + (f" and {bad} fails its CRC" if bad else "")
                 + "; nothing was written to the destination. Deliver again.")
    os.replace(building, staged)
    place(staged, zip_path)
    print(f"package size: {os.path.getsize(zip_path) / 1048576:.1f} MB, checked before the copy")

    for src, name in beside:
        target = os.path.join(dest, name)
        existed = os.path.exists(target)
        if existed and not args.replace:
            print(f"WARNING: {name} already exists in the destination; left as is, the copy inside the zip is current")
            continue
        place(src, target)
        print(f"delivered   : {name}" + ("  (replaced)" if existed else ""))
    print(f"delivered   : {os.path.basename(zip_path)}")

    # The client profile (client name, address, EP number, inspector, cover
    # settings) travels inside the package, at its root; prefill_config.py reads
    # it from the newest package in the folder, so the next report starts from
    # it without a loose file beside the report.
    if old or old_zips:
        removed, blocked = prune(dest, zip_path)
        report_cleanup(dest, zip_path, removed, blocked)
    return 0


if __name__ == "__main__":
    sys.exit(main())
