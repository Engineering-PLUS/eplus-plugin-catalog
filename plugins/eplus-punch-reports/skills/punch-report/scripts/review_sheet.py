#!/usr/bin/env python3
"""
review_sheet.py, the bulk-edit path for a rendered punch report.

The skill documents this tool but it was NOT shipped in the NVA06B pipeline
package, so bulk revision had no working path. This is that tool.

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
    Include?          N drops the item from the report
    Order             spaced by 10, change to reorder
    Title
    Description
    Corrective Action
    Editor Note       cleared to remove the red internal box

PlanGrid ref is the permanent link back to the source and is never renumbered.
A new row with a blank PlanGrid ref inserts a new item (photo-less); it comes
back on the next export with the ref R1, R2, ... so it can be edited again.

Where an import goes. The render rebuilds master_report_items.json from
data/drafted_items.json every time, so the import writes there (through
update_report.py: wording, dropped pins, the PROCESS-LOG line). What that file
cannot hold, the order and the added rows, goes to data/review_sheet.json, and
run_pipeline.sh puts it back on the master after every build:

    python3 review_sheet.py apply build

Until 0.9.18 the import edited the master itself and the next render threw the
whole review away without a word. Only cells the reviewer changed are imported:
the export keeps its own values on a hidden sheet, so a sheet sent out before
another edit does not put the old wording back. An edited sheet still in build/
that was never imported is set aside under its own name, never overwritten.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

try:
    from openpyxl import Workbook, load_workbook
    from openpyxl.styles import Alignment, Font, PatternFill
    from openpyxl.utils import get_column_letter
except ImportError:
    sys.exit("openpyxl required:  bash scripts/install_deps.sh")

MASTER = "master_report_items.json"
SHEET, BASELINE = "Punch items", "_exported"     # BASELINE: hidden, the editable cells as exported
STATE = "review_sheet.json"                       # in data/: order, added rows, sheets already imported
TEXT = {"Title": "title", "Description": "description", "Corrective Action": "corrective_action",
        "Editor Note": "editor_note"}

EDITABLE = ["Include?", "Order", "Title", "Description", "Corrective Action", "Editor Note"]
GENERATED = ["PlanGrid ref", "Sheet", "Date Recorded", "Deleted in PlanGrid", "Photos", "Origin",
             "Confidence", "Precedent basis", "Field engineer's original note"]
HEADERS = ["Include?", "Order", "PlanGrid ref", "Title", "Description", "Corrective Action",
           "Editor Note", "Sheet", "Date Recorded", "Deleted in PlanGrid", "Photos", "Origin",
           "Confidence", "Precedent basis", "Field engineer's original note"]

YELLOW = PatternFill("solid", fgColor="FFF2CC")
GREY = PatternFill("solid", fgColor="EDEDED")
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


def cell(v):
    if isinstance(v, datetime.datetime):               # a date typed in Excel
        return v.strftime("%m/%d/%Y")
    return "" if v is None else str(v).replace("\r\n", "\n").strip()


def number(v, default=1e9):
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def read_rows(ws):
    """The sheet's item rows as {header: text}; legend and empty rows skipped."""
    it = ws.iter_rows(values_only=True)
    head = [cell(v) for v in next(it, ())]
    rows = []
    for r in it:
        if all(v in (None, "") for v in r) or cell(r[0]).startswith(("Yellow", "Grey", "Include?")):
            continue
        rows.append({h: cell(v) for h, v in zip(head, r) if h})
    return rows


def master_rows(master):
    """What an export of this master puts in the editable columns, keyed by PlanGrid ref."""
    return {m.get("plangrid_ref", ""): {"Include?": "Y", "Order": str((i + 1) * 10),
                                        **{h: cell(m.get(f)) for h, f in TEXT.items()}}
            for i, m in enumerate(master)}


def read_sheet(xlsx, master):
    """(rows, the editable cells as they were exported keyed by ref). `master` stands in for
    the export on a sheet written before 0.9.19, which has no hidden copy."""
    wb = load_workbook(xlsx)
    rows = read_rows(wb[SHEET] if SHEET in wb.sheetnames else wb.active)
    if BASELINE in wb.sheetnames:
        return rows, {r.get("PlanGrid ref", ""): r for r in read_rows(wb[BASELINE])}
    return rows, master_rows(master)


def changed(row, base):
    """The text columns of this row that differ from what was exported."""
    return {f: row.get(h, "") for h, f in TEXT.items() if row.get(h, "") != cell(base.get(h))}


def has_edits(xlsx, master=()):
    """True when somebody edited the sheet after it was exported (False when it cannot be told)."""
    rows, base = read_sheet(xlsx, master)
    if not base:
        return False
    if {r.get("PlanGrid ref", "") for r in rows} != set(base):
        return True
    return any(changed(r, base[r["PlanGrid ref"]]) or r.get("Include?", "Y").upper().startswith("N")
               or number(r.get("Order")) != number(base[r["PlanGrid ref"]].get("Order")) for r in rows)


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
    stem, ext = os.path.splitext(out)
    aside = f"{stem}-edited-{datetime.datetime.now():%Y%m%d_%H%M%S}{ext}"
    os.replace(out, aside)
    print(f"WARNING: {os.path.basename(out)} held edits that were never imported; kept as {os.path.basename(aside)}. "
          f"To use them: python3 scripts/review_sheet.py import build build/{os.path.basename(aside)}")


def export(build, out):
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

    for i, m in enumerate(master):
        ws.append([
            "Y",
            (i + 1) * 10,
            m.get("plangrid_ref", ""),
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
    ws.cell(row=lr, column=1, value="Yellow = editable by reviewer.").font = Font(bold=True, name="Arial", size=9)
    ws.cell(row=lr + 1, column=1, value="Grey = generated, edits here are ignored on import.").font = Font(name="Arial", size=9)
    ws.cell(row=lr + 2, column=1, value="Include? = N drops the item. Order reorders. Blank PlanGrid ref on a new row inserts an item.").font = Font(name="Arial", size=9)

    hidden = wb.create_sheet(BASELINE)
    hidden.sheet_state = "hidden"
    hidden.append(["PlanGrid ref"] + EDITABLE)
    for ref, r in master_rows(master).items():
        hidden.append([ref] + [r[h] for h in EDITABLE])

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


def do_import(build, xlsx):
    from update_report import clean
    pipe = os.path.dirname(os.path.abspath(build))
    master = load(os.path.join(build, MASTER), [])
    now = {m.get("plangrid_ref"): m for m in master}
    state = load(data_path(build, STATE), {})
    added = {a["plangrid_ref"]: a for a in state.get("added", [])}
    rows, base = read_sheet(xlsx, master)

    edits, drops, new, seq, moved, notes, errors = [], [], 0, [], False, [], []
    for r in sorted(rows, key=lambda r: number(r.get("Order"))):
        ref = r.get("PlanGrid ref", "")
        label = ref or f"new row '{r.get('Title', '')}'"
        out = r.get("Include?", "Y").upper().startswith("N")
        if not ref:
            if out:
                continue
            text = {f: clean(r.get(h, "")) for h, f in TEXT.items()}
            if not (text["title"] and text["description"]):
                errors.append(f"{label}: a new item needs a Title and a Description")
                continue
            # the same sheet imported twice updates its row, it does not add a second one
            ref = next((k for k, a in added.items() if a["title"] == text["title"]), None)
            if ref is None:
                ref = f"R{max([int(k[1:]) for k in added] or [0]) + 1}"
                new += 1
            added[ref] = {"plangrid_ref": ref, "photo_paths": [], "photo_titles": [],
                          "sheet_display": clean(r.get("Sheet", "")) or "N/A", "sheet_name": "",
                          "sheet_description": "", "location": "", "origin": "reviewer_added",
                          "confidence": "n/a", "precedent_note": None, "field_note_original": None,
                          "photo_mode": None, "status": "open", "photo_date": None,
                          "date_recorded": r.get("Date Recorded") or None, "created_at": None,
                          "deleted_in_plangrid": False, **text,
                          "corrective_action": text["corrective_action"] or "N/A, see Editor's Note",
                          "editor_note": text["editor_note"] or None}
            seq.append(ref)
            moved = True
            continue
        if ref not in base:
            errors.append(f"{label}: no such item in this report; clear the PlanGrid ref to add the row as a new item")
            continue
        if not ref.lstrip("#").isdigit() and ref not in added:
            notes.append(f"{ref}: this added row was taken out of the report by another import; skipped")
            continue
        seq.append(ref)
        moved = moved or number(r.get("Order")) != number(base[ref].get("Order"))
        if out:
            if ref in added:
                del added[ref]
            else:
                drops.append(ref)
            continue
        diff = changed(r, base[ref])
        for f in ("title", "description"):
            if f in diff and not diff[f]:
                errors.append(f"{label}: the {f} is empty (Include? = N drops an item)")
        if not diff:
            continue
        for h, f in TEXT.items():
            if f in diff and ref in now and cell(now[ref].get(f)) not in (cell(base[ref].get(h)), diff[f]):
                notes.append(f"{ref} {f} also changed after this sheet was exported; the sheet's wording is used")
        if ref in added:
            added[ref].update({f: (clean(v) or None) if f == "editor_note" else clean(v) for f, v in diff.items()})
        else:
            edits.append({"number": int(ref.lstrip("#")), **diff})
    # a row the reviewer deleted is an item the reviewer removed
    for ref in base:
        if ref not in seq and (ref in added or ref.lstrip("#").isdigit()):
            notes.append(f"{ref}: its row was deleted from the sheet, so it leaves the report")
            if ref in added:
                del added[ref]
            else:
                drops.append(ref)
    if errors:
        sys.exit("ERROR: nothing was imported. Fix these rows in the sheet and import it again:\n  "
                 + "\n  ".join(errors))

    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    drafted = data_path(build, "drafted_items.json")
    for p in (drafted, data_path(build, STATE)):
        if os.path.isfile(p):
            shutil.copy2(p, f"{p}.{stamp}.bak.json")
            print(f"backup   : data/{os.path.basename(p)}.{stamp}.bak.json")

    summary = (f"{len(edits)} reworded, {len(drops)} dropped, {new} added"
               + (", order changed" if moved else ""))
    cmd = [sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "update_report.py"),
           "--pipeline", pipe, "--no-render", "--log", f"review sheet {os.path.basename(xlsx)}: {summary}"]
    if drops:
        cmd += ["--drop", ",".join(d.lstrip("#") for d in drops)]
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

    if moved:
        state["order"] = merge_order(seq, [m.get("plangrid_ref") for m in master])
    state["added"] = list(added.values())
    state["imported"] = state.get("imported", []) + [digest(xlsx)]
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
    by_ref = {m["plangrid_ref"]: m for m in master + state.get("added", [])}
    for ref in merge_order(state.get("order") or [], list(by_ref)):
        if ref in by_ref:
            by_ref[ref] = by_ref.pop(ref)          # dicts keep insertion order
    out = list(by_ref.values())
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["export", "import", "apply", "keep"])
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
    elif a.mode == "keep":
        keep_unimported(a.build, default_out(a.build), load(os.path.join(a.build, MASTER), []))
    else:
        if not a.xlsx:
            sys.exit("import requires the .xlsx path")
        do_import(a.build, a.xlsx)


if __name__ == "__main__":
    main()
