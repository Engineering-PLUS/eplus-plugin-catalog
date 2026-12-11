#!/usr/bin/env python3
"""
notes_to_items.py -- the data for a report built from notes and photos, no PlanGrid.

For a walk that was never put into PlanGrid: the engineer has site photos and
notes (a Word or text file, or typed in chat). The model reads the notes and
the photos and writes ONE file, data/notes_items.json, with an entry per item:

    {"items": [
      {"title": "Missing Cable Labels",
       "location": "IDF-POR03C, cabinet 1:6",          optional
       "date": "2026-10-22",                            optional, the walk date
       "description": "Horizontal cabling is missing barrel labels at both ends.",
       "corrective_action": "Contractor to provide matching labels on both ends.",
       "photos": ["IMG_0412.jpg", "IMG_0413.jpg"],      file names in --photos
       "editor_note": "..."}                            optional, internal
    ]}

Then, from _pipeline/:

    python3 scripts/notes_to_items.py data/notes_items.json --photos "<folder with the photos>"
    python3 scripts/prefill_config.py --project-name "<project as the user named it>" [--project-folder <dir>]
    RENDER_ONLY=1 bash scripts/run_pipeline.sh

It writes data/items.json and data/drafted_items.json (numbered 1..N in the
file's order; running it again after the review keeps the reviewer's wording,
dropped items, merges, photo modes, removed photos, notes and order, matched by
the entry's original description, and by room and photos where several read the
same, so a note can be added later), copies each photo into ../notes_photos/ so the package carries
it (an iPhone .heic as a .jpg), normalises the photos (scripts/normalize_photos.py), and sets
"sheet_clips": false in build/report.config.json: the item pages carry
Location and Date Recorded, with no drawing-sheet clip column.
"""
import argparse
import collections
import datetime
import json
import os
import re
import shutil
import subprocess
import sys

from heic_to_jpg import HEIC, convert


def slug(s):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", s).strip("_") or "photo"


def real_date(day):
    try:
        return bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", day) and datetime.date.fromisoformat(day))
    except ValueError:
        return False


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def moved(ref, renum):
    """An item's number (5, "#5") or uid ("note-5") after this run: None when its
    note is gone, unchanged when it is neither (R1, a row the reviewer added)."""
    if number_of(ref) is None:
        return ref
    n = renum.get(number_of(ref))
    return n if n is None or isinstance(ref, int) else re.sub(r"\d+$", str(n), str(ref).strip())


def number_of(ref):
    m = re.fullmatch(r"(?:#|note-|)(\d+)", str(ref).strip())
    return int(m[1]) if m else None


def photo_uids(old_items, items, renum):
    """{uid of a photo in the earlier items.json: its uid now}. The uid holds the
    item's and the photo's position, so one added note or photo moves them."""
    def named(it):
        seen = {}
        for p in it.get("photos") or []:
            seen.setdefault(p.get("title"), []).append(p["uid"])
        return {(t, k): u for t, us in seen.items() for k, u in enumerate(us)}
    now = {i["number"]: named(i) for i in items}
    return {u: now.get(renum.get(o["number"]), {}).get(key) for o in old_items or [] for key, u in named(o).items()}


def where(it):
    """What tells two notes with the same words apart: the room, and the photos by name."""
    return (" ".join(str(it.get("room") or "").lower().split()),
            tuple(sorted(str(p.get("title")) for p in it.get("photos") or [])))


def pair(olds, news, old_at, new_at):
    """{number then: number now} for the items of one note text that are surely the same ones.

    "Cabinet is missing its label." in three rooms is three findings, and by position the wording
    approved for one room went to the next when a note was taken out. The room and the photos decide,
    or one of the two when only one item on each side has it; what is left cannot be told."""
    if len(olds) == len(news) == 1:
        a, b = old_at[olds[0]], new_at[news[0]]
        another = a[0] and b[0] and a[0] != b[0] and a[1] and b[1] and not set(a[1]) & set(b[1])
        return {} if another else {olds[0]: news[0]}

    def alike(key):
        groups = {}
        for side, numbers, at in ((0, olds, old_at), (1, news, new_at)):
            for n in numbers:
                groups.setdefault(key(at[n]), ([], []))[side].append(n)
        return groups
    sure = {a: b for x, y in alike(lambda at: at).values() if len(x) == len(y) for a, b in zip(x, y)}
    half = {(x[0], y[0]) for part in (0, 1) for k, (x, y) in alike(lambda at: at[part]).items()
            if k and len(x) == len(y) == 1 and x[0] not in sure and y[0] not in sure.values()}
    for a, b in half:
        if sum(a == x or b == y for x, y in half) == 1:          # the room and the photos do not disagree
            sure[a] = b
    return sure


def carry_over(drafted, path, items, old_items):
    """The drafted document with every decision of an earlier one kept, and
    {number then: number now}. The file on disk may hold reviewed wording,
    precedent notes, merges and dropped items; an entry is the same item when its
    field_note (the description as the notes gave it, which no edit touches) is the
    same, whatever its number is now; pair() tells several with the same note apart."""
    old = load(path)
    if old is None:
        return {"items": drafted}, {}
    old = old if isinstance(old, dict) else {"items": old}
    olds = {int(o["number"]): o for o in old.get("items", []) if o.get("field_note")}
    by_note, renum = {}, {}
    for side, rows in ((0, olds.values()), (1, drafted)):
        for r in rows:
            by_note.setdefault(r["field_note"], ([], []))[side].append(int(r["number"]))
    old_at = collections.defaultdict(lambda: where({}), {i["number"]: where(i) for i in old_items or []})
    new_at = {i["number"]: where(i) for i in items}
    for a, b in by_note.values():
        renum.update(pair(a, b, old_at, new_at))
    then = {b: a for a, b in renum.items()}
    out = []
    for d in drafted:
        o = olds.get(then.get(d["number"]))
        if o is None:
            out.append(d)
            continue
        new = {k: v for k, v in d.items() if k != "photo_mode"}
        if o.get("origin") in ("user_reviewed", "reviewer_final"):
            new = {"number": d["number"], "field_note": d["field_note"]}
        entry = {**{k: v for k, v in o.items() if k != "photo_mode"}, **new}
        mode = o.get("photo_mode") if o.get("photo_mode") in ("none", "followup") else d.get("photo_mode")
        if mode:
            entry["photo_mode"] = mode
        if entry.get("uid"):
            entry["uid"] = f"note-{d['number']}"
        out.append(entry)
    now_uid = photo_uids(old_items, items, renum)
    for entry in out:
        if entry.get("removed_photos"):
            was = [re.split(r"__|\.jpg$", str(p))[0] for p in entry["removed_photos"]]
            entry["removed_photos"] = [now_uid[u] for u in was if now_uid.get(u)]
    doc = {"items": out}
    if old.get("omit"):
        doc["omit"] = [n for n in (moved(o, renum) for o in old["omit"]) if n is not None]
    if old.get("merges"):
        ends = [dict(m, into=moved(m["into"], renum), **{"from": moved(m["from"], renum)}) for m in old["merges"]]
        doc["merges"] = [m for m in ends if m["into"] is not None and m["from"] is not None]
    if renum:
        print(f"kept         : the earlier draft's decisions for {len(renum)} item(s)")
    out_then = {number_of(n) for n in old.get("omit") or []}
    merged = [(number_of(m["from"]), number_of(m["into"])) for m in old.get("merges") or []]
    titles = {**{i["number"]: i.get("title") for i in old_items or []}, **{n: o.get("title") for n, o in olds.items()}}
    lost = sorted((set(olds) | (out_then | {n for ends in merged for n in ends}) & set(titles)) - set(renum))
    for n in lost:
        o = olds.get(n, {})
        reviewed = o.get("origin") in ("user_reviewed", "reviewer_final")
        what = f"{'reviewed ' if reviewed else ''}item #{n} {titles[n]!r}" + (f" ({old_at[n][0]})" if old_at[n][0] else "")
        maybe = [f"#{b}" for b in by_note.get(o.get("field_note"), ([], []))[1] if b not in then]
        gone = [f"{o.get('description')!r}, {o.get('corrective_action')!r}"] if reviewed or maybe else []
        if n in out_then:
            gone.append("it was dropped from the report. If its note is still there, drop it again: update_report.py --drop <its number now>")
        for a, b in merged:
            if n == a or n == b and a in renum:
                block = '{"into": %s, "from": %s}' % tuple(renum.get(x, "<its number now>") for x in (b, a))
                gone.append(f"#{a} {titles.get(a)!r} was merged into #{b} {titles.get(b)!r}. If both notes are still there, merge them "
                            f'again: add {block} to "merges" in data/drafted_items.json')
        if o.get("removed_photos"):
            gone.append(f"a reviewer had taken {len(o['removed_photos'])} photo(s) out of it")
        if maybe:
            what += (f": its note reads the same as that of {', '.join(maybe)} now, and neither the room nor the photos show which one it "
                     "is, so nothing was carried over. If it is one of them, give it back with update_report.py --item")
        else:
            what += " has no matching note now (the note was changed or taken out)"
        if gone:
            print(f"NOT KEPT     : {what}: " + ". Also: ".join(gone))
    if lost:
        bak = f"{path}.{datetime.datetime.now():%Y%m%d_%H%M%S}.bak.json"
        shutil.copy2(path, bak)
        print(f"backup       : data/{os.path.basename(bak)} (the draft as it was)")
    return doc, renum


def record_run(path, old_items, renum):
    """data/notes_runs.json: for every run that moved an item, {number then: number now}. A review
    sheet says how many there were when it was exported, so its rows can be followed from there."""
    moves = {str(i["number"]): renum.get(i["number"]) for i in old_items or []}
    if all(str(now) == then for then, now in moves.items()):
        return
    runs = load(path) or []
    with open(path, "w", encoding="utf-8") as f:
        json.dump(runs + [moves], f)


def carry_order(path, renum):
    """The order of an imported review sheet (data/review_sheet.json) names items by
    number, so it has to follow them, or it sorts the wrong ones."""
    state = load(path)
    if isinstance(state, dict) and state.get("order"):
        state["order"] = [r for r in (moved(o, renum) for o in state["order"]) if r is not None]
        with open(path, "w", encoding="utf-8") as f:
            json.dump(state, f, indent=2, ensure_ascii=False)


def carry_printed(path, renum, now_uid):
    """What earlier renders printed (data/printed_wording.json), under today's numbers: with the old
    ones a returned Word copy was compared with another item's text, and a photo deleted there came back."""
    doc = load(path)
    if not isinstance(doc, dict):
        return
    for r in doc.get("renders", []):
        r["items"] = [dict(i, ref=moved(i["ref"], renum), uid=i.get("uid") and moved(i["uid"], renum),
                           photos=[now_uid.get(p, p) for p in i["photos"] if now_uid.get(p, p)])
                      for i in r["items"] if moved(i["ref"], renum) is not None]
    with open(path, "w", encoding="utf-8") as f:
        f.write('{"renders": [\n' + ",\n".join(json.dumps(r, ensure_ascii=False) for r in doc.get("renders", [])) + "\n]}\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("notes", help="data/notes_items.json")
    ap.add_argument("--photos", default="..", help="folder the photo names are relative to")
    ap.add_argument("--pipeline", default=".")
    args = ap.parse_args()

    pipe = os.path.abspath(args.pipeline)
    ws = os.path.dirname(pipe)
    with open(args.notes, encoding="utf-8") as f:
        doc = json.load(f)
    entries = doc.get("items", doc) if isinstance(doc, dict) else doc
    if not entries:
        sys.exit("ERROR: no items in " + args.notes)

    dest = os.path.join(ws, "notes_photos")
    os.makedirs(dest, exist_ok=True)
    items, drafted, missing = [], [], []
    for n, e in enumerate(entries, 1):
        for key in ("title", "description"):
            if not str(e.get(key) or "").strip():
                sys.exit(f"ERROR: item {n} has no {key}")
        photos = []
        for k, name in enumerate(e.get("photos") or [], 1):
            src = name if os.path.isabs(name) else os.path.join(args.photos, name)
            if not os.path.isfile(src):
                missing.append(f"item {n}: {name}")
                continue
            uid = f"note-{n}-{k}"
            target = os.path.join(dest, f"{uid}__{slug(os.path.basename(name))}")
            if name.lower().endswith(HEIC):
                try:
                    jpg = os.path.splitext(target)[0] + ".jpg"
                    convert(src, jpg)
                    target = jpg
                except Exception:                    # normalize_photos.py leaves it out and names it
                    shutil.copyfile(src, target)
            else:
                shutil.copyfile(src, target)
            photos.append({"uid": uid, "title": os.path.splitext(os.path.basename(name))[0],
                           "path": target, "captured": None, "photographer": None})
        day = str(e.get("date") or "").strip()
        if day and not real_date(day):
            sys.exit(f"ERROR: item {n} date {day!r} is not a real date written YYYY-MM-DD")
        items.append({
            "number": n, "uid": f"note-{n}", "title": e["title"].strip(),
            "description": e["description"].strip(), "status": "open",
            "room": str(e.get("location") or "").strip(),
            "sheet_name": "", "sheet_description": "", "pin_stamp": None,
            "photo_count_field": len(photos), "photos": photos,
            "created_at": f"{day}T00:00:00" if day else None, "updated_at": None,
            "created_by": None, "deleted_in_plangrid": False,
        })
        d = {"number": n, "title": e["title"].strip(), "description": e["description"].strip(),
             "corrective_action": str(e.get("corrective_action") or "").strip(),
             "origin": "authored", "confidence": "high", "field_note": e["description"].strip()}
        if e.get("editor_note"):
            d["editor_note"] = str(e["editor_note"]).strip()
        if not photos:
            d["photo_mode"] = "own_photos"  # an empty paste row for a photo added in Word
        drafted.append(d)
    if missing:
        sys.exit("ERROR: photo(s) not found under " + os.path.abspath(args.photos) + ":\n  " + "\n  ".join(missing))

    data = os.path.join(pipe, "data")
    os.makedirs(data, exist_ok=True)
    drafted_path = os.path.join(data, "drafted_items.json")
    old_items = load(os.path.join(data, "items.json"))
    drafted_doc, renum = carry_over(drafted, drafted_path, items, old_items)
    with open(os.path.join(data, "items.json"), "w", encoding="utf-8") as f:
        json.dump(items, f, indent=2)
    with open(drafted_path, "w", encoding="utf-8") as f:
        json.dump(drafted_doc, f, indent=2)
    record_run(os.path.join(data, "notes_runs.json"), old_items, renum)
    carry_order(os.path.join(data, "review_sheet.json"), renum)
    carry_printed(os.path.join(data, "printed_wording.json"), renum, photo_uids(old_items, items, renum))

    cfg_path = os.path.join(pipe, "build", "report.config.json")
    with open(cfg_path, encoding="utf-8") as f:
        cfg = json.load(f)
    cfg["sheet_clips"] = False
    with open(cfg_path, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)

    n_photos = sum(len(i["photos"]) for i in items)
    print(f"notes        : {len(items)} item(s), {n_photos} photo(s) -> data/items.json, data/drafted_items.json")
    if n_photos:
        r = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "normalize_photos.py"),
                            "--items", os.path.join(data, "items.json"),
                            "--dest", os.path.join(pipe, "build", "thumbs_uniform"),
                            "--dims-out", os.path.join(data, "thumb_dims.json")],
                           cwd=pipe, capture_output=True, text=True)
        print((r.stdout or "").strip())
        if r.returncode:
            sys.exit("ERROR: normalize_photos.py failed:\n" + (r.stderr or "")[-2000:])
    print("sheet clips  : off (no PlanGrid drawing; item pages show Location and Date Recorded)")
    print("next         : prefill_config.py, then RENDER_ONLY=1 bash scripts/run_pipeline.sh")
    return 0


if __name__ == "__main__":
    sys.exit(main())
