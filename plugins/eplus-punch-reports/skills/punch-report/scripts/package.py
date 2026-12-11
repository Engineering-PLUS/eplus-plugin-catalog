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
               an existing file.
--pdf          also place the newest .pdf from _pipeline/build/ beside the zip
               (only when the user asked for a PDF; it is a convenience copy)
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
    reproducible from the data and clutter the reviewer's view)
  - photos in plangrid_pull/photos/ that no item in data/items.json uses (a
    project-wide pull carries every visit's photos; field result 2026-10-06:
    a 36-item report packaged all 163 photos of a 94-task project, 127 MB)

How it is written. The zip is built in _pipeline/build/_scratch/ and checked
there (every entry counted, every CRC read back), and only a finished, checked
zip is copied into the destination, so a run cut short never leaves a
half-written file in the user's folder. Photos, PDFs and Office files are
stored, not recompressed: they are already compressed, and deflating them only
costs time. Field result 2026-10-06: deflating a 130 MB package straight into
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
nothing about) is not superseded: it and its report files stay where they are.
A report file somebody edited in Word since it was delivered is named, because
its edits are in previous-versions/ and not in the new report. The desktop app allows deletes in a connected folder only
after the user grants it once per folder; until then the script prints
CLEANUP PENDING with the files and the follow-up command,
`package.py --prune <destination>`, which removes exactly the files the newest
package holds a verified copy of. --keep-previous leaves earlier versions where
they are. If the stem itself is taken, every delivered file gets the next free
"-2", "-3", ... suffix; with --replace, files of the same stem are overwritten
in place instead.

Exit status is non-zero if the workspace has no _pipeline/, if the destination
is missing, if no rendered .docx exists, or if the zip written does not contain
every file that was counted.
"""
import argparse
import html
import io
import json
import os
import re
import shutil
import sys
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
# export_pdf.py's copies (and their stapled form); a PDF the user exported from Word is theirs
CONVENIENCE_RE = re.compile(r"-convenience(?:-stapled|-\d+)*\.pdf$", re.I)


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
            if f.startswith("~$"):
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
            elif low.endswith((".docx", ".xlsx")) and os.path.abspath(full) not in keep_abs:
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


def superseded(dest, stem, keep_names, ws):
    """Earlier deliveries of the same report in dest: every version up to this one,
    as (files to carry under previous-versions/, earlier packages to retire, and
    {package: its pins} for the packages of another walk, left alone with their files).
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
    other = {z: foreign_pins(z, ws) for z in zips}
    other = {z: pins for z, pins in other.items() if pins}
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


def foreign_pins(zip_path, ws):
    """Pins an earlier package reports that this workspace knows nothing about.

    Any at all means the new package does not replace it: it is another walk's, or
    it holds written items the new one has in no form. Pins
    are compared by number and creation date, because a notes report numbers
    every walk from 1. A package too old or too broken to say gives none.
    """
    def day(m):
        return str(m.get("created_at") or "")[:10]

    def read(rel, default):
        try:
            with open(os.path.join(ws, "_pipeline", rel), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return default

    try:
        with zipfile.ZipFile(zip_path) as zf:
            master = json.loads(member(zf, "_pipeline/build/master_report_items.json") or b"[]")
        theirs = {int(m["plangrid_ref"].lstrip("#")): day(m) for m in master if m["plangrid_ref"].lstrip("#").isdigit()}
        drafted = read("data/drafted_items.json", [])
        drafted = drafted.get("items", []) if isinstance(drafted, dict) else drafted
        ours = {int(i["number"]): day(i) for i in read("data/items.json", [])}
        # a pin a narrower scope left out of items.json keeps its draft
        drafts = {int(d["number"]) for d in drafted} - set(ours)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, zipfile.BadZipFile):
        return []
    return sorted(n for n, d in theirs.items()
                  if n not in drafts and (n not in ours or (d and ours[n] and not same_day(d, ours[n]))))


def same_day(a, b):
    """Within a day: the PDF route and the connector can disagree by a time zone."""
    from datetime import date
    try:
        return abs((date.fromisoformat(a) - date.fromisoformat(b)).days) <= 1
    except ValueError:
        return a == b


def delivery_stem(name):
    """X-DRAFT-v0.2-2-Cover.docx -> x-draft-v0.2-2, the name one delivery's files share."""
    return re.sub(r"(?:-Cover|-Review|-convenience.*)?\.\w+$", "", name, flags=re.I).lower()


def report_text(data):
    """What a person can have changed in a body .docx: its words from the first item on
    (Word rewrites the contents list above it by itself), its pictures and comments."""
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        xml = z.read("word/document.xml").decode("utf-8", "replace")
        comments = member(z, "word/comments.xml") or b""
    at = xml.find('w:val="Heading1"')
    xml = xml[max(at, 0):]
    words = re.sub(r"\s+", "", html.unescape("".join(re.findall(r"<w:t(?: [^>]*)?>([^<]*)</w:t>", xml))))
    return words, xml.count("r:embed="), comments.count(b"<w:comment ")


def edited_since(path, zips):
    """True when the body or review sheet at `path` differs from the copy its own package holds."""
    name = os.path.basename(path)
    if name.lower().endswith(".xlsx"):
        try:
            from review_sheet import has_edits
            return has_edits(path)
        except (Exception, SystemExit):
            return False
    if name.lower().endswith("-cover.docx") or not name.lower().endswith(".docx"):
        return False
    inner = re.sub(r"(-DRAFT-v\d+\.\d+)-\d+(?=\.docx$)", r"\1", name, flags=re.I)
    for z in sorted(zips, key=lambda z: delivery_stem(os.path.basename(z)) != delivery_stem(name)):
        try:
            with zipfile.ZipFile(z) as zf:
                was = member(zf, "_pipeline/build/" + inner)
            if was is not None:
                with open(path, "rb") as f:
                    return report_text(f.read()) != report_text(was)
        except (OSError, KeyError, zipfile.BadZipFile):
            continue
    return False


def carried(ws, old, zips, again, overwritten):
    """[(name, bytes)] for previous-versions/: what only a package about to be retired
    (`zips`) or overwritten (`again`) still holds, plus what this workspace was restored
    with. `old` are the folder's own files, written under their own names, never repeated."""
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
        try:
            with zipfile.ZipFile(z) as zf:
                for info in zf.infolist():
                    f = info.filename
                    if f.startswith(PREV) and not f.endswith("/") and f != SUPERSEDED:
                        add(f[len(PREV):], zf.read(info))
                    elif z not in again and re.fullmatch(r"_pipeline/build/[^/]+-DRAFT-v[^/]+\.docx", f, re.I):
                        add(f.rsplit("/", 1)[1], zf.read(info), unless_held=True)
        except (OSError, zipfile.BadZipFile):
            print(f"WARNING     : {os.path.basename(z)} cannot be read; nothing could be carried over from it")
    mine = os.path.join(ws, PREV)
    for f in sorted(os.listdir(mine)) if os.path.isdir(mine) else []:
        if f != os.path.basename(SUPERSEDED) and os.path.isfile(os.path.join(mine, f)):
            with open(os.path.join(mine, f), "rb") as fh:
                add(f, fh.read())
    return out


def superseded_names(zf):
    """Earlier package names the new package lists as retired by it."""
    try:
        return [n.strip() for n in zf.read(SUPERSEDED).decode("utf-8").splitlines() if n.strip()]
    except KeyError:
        return []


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
    Returns (removed, blocked) lists of file names.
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
        done = [prune(dest, p) for _, p in best.values()]
        return [n for r, _ in done for n in r], [n for _, b in done for n in b]
    removed, blocked = [], []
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
            if "/" in name or not os.path.isfile(p):
                continue
            if os.path.getsize(p) != info.file_size or crc_of(p) != info.CRC:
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
        if n.lower().endswith(".zip"):
            print(f"replaced    : {n} (an earlier package; {zname} holds the current working files)")
        else:
            print(f"moved       : {n} -> {zname}:{PREV}{n}")
    if blocked:
        folder = os.path.basename(os.path.normpath(dest))
        print(f"CLEANUP PENDING: {len(blocked)} earlier file(s) are safely inside {zname} under {PREV} "
              f"but this folder does not allow deletes yet: {', '.join(blocked)}")
        # The permission prompt the app shows names one file and says nothing about
        # why. Field result 2026-09-23: the model asked with "I'll tidy them out of
        # the folder", and a user could not tell what was about to be deleted. So
        # the exact message is written here and posted BEFORE the permission call.
        print("  STEP 1. Post this message to the user, as written, before asking for permission:")
        print("  ----")
        print(f"  Claude is about to ask you to allow file deletion in the \"{folder}\" folder. Here is exactly "
              f"what I will delete, and why:")
        for n in blocked:
            print(f"  - {n}")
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
        shutil.copy2(src, os.path.join(dest, name))
        print(f"delivered   : {name}")
    return 0


def main():
    if "--prune" in sys.argv:
        ap = argparse.ArgumentParser(description="remove earlier versions already inside the newest package")
        ap.add_argument("--prune", required=True, metavar="DESTINATION")
        a = ap.parse_args()
        dest = os.path.abspath(a.prune)
        removed, blocked = prune(dest)
        for n in removed:
            print(f"removed     : {n} " + ("(an earlier package, replaced by the newest one)" if n.lower().endswith(".zip")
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
                    help="also place the newest .pdf from _pipeline/build/ beside the zip "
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
    unfilled = unfilled_paperwork(ws)
    if unfilled and not (args.allow_placeholders or args.dry_run):
        lines = "\n".join(f"  {rel}: still contains {marker!r}" for rel, marker in unfilled)
        sys.exit("ERROR: the paperwork still carries template text; write these sections before delivering "
                 "(scope decision, precedent pass, issues, README scope):\n" + lines +
                 "\n--allow-placeholders overrides for tests and dry runs.")
    if unfilled:
        for rel, marker in unfilled:
            print(f"WARNING     : {rel} still contains {marker!r}")
    stem = args.name or os.path.splitext(os.path.basename(docx))[0]
    # The cover is a separate file when cover_mode is "template"; deliver it
    # beside the body under the same suffix so the two stay paired.
    cover = re.sub(r"\.docx$", "-Cover.docx", docx, flags=re.I)
    cover = cover if os.path.isfile(cover) else None

    pdf = None
    if args.pdf:
        build = os.path.join(ws, "_pipeline", "build")
        mine = os.path.splitext(os.path.basename(docx))[0].lower()
        pdf = newest([os.path.join(build, f) for f in os.listdir(build)
                      if f.lower().endswith(".pdf") and f.lower().startswith(mine)]) if os.path.isdir(build) else None
    files, skipped = collect(ws, [docx, cover, xlsx, pdf])
    total = sum(os.path.getsize(f) for f in files)

    # One suffix for the whole delivery, so the zip and the .docx always share a
    # name and never collide with an earlier delivery.
    exts = [".zip", ".docx"] + (["-Cover.docx"] if cover else []) + ([".xlsx"] if xlsx and args.review_sheet else [])
    suffix = "" if args.replace else free_suffix(dest, stem, exts)
    zip_path = os.path.join(dest, f"{stem}{suffix}.zip")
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
        if pdf:
            pstem = os.path.splitext(os.path.basename(pdf))[0]
            beside.append((pdf, f"{pstem}{suffix}.pdf"))
        else:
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
    if pdf:
        print(f"pdf         : {os.path.relpath(pdf, ws)} -> {beside[-1][1]}  (convenience copy, LibreOffice pagination)")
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
    for z, pins in other.items():
        print(f"kept        : {os.path.basename(z)} and its report files stay in the folder: it is another walk's report "
              f"({len(pins)} of its pins are nowhere in this one: {', '.join('#' + str(n) for n in pins[:6])}"
              + (", ..." if len(pins) > 6 else "") + ")")
    # --replace overwrites this version's own package and body: what only they hold is carried too
    again = [zip_path] if args.replace and os.path.isfile(zip_path) else []
    body_now = os.path.join(dest, beside[0][1])
    edited = [p for p in old if edited_since(p, old_zips)]
    lost = [body_now] if again and os.path.isfile(body_now) and edited_since(body_now, again) else []
    back = carried(ws, old, old_zips, again, lost)
    if old:
        print(f"earlier     : {len(old)} file(s) of earlier versions go inside the new package under {PREV}: "
              + ", ".join(os.path.basename(p) for p in old))
    if back:
        print(f"carried over: {len(back)} file(s) of versions before those go along, under {PREV}: "
              + ", ".join(n for n, _ in back))
    for p in edited + lost:
        n = os.path.basename(p)
        how = ("scripts/review_sheet.py import build <that file>" if n.lower().endswith(".xlsx")
               else "scripts/read_comments.py and scripts/import_reviewed_docx.py (reference/revising.md)")
        print(f"WARNING     : {n} was edited after it was delivered, and those edits are NOT in this version. "
              f"The edited file is kept inside the new package as {PREV}{n}. Tell the user, and bring the edits in with {how}.")
    if old_zips:
        print(f"superseded  : {len(old_zips)} earlier package(s), replaced by this one and never packed into it: "
              + ", ".join(os.path.basename(p) for p in old_zips))
    if args.dry_run:
        for f in files:
            print("  ", os.path.relpath(f, ws))
        return 0

    # Built and checked in the workspace; only a finished zip reaches the destination.
    staging = os.path.join(ws, "_pipeline", "build", "_scratch")
    os.makedirs(staging, exist_ok=True)
    staged = os.path.join(staging, os.path.basename(zip_path))
    expected = len(files) + len(old) + len(back) + (1 if old_zips else 0)

    def method(path):
        return zipfile.ZIP_STORED if path.lower().endswith(STORED_SUFFIXES) else zipfile.ZIP_DEFLATED

    with zipfile.ZipFile(staged, "w", zipfile.ZIP_DEFLATED) as zf:
        for f in files:
            zf.write(f, os.path.relpath(f, ws), compress_type=method(f))
        for p in old:
            zf.write(p, PREV + os.path.basename(p), compress_type=method(p))
        for name, data in back:
            zf.writestr(PREV + name, data, compress_type=method(name))
        if old_zips:
            zf.writestr(SUPERSEDED, "\n".join(os.path.basename(p) for p in old_zips) + "\n")
    with zipfile.ZipFile(staged) as zf:
        n = len(zf.namelist())
        bad = zf.testzip()
    if n != expected or bad:
        sys.exit(f"ERROR: the package built in {staging} holds {n} entries of {expected} counted"
                 + (f" and {bad} fails its CRC" if bad else "")
                 + "; nothing was written to the destination. Deliver again.")
    shutil.copyfile(staged, zip_path)
    if os.path.getsize(zip_path) != os.path.getsize(staged):
        sys.exit(f"ERROR: the copy of {os.path.basename(zip_path)} in the destination is incomplete; deliver again")
    print(f"package size: {os.path.getsize(zip_path) / 1048576:.1f} MB, checked before the copy")

    for src, name in beside:
        target = os.path.join(dest, name)
        existed = os.path.exists(target)
        if existed and not args.replace:
            print(f"WARNING: {name} already exists in the destination; left as is, the copy inside the zip is current")
            continue
        shutil.copy2(src, target)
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
