#!/usr/bin/env python3
"""
review_sheet.py, the bulk-edit path for a rendered punch report.

Why it exists: a rendered .docx is a compiled artifact. Small edits are fine in
Word (item headings use Word's own numbering, so deleting an item renumbers the
rest). But rewording, dropping, reordering or adding several items by hand in the
docx is error prone and gets overwritten on the next render. Instead, round-trip
through a spreadsheet.

    python3 review_sheet.py export build            # -> build/<report>-Review.xlsx
    #   ... reviewer edits the yellow columns in Excel ...
    python3 review_sheet.py import build build/<report>-Review.xlsx
    RENDER_ONLY=1 bash scripts/run_pipeline.sh

The export lands in the build folder under the report's own stem (the
output_filename in report.config.json minus its -DRAFT-vN.N suffix, plus
-Review.xlsx), which is the name package.py delivers it under. run_pipeline.sh
exports it after every verified render, so nobody has to remember the
command. -o overrides the path. Field result 2026-09-14: the old default wrote
Report-Review.xlsx into the current directory and a worker needed five
attempts to land the file where the packager looks.

One row per item. Yellow cells are reviewer-owned and editable, grey cells are
generated and are ignored on import, so photo paths and sheet clips cannot be
corrupted by editing the sheet. A timestamped .bak.json is written before any
change is applied.

Reviewer-owned columns:
    Include?          N (or No) drops the item from the report, Y or nothing keeps it; any
                      other word stops the import and is named
    Order             spaced by 10, change to reorder; anything but a number stops the import
                      and is named (empty is allowed on a new row)
    Title
    Description
    Corrective Action
    Editor Note       cleared to remove the red internal box

PlanGrid ref is the permanent link back to the source and is never renumbered.
When two PlanGrid tasks share a number the second reads "#7 (2)", and the hidden
copy carries each task's uid: until 0.9.19 the two were one row here, and an
import left one finding out of the report with the other's text on its photo.
A new row with a blank PlanGrid ref inserts a new item (photo-less); it comes
back on the next export with the ref R1, R2, ... so it can be edited again. Such
a number is never given twice, and each row has an id of its own (its uid): a
sheet from before R1 was taken out, or from another chat whose R1 is another
finding, changes nothing on the R1 that is here now and is named.

Where an import goes. The render rebuilds master_report_items.json from
data/drafted_items.json every time, so the import writes there (through
update_report.py: wording, dropped pins, the PROCESS-LOG line). What that file
cannot hold, the order and the added rows, goes to data/review_sheet.json, and
run_pipeline.sh puts it back on the master after every build:

    python3 review_sheet.py apply build

Until 0.9.18 the import edited the master itself and the next render threw the
whole review away without a word. Only cells the reviewer changed are imported:
the export keeps its own values on a hidden sheet, so a sheet sent out before
another edit does not put the old wording back. When a sheet of the same export
was imported before, a change it no longer has (N set back to Y, the first
wording restored) is named with the command that takes it back; nothing is
changed for it. An edited sheet still in build/
that was never imported is set aside under its own name, never overwritten. The
report and its cover get the same protection:

    python3 review_sheet.py aside build       # before the render: move an edited .docx aside
    python3 review_sheet.py rendered build    # after it: record the files, and what they were rendered from

package.py compares that record with the data and delivers no report from before
the last change.
"""
import argparse
import datetime
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import uuid

try:
    from openpyxl import Workbook, load_workbook
    from openpyxl.styles import Alignment, Font, PatternFill
except ImportError:
    sys.exit("openpyxl required:  bash scripts/install_deps.sh")

MASTER = "master_report_items.json"
SHEET, BASELINE = "Punch items", "_exported"     # BASELINE: hidden, the editable cells as exported
STATE = "review_sheet.json"                       # in data/: order, added rows, sheets already imported
NOTES_RUNS = "notes_runs.json"                    # in data/: how each run of notes_to_items.py renumbered the items
RENDERED = "rendered.json"                        # in build/: the .docx files as rendered, and those set aside
TEXT = {"Title": "title", "Description": "description", "Corrective Action": "corrective_action",
        "Editor Note": "editor_note"}

EDITABLE = ["Include?", "Order", "Title", "Description", "Corrective Action", "Editor Note"]
HEADERS = ["Include?", "Order", "PlanGrid ref", "Title", "Description", "Corrective Action",
           "Editor Note", "Sheet", "Date Recorded", "Deleted in PlanGrid", "Photos", "Origin",
           "Confidence", "Precedent basis", "Field engineer's original note"]

YELLOW = PatternFill("solid", fgColor="FFF2CC")
GREY = PatternFill("solid", fgColor="EDEDED")
# printed in column A under the list, where a reviewer types new items too
LEGEND = ("Yellow = editable by reviewer.", "Grey = generated, edits here are ignored on import.",
          "Include? = N drops the item. Order reorders. Blank PlanGrid ref on a new row inserts an item.")
HEAD = PatternFill("solid", fgColor="44546A")


def data_path(build, name):
    return os.path.join(os.path.dirname(os.path.abspath(build)), "data", name)


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save(path, obj):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False)


def digest(path):
    with open(path, "rb") as f:
        return hashlib.md5(f.read()).hexdigest()


def number_in(ref):
    """The PlanGrid number in a ref: "7" for "#7" and for "#7 (2)"; "" for a row the reviewer added."""
    m = re.match(r"#?(\d+)(?:\s*\(\d+\))?$", ref)
    return m.group(1) if m else ""


def cell(v):
    if isinstance(v, datetime.datetime):               # a date typed in Excel
        return v.strftime("%m/%d/%Y")
    return "" if v is None else str(v).replace("\r\n", "\n").strip()


def number(v, default=1e9):
    try:
        return float(v) if math.isfinite(float(v)) else default
    except (TypeError, ValueError):
        return default


def read_rows(ws):
    """The sheet's item rows as {header: text}; empty rows skipped. A finding typed on a legend row is a
    new item like any other: until 0.9.19 the row was skipped with everything on it, without a word."""
    it = ws.iter_rows(values_only=True)
    head = [cell(v) for v in next(it, ())]
    rows = []
    for r in it:
        r = [cell(v) for v in r]
        if r[0] in LEGEND:
            r[0] = ""
        if any(r):
            rows.append({h: v for h, v in zip(head, r) if h})
    return rows


def master_rows(master):
    """What an export of this master puts in the editable columns, keyed by PlanGrid ref."""
    from update_report import task_refs
    return {ref: {"uid": m.get("uid") or "", "Include?": "Y", "Order": str((i + 1) * 10),
                  "note": cell(m.get("field_note_original")), **{h: cell(m.get(f)) for h, f in TEXT.items()}}
            for i, (ref, m) in enumerate(zip(task_refs(master), master))}


def by_ref(rows):
    """{ref: row}. A ref the sheet holds twice (a copied row, or a sheet from before 0.9.19 with two
    tasks numbered 7) counts as the next one with that number, in the sheet's order."""
    out = {}
    for r in rows:
        ref, n = re.sub(r"\s*\(1\)$", "", r.get("PlanGrid ref", "")), 2
        while ref in out:
            ref, n = f"{r['PlanGrid ref']} ({n})", n + 1
        out[ref] = r
    return out


def read_sheet(xlsx, master):
    """(rows, the editable cells as they were exported keyed by ref, whether the sheet says so itself).
    `master` stands in for the export on a sheet written before 0.9.19, which has no hidden copy."""
    wb = load_workbook(xlsx)
    rows = read_rows(wb[SHEET] if SHEET in wb.sheetnames else wb.active)
    now = master_rows(master)
    if BASELINE in wb.sheetnames:
        base = by_ref(read_rows(wb[BASELINE]))
        for ref, r in base.items():
            r.setdefault("uid", now.get(ref, {}).get("uid", ""))
        return rows, base, True
    return rows, now, False


def changed(row, base):
    """The text columns of this row that differ from what was exported."""
    return {f: row.get(h, "") for h, f in TEXT.items() if row.get(h, "") != cell(base.get(h))}


def include(row):
    """Y or N, as the reviewer wrote it; None for any other word ("Delete", "X"), which is not guessed at."""
    return {"": "Y", "Y": "Y", "YES": "Y", "N": "N", "NO": "N"}.get(row.get("Include?", "").upper())


def has_edits(xlsx, master=()):
    """True when somebody edited the sheet after it was exported (False when it cannot be told)."""
    rows, base, _ = read_sheet(xlsx, master)
    if not base:
        return False
    rows = by_ref(rows)
    if set(rows) != set(base):
        return True
    return any(changed(r, base[ref]) or include(r) != "Y"
               or number(r.get("Order")) != number(base[ref].get("Order")) for ref, r in rows.items())


def keep_unimported(build, out, master=()):
    """An edited sheet nobody imported is somebody's work: move it aside before the next export.

    run_pipeline.sh asks before it rebuilds the master ("keep"), because only the
    master a sheet came from can tell whether an older sheet, without the hidden
    copy of its own values, was edited."""
    if not os.path.isfile(out) or digest(out) in load(data_path(build, STATE), {}).get("imported", []):
        return
    try:
        if not has_edits(out, master):
            return
    except Exception:  # unreadable: cannot tell, so keep it
        pass
    aside = move_aside(out)
    print(f"WARNING: {os.path.basename(out)} held edits that were never imported; kept as {os.path.basename(aside)}. "
          f"To use them: python3 scripts/review_sheet.py import build build/{os.path.basename(aside)}")


def move_aside(path):
    """Rename to <stem>-edited-<date>_<time><ext>: packaged, and never taken for the deliverable."""
    stem, ext = os.path.splitext(path)
    aside, n = f"{stem}-edited-{datetime.datetime.now():%Y%m%d_%H%M%S}", 2
    name = aside + ext
    while os.path.exists(name):
        name, n = f"{aside}-{n}{ext}", n + 1
    os.replace(path, name)
    return name


def contents(path):
    """What a person can have changed in a .docx (package.py's own test), its pictures apart because Word
    may compress them when it saves; a plain save in Word is none of it."""
    from package import cover_text, report_text
    with open(path, "rb") as f:
        data = f.read()
    if path.lower().endswith("-cover.docx"):
        got, pictures = cover_text(data), []
    else:
        words, pictures, *rest = report_text(data)
        got = words, *rest
    return {"text": hashlib.md5(repr(got).encode("utf-8")).hexdigest(), "pictures": pictures}


def keep_edited_word(build):
    """A report or cover somebody changed in build/ since it was rendered is moved aside before the
    next render: run-order.md gives the user links to exactly these files, then asks for the
    answers that render over them. Any change counts, a bold word too, so the file is compared
    byte for byte; only a change of words or pictures goes on the finish list."""
    from package import imported_from, same_pictures
    path = os.path.join(build, RENDERED)
    state = load(path, {})
    state["inputs"] = ""                           # until the render is through, package.py delivers nothing
    for name, was in list(state.get("files", {}).items()):
        p = os.path.join(build, name)
        if not os.path.isfile(p) or digest(p) == was["md5"]:
            continue
        try:
            now = contents(p)                      # a picture nobody can compare counts as edited too
            edited = now["text"] != was["text"] or not same_pictures(now["pictures"], was["pictures"])
        except Exception:  # unreadable: cannot tell, so treat it as edited
            edited = True
        state.setdefault("aside", []).append({"file": os.path.basename(move_aside(p)), "edited": edited})
        kept = state["aside"][-1]["file"]
        del state["files"][name]
        left = imported_from(os.path.dirname(os.path.dirname(os.path.abspath(build))), os.path.join(build, kept))
        if left is not None:
            print(("WARNING" if left else "note") + f": {name} was edited after it was rendered; kept as {kept}. Its wording was "
                  "imported, so do not import it again" + (f". These points were left open, check each one: {'; '.join(left)}" if left else ""))
        elif not edited:
            print(f"note: {name} was saved again after it was rendered; kept as {kept}, and rendered anew")
        elif name.lower().endswith("-cover.docx"):
            print(f"WARNING: {name} was edited after it was rendered; kept as {kept}. The new cover does not have those "
                  "edits: copy them onto it in Word, or give the facts with update_report.py --set")
        else:
            print(f"WARNING: {name} was edited after it was rendered; kept as {kept}. The new report does not have those "
                  f"edits. To use them: python3 scripts/import_reviewed_docx.py build/{kept}")
    # until this render is recorded, nobody can say whose the files in its place are
    for name in word_files(build):
        state.get("files", {}).pop(name, None)
    save(path, state)


def word_files(build):
    body = str(load(os.path.join(build, "report.config.json"), {}).get("output_filename") or "")
    return [body, re.sub(r"\.docx$", "", body, flags=re.I) + "-Cover.docx"] if body else []


def record_rendered(build):
    from package import render_inputs
    path = os.path.join(build, RENDERED)
    state = load(path, {})
    state["inputs"] = render_inputs(os.path.dirname(os.path.dirname(os.path.abspath(build))))
    for name in word_files(build):
        p = os.path.join(build, name)
        if os.path.isfile(p):
            state.setdefault("files", {})[name] = {"md5": digest(p), **contents(p)}
    save(path, state)


def export(build, out):
    from update_report import task_refs
    master = json.load(open(os.path.join(build, MASTER), encoding="utf-8"))
    keep_unimported(build, out)
    wb = Workbook()
    ws = wb.active
    ws.title = SHEET

    ws.append(HEADERS)
    for c in range(1, len(HEADERS) + 1):
        cell = ws.cell(row=1, column=c)
        cell.fill = HEAD
        cell.font = Font(bold=True, color="FFFFFF", name="Arial", size=10)
        cell.alignment = Alignment(vertical="center", wrap_text=True)
    ws.freeze_panes = "A2"

    for i, (ref, m) in enumerate(zip(task_refs(master), master)):
        ws.append([
            "Y",
            (i + 1) * 10,
            ref,
            m.get("title", ""),
            m.get("description", ""),
            m.get("corrective_action", ""),
            m.get("editor_note") or "",
            m.get("sheet_display", ""),
            m.get("date_recorded") or "",
            "Y" if m.get("deleted_in_plangrid") else "",
            len(m.get("photo_paths", [])),
            m.get("origin", ""),
            m.get("confidence", ""),
            m.get("precedent_note") or "",
            m.get("field_note_original") or "",
        ])

    widths = {"A": 9, "B": 7, "C": 12, "D": 34, "E": 62, "F": 52, "G": 52,
              "H": 30, "I": 12, "J": 10, "K": 8, "L": 16, "M": 11, "N": 44, "O": 34}
    for col, w in widths.items():
        ws.column_dimensions[col].width = w

    for r in range(2, ws.max_row + 1):
        ws.row_dimensions[r].height = 92
        for c in range(1, len(HEADERS) + 1):
            cell = ws.cell(row=r, column=c)
            cell.alignment = Alignment(vertical="top", wrap_text=True)
            cell.font = Font(name="Arial", size=9)
            cell.fill = YELLOW if HEADERS[c - 1] in EDITABLE else GREY

    # legend
    lr = ws.max_row + 2
    for n, line in enumerate(LEGEND):
        ws.cell(row=lr + n, column=1, value=line).font = Font(bold=not n, name="Arial", size=9)

    hidden = wb.create_sheet(BASELINE)
    hidden.sheet_state = "hidden"
    hidden.append(["PlanGrid ref"] + EDITABLE + ["uid", "note", "notes runs"])
    runs = len(load(data_path(build, NOTES_RUNS), []))
    for ref, r in master_rows(master).items():
        hidden.append([ref] + [r[h] for h in EDITABLE] + [r["uid"], r["note"], runs])

    wb.save(out)
    print(f"exported {len(master)} items -> {out}")


def merge_order(seq, current):
    """seq plus every ref of `current` it does not name, each after the one it follows today."""
    seq = list(seq)
    for i, ref in enumerate(current):
        if ref not in seq:
            before = current[i - 1] if i else None
            seq.insert(seq.index(before) + 1 if before in seq else 0, ref)
    return seq


def order_keys(master):
    """How data/review_sheet.json names each row: its ref, or its uid when two tasks share the number."""
    from update_report import task_refs
    numbers = [m["plangrid_ref"] for m in master]
    return [m["uid"] if numbers.count(m["plangrid_ref"]) > 1 and m.get("uid") else ref
            for m, ref in zip(master, task_refs(master))]


def ordered(master, order):
    """The master rows in the stored order; a row it does not name stays after the one it follows today."""
    keys = order_keys(master)
    left, seq = dict(zip(keys, master)), []
    for want in order:
        # an order stored while the number was one task's names it by ref, and the other way round
        k = want if want in left else next((k for k in keys if k not in seq and want in (
            left[k].get("uid"), left[k]["plangrid_ref"])), None)
        if k is not None and k not in seq:
            seq.append(k)
    return [left[k] for k in merge_order(seq, keys)]


def follow_notes(build, rows, base, own_copy):
    """A notes report numbers its items by their place, so a note added since the export has moved them,
    and "#3" on the sheet may be #4 now. The sheet says how many runs of notes_to_items.py it has seen,
    and each later one recorded where it put every item (data/notes_runs.json). An older sheet has only
    the engineer's note to go by, which says nothing when two notes read the same.
    Returns (rows, base, what to print, the rows that cannot be imported)."""
    from update_report import clean
    if not any(str(i.get("uid") or "").startswith("note-") for i in load(data_path(build, "items.json"), [])):
        return rows, base, [], []

    def words(v):
        return re.sub(r"\s+", " ", clean(v))
    doc = load(data_path(build, "drafted_items.json"), {})
    now = {int(d["number"]): words(d.get("field_note")) for d in (doc.get("items", []) if isinstance(doc, dict) else doc)}
    runs = load(data_path(build, NOTES_RUNS), [])
    notes, errors, out, to = [], [], [], {}
    if own_copy:
        for ref, b in base.items():
            n, seen = number_in(ref), int(number(b.get("notes runs"), 0))
            for run in runs[seen:]:
                n = str(run.get(n) or "")
            if number_in(ref):                     # the note is the proof: a sheet of another copy of the report fails here
                to[ref] = f"#{n}" if n and seen <= len(runs) and now.get(int(n)) == words(b.get("note")) else None
    else:
        there = [words(r.get(HEADERS[-1])) for r in rows]
        for r in rows:
            ref, note = r.get("PlanGrid ref", ""), words(r.get(HEADERS[-1]))
            if not number_in(ref) or not note:     # no note on the sheet: nothing to go by
                continue
            hits = [n for n, text in now.items() if text == note]
            to[ref] = f"#{hits[0]}" if len(hits) == there.count(note) == 1 else None
            if len(hits) > 1 or hits and not to[ref]:
                touched = ref not in base or changed(r, base[ref]) or include(r) != "Y"
                to[ref] = None if touched else ref
                if touched:
                    notes.append(f"{ref}: more than one note reads the same, and this older sheet does not say which of them the row is, "
                                 f"so it was skipped. It reads: Include? {r.get('Include?', '')}, " + ", ".join(repr(r.get(h, "")) for h in TEXT)
                                 + ". If it holds a change, make it with update_report.py --item or --drop")
    moved = {a: b for a, b in to.items() if b not in (a, None)}
    gone = {a for a, b in to.items() if b is None}
    if not moved and not gone:
        return rows, base, [], []

    def twin(ref):                                 # a row that lost its item while another one still has its note
        return words(base.get(ref, {}).get("note")) in now.values()
    if moved:
        notes.append("the notes were numbered anew after this sheet was exported; its rows were followed: "
                     + ", ".join(f"{a} is now {b}" for a, b in moved.items()))
    for r in rows:
        ref = r.get("PlanGrid ref", "")
        if ref not in gone:
            out.append({**r, "PlanGrid ref": to.get(ref, ref)})
        elif not own_copy:
            if not any(n.startswith(f"{ref}: ") for n in notes):
                notes.append(f"{ref}: the note it came from is not in the notes any more, so the row was skipped. It reads: "
                             f"{r.get('Title', '')!r}, {r.get('Description', '')!r}")
        elif changed(r, base.get(ref, {})) or include(r) is None or include(r) == "N" and twin(ref):
            errors.append(f"{ref}: the note it came from was changed or taken out since the sheet was exported, or it cannot be told from "
                          "another one that reads the same. Make the change on the item it is now with update_report.py --item or --drop "
                          "and put the row back as it was, or clear the PlanGrid ref to add the row as a new item")
    errors += [f"{ref}: its row was deleted, and it cannot be told which of the notes that read the same it was. Drop the item with "
               "update_report.py --drop and put the row back" for ref in gone
               if own_copy and twin(ref) and ref not in {r.get("PlanGrid ref", "") for r in rows}]
    if own_copy:
        base = {to.get(ref, ref): dict(b, uid=to[ref].replace("#", "note-") if ref in to else b.get("uid"))
                for ref, b in base.items() if ref not in gone}
    else:                                          # a note added since has no row: not a row the reviewer deleted
        there = {r["PlanGrid ref"] for r in out}
        base = {ref: b for ref, b in base.items() if ref in there}
    return out, base, notes, errors


def report_now(build):
    """The report's rows as the next render will have them. The master in build/ is the last render's: with
    another import or an answer since, it does not say what this sheet's wording would replace."""
    out = os.path.join(build, "_scratch", "master_now.json")
    r = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "build_master.py"),
                        "--items", data_path(build, "items.json"), "--drafted", data_path(build, "drafted_items.json"),
                        "--config", os.path.join(build, "report.config.json"), "-o", out],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", env=dict(os.environ, PYTHONUTF8="1"))
    if r.returncode:
        sys.exit("ERROR: nothing was imported. The report cannot be built from its drafts as they are now, so the sheet cannot be "
                 "compared with it. Fix this first, then import the sheet again:\n" + (r.stdout + r.stderr).strip()[-2000:])
    state = load(data_path(build, STATE), {})
    return ordered(load(out, []) + state.get("added", []), state.get("order") or [])


def own_rows(rows, base, added):
    """(rows, base, what to print) without the added rows (R1) that are not this report's: one taken out
    since, or one of a copy of the report made in another chat, whose R1 is another finding than R1 here."""
    notes = []
    for ref in [r for r, b in base.items() if not number_in(r) and (r not in added or (b.get("uid") or "") != (added[r].get("uid") or ""))]:
        was, mine = base[ref], [r for r in rows if r.get("PlanGrid ref") == ref]
        rows, base = [r for r in rows if r not in mine], {k: b for k, b in base.items() if k != ref}
        if ref not in added and all(include(r) == "N" for r in mine):
            continue                               # out there and out here
        notes.append(f"{ref}, {was.get('Title', '')!r}, is an added row this report does not have: it was taken out since, or added in another "
                     "copy of the report" + (f" ({ref} here is {added[ref]['title']!r})" if ref in added else "") + ". Nothing was changed for it. "
                     + ("The sheet has: " + "; ".join(f"Include? {r.get('Include?') or 'Y'}, " + ", ".join(repr(r.get(h, "")) for h in TEXT) for r in mine)
                        + ". To add it here, clear its PlanGrid ref and import the sheet again" if mine else "Its row was deleted from the sheet"))
    return rows, base, notes


def do_import(build, xlsx):
    from update_report import clean, quoted
    pipe = os.path.dirname(os.path.abspath(build))
    master = report_now(build)
    state = load(data_path(build, STATE), {})
    added = {a["plangrid_ref"]: a for a in state.get("added", [])}
    rows, base, own_copy = read_sheet(xlsx, master)
    origin = hashlib.md5(json.dumps(base, sort_keys=True).encode("utf-8")).hexdigest() if own_copy else None
    again = origin in state.get("exports", [])     # this sheet, or another copy of it, was imported before
    rows, base, followed, cannot = follow_notes(build, rows, base, own_copy)
    rows, base, strange = own_rows(rows, base, added)
    by_uid = {m["uid"]: m for m in master if m.get("uid")}
    by_number = {m["plangrid_ref"]: m for m in master if sum(x["plangrid_ref"] == m["plangrid_ref"] for x in master) == 1}

    tasks = {str(i.get("uid")) for i in load(data_path(build, "items.json"), [])}

    def today(ref):
        """The report's row for a row of the sheet, whatever its ref was when the sheet was exported."""
        uid = base[ref].get("uid")
        if ref in added or uid in by_uid:
            return by_uid.get(uid) or by_number.get(ref)
        alone = sum(number_in(x) == number_in(ref) for x in base) == 1
        return by_number.get("#" + number_in(ref)) if alone and uid not in tasks else None

    def key(ref):
        m = today(ref)
        return order_keys(master)[next(i for i, x in enumerate(master) if x is m)] if m else base[ref].get("uid") or ref

    doc = load(data_path(build, "drafted_items.json"), {})
    doc = doc if isinstance(doc, dict) else {"items": doc}
    omit = {str(x).strip().lstrip("#") for x in doc.get("omit") or []}

    def taken_back(ref, diff):
        """What a row holds as it was exported while the report no longer does: named, never acted on."""
        n, uid = number_in(ref), base[ref].get("uid") or ""
        arg = uid if sum(number_in(x) == n for x in base) > 1 and uid else n
        if n and omit & {n, uid}:
            return [f"{ref} is Y in this sheet but was dropped since it was exported, and it stays out; to bring it back: "
                    f"update_report.py --restore {arg}"]
        if n and not today(ref):
            return [f"{ref} is Y in this sheet but is no item of the report any more (merged, deleted in PlanGrid or out of scope); "
                    "nothing was changed for it"]
        mine = [d for d in doc.get("items", []) if str(d.get("number")) == n]
        entry = next((d for d in mine if uid and d.get("uid") == uid), mine[0] if len(mine) == 1 else today(ref) or {})
        out = []
        for h, f in TEXT.items():
            was, now = cell(base[ref].get(h)), clean((added.get(ref) or entry).get(f))
            if f == "corrective_action":               # the report prints it with a capital
                was, now = was[:1].upper() + was[1:], now[:1].upper() + now[1:]
            if f not in diff and now != was and (now or f == "editor_note"):
                out.append(f"{ref} {f}: this sheet has it as it was exported, {was!r}, and it was changed since; the report keeps {now!r}. "
                           + (f"To go back: update_report.py --item {arg} --{f.replace('_', '-')} {quoted(was)}" if n
                              else "To go back, change it in the report's current review sheet"))
        return out

    seen = [re.sub(r"\s*\(1\)$", "", r["PlanGrid ref"]) for r in rows if r.get("PlanGrid ref")]
    twice = sorted({ref for ref in seen if seen.count(ref) > 1})
    if twice:
        sys.exit(f"ERROR: nothing was imported. The sheet has more than one row with the PlanGrid ref {', '.join(twice)}. If "
                 "one is a copy made to add an item, clear its PlanGrid ref; if the report has two PlanGrid tasks with that "
                 "number, write it on the second as \"" + twice[0] + " (2)\". Then import the sheet again.")

    edits, drops, taken, new, seq, moved, notes, errors = [], [], [], 0, [], False, followed + strange, cannot
    last = max([state.get("last_row", 0)] + [int(k[1:]) for k in added])     # R numbers are never given twice
    inserted = []                                  # (added ref, the keys above it in the sheet)
    reworded_rows = 0                              # added rows (R1, ...) this sheet gave new words
    for r in sorted(rows, key=lambda r: number(r.get("Order"))):
        ref = re.sub(r"\s*\(1\)$", "", r.get("PlanGrid ref", ""))
        label = ref or f"new row '{r.get('Title', '')}'"
        if include(r) is None:
            errors.append(f"{label}: Include? says {r['Include?']!r}; write N to take the item out, or Y (or nothing) to keep it")
            continue
        out = include(r) == "N"
        order = r.get("Order", "0")                # "0": a sheet without the column at all
        if not out and number(order, None) is None and (ref or order):
            errors.append(f"{label}: Order says {order!r}; write a number (10 is the first row, 20 the second, 15 goes between them)")
            continue
        if not ref:
            if out:
                continue
            text = {f: clean(r.get(h, "")) for h, f in TEXT.items()}
            if not (text["title"] and text["description"]):
                errors.append(f"{label}: a new item needs a Title and a Description")
                continue
            # the same sheet imported twice finds its row again, it does not add a second one. The
            # title alone is not enough: "Missing label" in two rooms is two findings.
            ref = next((k for k, a in added.items() if k not in seq and a["title"] == text["title"]
                        and a["description"] == text["description"]), None)
            if ref is None:
                alike = [k for k, a in added.items() if a["title"] == text["title"]]
                if alike:
                    notes.append(f"{label}: added beside {', '.join(alike)}, which has the same title and other words; drop one "
                                 "if it is the same finding reworded")
                last, new = last + 1, new + 1
                ref = f"R{last}"
            before = added.get(ref, {})
            added[ref] = {"plangrid_ref": ref, "uid": before.get("uid") or f"row-{uuid.uuid4().hex[:12]}", "photo_paths": [], "photo_titles": [],
                          "sheet_display": clean(r.get("Sheet", "")) or "N/A", "sheet_name": "",
                          "sheet_description": "", "location": "", "origin": "reviewer_added",
                          "confidence": "n/a", "precedent_note": None, "field_note_original": None,
                          "photo_mode": None, "status": "open", "photo_date": None,
                          "date_recorded": r.get("Date Recorded") or None, "created_at": None,
                          "deleted_in_plangrid": False, **text,
                          "corrective_action": text["corrective_action"] or "N/A, see Editor's Note",
                          "editor_note": text["editor_note"] or None, "export": origin}
            notes += [f"{ref} {f} also changed after this row was added; the sheet's wording is used. It was: {before[f]!r}"
                      for f in ("corrective_action", "editor_note") if before.get(f) and before[f] != added[ref][f]]
            inserted.append((ref, list(seq)))
            seq.append(ref)
            continue
        if ref not in base:
            errors.append(f"{label}: no such item in this report; clear the PlanGrid ref to add the row as a new item")
            continue
        seq.append(key(ref))
        moved = moved or number(r.get("Order")) != number(base[ref].get("Order"))
        if out:
            if ref in added:
                taken.append(added.pop(ref))
            else:
                drops.append(ref)
            continue
        diff = changed(r, base[ref])
        for f in ("title", "description"):
            if f in diff and not diff[f]:
                errors.append(f"{label}: the {f} is empty (Include? = N drops an item)")
        if again:
            notes += taken_back(ref, diff)
        if not diff:
            continue
        for h, f in TEXT.items():
            now = cell((today(ref) or {}).get(f))
            if f in diff and today(ref) and now not in (cell(base[ref].get(h)), diff[f]):
                notes.append(f"{ref} {f} also changed after this sheet was exported; the sheet's wording is used. It was: {now!r}")
            elif f in diff and not own_copy and (today(ref) or {}).get("origin") in ("user_reviewed", "reviewer_final"):
                notes.append(f"{ref} {f}: this sheet is from an older version and does not say which cells were changed, so its "
                             f"wording replaces the approved one. If that one is the newer, put it back (update_report.py --item): {now!r}")
        if ref in added:
            added[ref].update({f: (clean(v) or None) if f == "editor_note" else clean(v) for f, v in diff.items()})
            reworded_rows += 1
        else:
            edits.append({"number": int(number_in(ref)), "uid": base[ref].get("uid") or None, **diff})
    # a row the reviewer deleted is an item the reviewer removed
    there = set(by_ref(rows))
    for ref in base:
        if ref not in there and (ref in added or number_in(ref)):
            notes.append(f"{ref}: its row was deleted from the sheet, so it leaves the report")
            if ref in added:
                taken.append(added.pop(ref))
            else:
                drops.append(ref)
    notes += [f"{a['plangrid_ref']}, {a['title']!r}, an added row, leaves the report. It read: {a['description']!r}, {a['corrective_action']!r}. "
              "To bring it back, type it as a new row" for a in taken]
    if errors:
        sys.exit("ERROR: nothing was imported. Fix these rows in the sheet and import it again:\n  "
                 + "\n  ".join(errors))

    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    drafted = data_path(build, "drafted_items.json")
    for p in (drafted, data_path(build, STATE)):
        if os.path.isfile(p):
            shutil.copy2(p, f"{p}.{stamp}.bak.json")
            print(f"backup   : data/{os.path.basename(p)}.{stamp}.bak.json")

    summary = (f"{len(edits) + reworded_rows} reworded, {len(drops) + len(taken)} dropped, {new} added"
               + (", order changed" if moved else ""))
    cmd = [sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "update_report.py"),
           "--pipeline", pipe, "--no-render", "--log", f"review sheet {os.path.basename(xlsx)}: {summary}"]
    if drops:
        cmd += ["--drop", ",".join(base[d]["uid"] if base[d].get("uid") in tasks else number_in(d) for d in drops)]
    if edits:
        scratch = os.path.join(build, "_scratch")
        os.makedirs(scratch, exist_ok=True)
        save(os.path.join(scratch, "review_edits.json"), edits)
        cmd += ["--edits", os.path.join(scratch, "review_edits.json")]
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace",
                       env=dict(os.environ, PYTHONUTF8="1"))
    if r.returncode != 0:
        sys.exit((r.stdout + r.stderr).strip() + "\nERROR: the review sheet was not imported")

    for ln in r.stdout.splitlines():
        if ln.startswith("WARNING"):
            print(ln)

    # the order as it stands, with any import since the last render already in it
    current = order_keys(ordered(master + [a for k, a in added.items() if k not in {m["plangrid_ref"] for m in master}],
                                 state.get("order") or []))
    asked = [k for k in (key(ref) for ref in base) if k in current]
    reordered = state.get("order") and asked != [k for k in current if k in asked]
    if again and reordered and not moved:
        notes.append("the Order column is as it was exported, and the report keeps the order an earlier review gave; to go back to this "
                     "sheet's order, change one Order number without moving its row (10 to 9) and import the sheet again")
    for ref, a in added.items() if again else ():
        if a.get("export") == origin and ref not in seq:
            notes.append(f"{ref}, {a['title']!r}, was added by an earlier import of this sheet and is not in it any more; it stays in the "
                         "report. To take it out: Include? = N in the report's current review sheet")
    if moved:
        if reordered:
            notes.append("this sheet's order replaces the order an earlier review gave after it was exported")
        state["order"] = merge_order(seq, current)
    elif inserted:
        # rows were only added: everybody else's order stays, each new row goes where the sheet has it
        known = [k for k in current if k not in {ref for ref, _ in inserted}]
        for ref, above in inserted:
            at = next((known.index(k) + 1 for k in reversed(above) if k in known), 0)
            known.insert(at, ref)
        state["order"] = known
    state["added"], state["last_row"] = list(added.values()), last
    state["imported"] = state.get("imported", []) + [digest(xlsx)]
    if origin and not again:
        state["exports"] = state.get("exports", []) + [origin]
    save(data_path(build, STATE), state)

    print(f"imported : {summary}" + (f" ({', '.join(drops)} out; update_report.py --restore puts a pin back)" if drops else ""))
    for n in notes:
        print(f"note     : {n}")
    print("re-render with:  RENDER_ONLY=1 bash scripts/run_pipeline.sh")


def apply(build):
    """Put the imported order and added rows back on a freshly built master."""
    state = load(data_path(build, STATE), {})
    if not (state.get("order") or state.get("added")):
        return
    path = os.path.join(build, MASTER)
    master = load(path, [])
    out = ordered(master + state.get("added", []), state.get("order") or [])
    for n, m in enumerate(out, 1):
        m["display_number"] = n
    save(path, out)
    print(f"review sheet : {len(state.get('added', []))} added row(s)"
          + (", the reviewer's order" if state.get("order") else "") + " applied")


def default_out(build):
    """build/<report stem>-Review.xlsx, the stem being output_filename without
    its .docx and any trailing -DRAFT-vN(.N) marker; Report-Review.xlsx if the
    config is absent. Always inside the build folder, where package.py looks."""
    stem = "Report"
    try:
        cfg = json.load(open(os.path.join(build, "report.config.json"), encoding="utf-8"))
        name = str(cfg.get("output_filename") or "")
        if name:
            stem = re.sub(r"\.docx$", "", name, flags=re.I)
            stem = re.sub(r"-DRAFT-v\d+(\.\d+)*$", "", stem, flags=re.I) or stem
    except (OSError, ValueError):
        pass
    return os.path.join(build, f"{stem}-Review.xlsx")


def follow_name(build, was):
    """The sheet goes by the report's name. When a walk date changed that, the sheet takes the new one:
    under the old name nobody would look for the edits waiting in it."""
    now = default_out(build)
    if was != now and os.path.isfile(was) and not os.path.exists(now):
        os.replace(was, now)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["export", "import", "apply", "keep", "aside", "rendered"])
    ap.add_argument("build")
    ap.add_argument("xlsx", nargs="?")
    ap.add_argument("-o", "--out", default=None,
                    help="export path; default build/<report>-Review.xlsx")
    a = ap.parse_args()
    if a.mode == "export":
        if a.xlsx and not a.out:
            a.out = a.xlsx          # `export build path.xlsx` is accepted too
        export(a.build, a.out or default_out(a.build))
    elif a.mode == "apply":
        apply(a.build)
    elif a.mode == "aside":
        keep_edited_word(a.build)
    elif a.mode == "rendered":
        record_rendered(a.build)
    elif a.mode == "keep":
        keep_unimported(a.build, default_out(a.build), load(os.path.join(a.build, MASTER), []))
    else:
        if not a.xlsx:
            sys.exit("import requires the .xlsx path")
        do_import(a.build, a.xlsx)


if __name__ == "__main__":
    main()
