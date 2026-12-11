#!/usr/bin/env python3
"""
build_master.py, assemble the render-ready master_report_items.json.

This closes the gap an earlier pipeline left open: master_report_items.json was
assembled ad hoc from items.json plus hand-written drafts, so a report could not
be rebuilt from source without redoing that step by hand. This script makes the
assembly reproducible.

Inputs
  data/items.json           consolidate.py output, the PlanGrid facts
  data/drafted_items.json   the human/model judgment layer, keyed by PlanGrid number.
                            Either a bare list of entries, or an object
                            {"items": [...], "merges": [...]} (schema in SKILL.md)
Output
  build/master_report_items.json

Rules enforced here so the renderer never has to care:
  - NO EM OR EN DASHES anywhere in any string. Swept and asserted, not hoped for.
    (Standing EPLUS report rule; verify_report.py asserts zero in the document.)
  - Corrective actions always start with a capital letter.
  - photo_paths are BASENAMES ONLY. The renderer resolves them against its own
    thumbs_uniform directory. Passing absolute source paths silently renders the
    unnormalized, EXIF-sideways original.
  - Items with no drafted entry fail loudly rather than rendering blank. When two
    PlanGrid tasks share a number, each needs its own entry carrying the task's
    "uid" from items.json; one text is never printed for both.
  - Entries with origin "reviewer_final" or "user_reviewed" are human-approved
    text: never sanitized, never recapitalised, exempt from the voice guard, and
    the build FAILS if sanitize() would have changed them.
  - Reviewer pin merges ("merges": [{"into": N, "from": M, "drop_photos": [..]}])
    are applied in memory: the absorbed pin's photos fold into the target in
    chronological order (deduped by uid, named photos dropped) and the absorbed
    pin is omitted. items.json is never mutated to record a human decision.
    N and M are PlanGrid numbers or uids; a number two tasks share needs the uid.
  - An entry's optional "removed_photos": [uid or file name, ...] names photos a
    reviewer took out of the report; they stay out of every later render.
  - date_recorded is the PIN's created_at (MM/DD/YYYY), never a photo timestamp.
    Field result 2026-09-14: the renderer used to take the date from photo
    titles, so 27 of 38 photo-less items printed "N/A" and the report had to be
    re-delivered. photo_date is still carried for the record.
  - Pins PlanGrid deleted or archived arrive flagged deleted_in_plangrid
    (run_pipeline.sh always consolidates with --keep-deleted since 0.9.0).
    This step applies the decision: report.config.json "deleted_pins" is
    "drop" (default) or "keep"; KEEP_DELETED=1 still means keep. Kept pins
    carry the flag so the renderer banners them and marks the TOC. Changing
    the decision is therefore a re-render, never a data re-run.
  - drafted_items.json may carry "omit": [N or uid, ...], pins the reviewer
    dropped from the report (update_report.py --drop). A number drops every task
    that has it, a uid that task only. items.json is never edited.
  - Every row carries the task's "uid" when it has one: the plangrid_ref alone
    does not tell two tasks with one number apart.
  - Entries with "blank": true (blank_template.py, an empty fill-in report)
    render as empty pages: no title, no description, no N/A, no voice check.

Usage:
    python3 build_master.py --items data/items.json \
        --drafted data/drafted_items.json -o build/master_report_items.json
"""
import argparse
import json
import os
import re
import sys
from collections import Counter

DASH_RE = re.compile(r"[–—]")
UNDETERMINED_CA = "N/A, see Editor's Note"

# Item descriptions are written in field-report voice: the engineer stating what the
# condition IS. Two failure modes get caught here because both read badly to a client
# and both are easy to slip back into:
#   1. Narrating the evidence ("the photograph shows...", "not visible in the frame").
#      The report describes the site, not the photo library.
#   2. Third person self-reference ("the field engineer recorded..."). This report is
#      written BY the field engineer, so that reads as someone else talking about them.
# Editor's Notes are internal and exempt, they may discuss photos and pins freely.
#
# The patterns match NARRATION, not the bare nouns. "No accompanying photograph"
# is field-report voice stating an absence of evidence and is allowed; "the
# photograph shows" is not. Field result 2026-09-14: the bare-noun rule blocked a
# render on a deleted pin whose whole note was one word, and those thin pins are
# exactly the ones that need to say no photo exists. verify_report.py imports
# this list so the two never disagree.
VOICE_BANNED = [
    r"\b(photo(graph)?s?|images?|pictures?|frames?)\s+(show|depict|capture|indicate|reveal|confirm|suggest)",
    r"\b(in|from|per|within)\s+(the|this|that|each|these|both)\s+(photo(graph)?s?|images?|pictures?|frames?)\b",
    r"\b(as|is|are|was|were)\s+(shown|seen|pictured|visible|evident)\s+(in|from)\s+(the|this|that)\s+(photo|image|picture|frame)",
    r"\bthis photo", r"\bin the frame", r"\bnot determinable from",
    r"\bfield engineer", r"\bno description was recorded",
    # Statements ABOUT the photo instead of the site. Field result 2026-09-23
    # (test-punch step 7 and a live CTX2 run): "The image is unclear." passed the
    # narration patterns above because it has no narration verb.
    # ("frame" is left out on purpose: "the frame is bent" is a rack or door
    # frame, a real site condition.)
    r"\b(the|this|that|these|those)\s+(photo(graph)?s?|images?|pictures?)\s+(is|are|was|were|appears?|seems?|looks?)\b",
    r"\b(photo(graph)?|image|picture)s?\s+(is|are)?\s*(unclear|blurry|blurred|out of focus|inconclusive|too dark)\b",
    # Statements about the pin note instead of the site ("the note says ...").
    # "reads" stays allowed: "The field note reads only Up, with no accompanying
    # photograph." is how a thin pin states that nothing more was recorded.
    # Field result 2026-09-23 (CTX2 build-first run): 16 drafts said "the pin note
    # requests / records / flags ..." and passed, so the verb list is wide.
    r"\b(the|this)\s+(pin\s+|field\s+)?note\s+(says|states|mentions|indicates|describes|requests|records"
    r"|flags|asks|calls|notes|reports|lists|identifies|references|documents|suggests|specifies|asserts)\b",
    r"\b(the|this)\s+pin\s+(says|states|mentions|indicates|describes|requests|records|flags|asks|calls"
    r"|notes|reports|identifies|references|documents|suggests)\b",
    r"\bper the (pin |field )?note\b",
]


# PlanGrid's sheet-name OCR reads the character after a leading T as the LETTER O
# rather than a ZERO when drawings are uploaded, so a set that is really T02-01A1
# comes back as TO2-01A1. The upload-side fix is to correct each sheet name by hand
# at upload time, which is easy to forget and is not something the report can rely on.
# Every sheet in the punch corpus (85 distinct, all T-series) uses a zero, so the
# correct form is unambiguous.
#
# Scoped deliberately narrowly: a leading T, then a LETTER O, then a DIGIT. That
# matches TO2-01A1 and TO5-09 while leaving any genuine word starting with "TO"
# alone, because a real sheet designator always has a digit in that position.
SHEET_OCR_RE = re.compile(r"\bT[Oo](?=\d)")


def normalize_sheet(name):
    """Repair the PlanGrid letter-O-for-zero OCR error in a sheet designator."""
    return SHEET_OCR_RE.sub("T0", name or "")


def sanitize(s):
    """Remove em/en dashes and hyphens used as em dashes. Preserve real hyphens.

    A dash between digits becomes a hyphen with the same spacing ("10–12" ->
    "10-12", "10 – 12" -> "10 - 12"; a comma there would say cabinets 10 and 12,
    not 10 through 12). A spaced hyphen between digits stays exactly as written:
    "Cabinets 10 - 12" is a range and "Rack 3 - 48 port panel" is a pause, no rule
    can tell them apart, and the wrong guess names a device that does not exist.
    Any other dash becomes a comma with its spacing normalised: field result
    2026-09-23, "Switch Cabinet Position – Cabinets 201 & 202" rendered as
    "Position , Cabinets" because the dash was replaced in place.
    A blank line becomes one line break before that: collapsed to a space, it turned
    "Two conditions:\\n\\n- open floor box" into "Two conditions:, open floor box".

    Repeated until nothing changes, so text that has been through once (a saved
    edit, marked user_reviewed) is always clean the next time.
    """
    if not isinstance(s, str):
        return s
    while True:
        out = _sanitize_once(s)
        if out == s:
            return out
        s = out


def _sanitize_once(s):
    s = re.sub(r"\s*\n\s*", "\n", s)
    s = re.sub(r"(?<=\d)(?: +- +|\s+[–—]\s+)(?=\d)", " - ", s)
    s = re.sub(r"(?<=\d)\s*[–—]\s*(?=\d)", "-", s)
    s = re.sub(r"\s*[–—]\s*", ", ", s)
    s = re.sub(r"(?<!\d) - | - (?!\d)", ", ", s)
    s = re.sub(r",\s*,", ",", s)
    s = re.sub(r"\s+,", ",", s)
    s = re.sub(r"\s{2,}", " ", s)
    return s.strip().strip(",").strip()


def walk_sanitize(obj):
    if isinstance(obj, str):
        return sanitize(obj)
    if isinstance(obj, list):
        return [walk_sanitize(v) for v in obj]
    if isinstance(obj, dict):
        return {k: walk_sanitize(v) for k, v in obj.items()}
    return obj


def capitalize_first(s):
    if not s:
        return s
    return s[0].upper() + s[1:]


def fmt_date(iso):
    """'2026-08-27T20:41:19.233746' or '2026-08-27' -> '08/27/2026'; None if unparsable."""
    m = re.match(r"^(\d{4})-(\d{2})-(\d{2})", str(iso or ""))
    return f"{m.group(2)}/{m.group(3)}/{m.group(1)}" if m else None


def named(refs, uids):
    """Split a list of pins into ({numbers}, {uids}); "7" and "#7" are numbers."""
    numbers, ids = set(), set()
    for r in refs:
        s = str(r).strip()
        if s not in uids and s.lstrip("#").isdigit():
            numbers.add(int(s.lstrip("#")))
        elif s:
            ids.add(s)
    return numbers, ids


def keep_photos(photos, entry):
    """The photos a reviewer did not take out of the report ("removed_photos")."""
    out = {str(n).strip() for n in (entry or {}).get("removed_photos") or []}
    return [p for p in photos if not out & {p["uid"], f"{p['uid']}.jpg", os.path.basename(p.get("path") or "")}]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--items", default="data/items.json")
    ap.add_argument("--drafted", default="data/drafted_items.json")
    ap.add_argument("-o", "--out", default="build/master_report_items.json")
    ap.add_argument("--omit", default="", help="comma list of PlanGrid numbers or uids to drop")
    ap.add_argument("--config", default=None,
                    help="report.config.json (default: beside the output); read for deleted_pins")
    args = ap.parse_args()

    items = json.load(open(args.items, encoding="utf-8"))
    cfg_path = args.config or os.path.join(os.path.dirname(os.path.abspath(args.out)), "report.config.json")
    try:
        cfg = json.load(open(cfg_path, encoding="utf-8"))
    except (OSError, ValueError):
        cfg = {}

    # drafted_items.json is either the historical bare list, or an object
    # {"items": [...], "merges": [...], "omit": [...]} so reviewer decisions
    # (pin merges, pins dropped from the report) live in the judgment layer
    # instead of as a mutation of items.json.
    drafted_doc = json.load(open(args.drafted, encoding="utf-8"))
    omit_doc = []
    if isinstance(drafted_doc, dict):
        drafted_list = drafted_doc["items"]
        merges = drafted_doc.get("merges", [])
        omit_doc = drafted_doc.get("omit") or []
    else:
        drafted_list = drafted_doc
        merges = []
    # Workers sometimes emit the number as a string; the join is on PlanGrid ints.
    for d in drafted_list:
        d["number"] = int(d["number"])
    lacking = [f"#{d['number']} ({', '.join(f for f in ('title', 'description') if not d.get(f))})"
               for d in drafted_list if not d.get("blank") and (not d.get("title") or not d.get("description"))]
    if lacking:
        sys.exit("ERROR: every drafted item needs a title and a description. Missing on: "
                 + ", ".join(lacking))
    drafted, drafted_uid, twice = {}, {}, set()
    for d in drafted_list:
        if d.get("uid"):
            drafted_uid[d["uid"]] = d
        same = drafted.setdefault(d["number"], [])
        if any(p != d and not (d.get("uid") and p.get("uid") and d["uid"] != p["uid"]) for p in same):
            twice.add(d["number"])
        if d not in same:
            same.append(d)
    if twice:
        sys.exit(f"ERROR: {args.drafted} has two different entries for {sorted(twice)}; keep one of each "
                 "(when two PlanGrid tasks share the number, give each entry its \"uid\" from items.json).")
    uids = {i["uid"] for i in items if i.get("uid")}
    omit, omit_uids = named(args.omit.split(",") + list(omit_doc), uids)

    def entry_of(it):
        """The task's own entry: the one with its uid, else the one for its number,
        never one that belongs to another task with the same number."""
        if it.get("uid") in drafted_uid:
            return drafted_uid[it["uid"]]
        free = [d for d in drafted.get(it["number"], []) if d.get("uid") not in uids]
        return free[0] if len(free) == 1 else None

    def label(it):
        return f"#{it['number']} uid {it.get('uid')}: {(it.get('description') or it.get('title') or '(no note)')[:80]!r}"

    # Pins PlanGrid has deleted or archived. Since 0.9.0 consolidate keeps them
    # (flagged deleted_in_plangrid) and THIS step applies the decision, so
    # changing it is a re-render, not a re-run of the data steps:
    #   report.config.json "deleted_pins": "drop" (default) | "keep"
    #   KEEP_DELETED=1 in the environment still means keep (older runs).
    keep_deleted = str(cfg.get("deleted_pins") or "").lower() == "keep" \
        or os.environ.get("KEEP_DELETED", "").strip() not in ("", "0")
    deleted_nums = [i["number"] for i in items if i.get("deleted_in_plangrid")]
    absorbed = []

    def dropped(it):
        return it["number"] in omit or it.get("uid") in omit_uids

    def left_out(it):
        # by task, not by number: a live pin can share a deleted pin's number
        return dropped(it) or any(it is a for a in absorbed) \
            or bool(it.get("deleted_in_plangrid") and not keep_deleted)

    for it in items:
        it["photos"] = keep_photos(it["photos"], entry_of(it))

    # Apply merges in memory: fold the absorbed pin's photos in, dedupe by uid,
    # keep chronological order, drop named photos, and auto-omit the absorbed pin.
    def merge_end(mg, k):
        """The one task a merge's "into" or "from" names."""
        numbers, ids = named([mg[k]], uids)
        hits = [i for i in items if i["number"] in numbers or i.get("uid") in ids]
        if not hits:
            sys.exit(f"ERROR: merge {mg['from']} -> {mg['into']} names a pin not in {args.items}.")
        if len(hits) > 1:
            hits = [i for i in hits if not left_out(i)] or hits
        if len(hits) > 1:
            sys.exit(f"ERROR: merge {mg['from']} -> {mg['into']}: more than one PlanGrid task is #{hits[0]['number']}, "
                     f"and folding the wrong one in would lose a finding. Give \"{k}\" the uid of the one you mean:\n"
                     + "\n".join(f"  {label(i)}" for i in hits))
        return hits[0]

    merges = [dict(mg, into=merge_end(mg, "into"), **{"from": merge_end(mg, "from")}) for mg in merges]
    while merges:
        # a pin that absorbs another goes after it, whatever order they are listed in
        mg = next((m for m in merges if not any(o["into"] is m["from"] for o in merges)), None)
        if mg is None:
            sys.exit("ERROR: these merges go in a circle, so every pin in them would leave the report: "
                     + ", ".join(f"{m['from']['number']} -> {m['into']['number']}" for m in merges))
        merges.remove(mg)
        dst, src = mg["into"], mg["from"]
        into, src_n = dst["number"], src["number"]
        if not keep_deleted and dst.get("deleted_in_plangrid") and not src.get("deleted_in_plangrid") \
                and not dropped(dst) and not any(m["from"] is dst for m in merges):
            sys.exit(f"ERROR: merge {src_n} -> {into}: PlanGrid deleted #{into} and deleted pins are left out, so "
                     f"#{src_n} would disappear with it. Merge the other way ({into} -> {src_n}), or set "
                     f"deleted_pins to keep.")
        have = {p["uid"] for p in dst["photos"]}
        drops = [d for d in mg.get("drop_photos") or [] if str(d).strip()]
        for p in keep_photos(src["photos"], entry_of(dst)):
            title = p.get("title") or ""
            if any(d in title for d in drops):
                continue
            if p["uid"] in have:
                continue
            dst["photos"].append(p)
        dst["photos"].sort(key=lambda p: p.get("captured") or "")
        dst["merged_from"] = sorted(set(dst.get("merged_from", []) + [src_n]))
        absorbed.append(src)

    shown = [i for i in items if not left_out(i)]
    counts = Counter(i["number"] for i in shown)
    untold = [i for i in shown if counts[i["number"]] > 1 and i.get("uid") not in drafted_uid]
    if untold:
        sys.exit("ERROR: more than one PlanGrid task has the same number, so each needs its own drafted entry with "
                 "its \"uid\". No entry for:\n" + "\n".join(f"  {label(i)}" for i in untold))
    missing = [i["number"] for i in shown if entry_of(i) is None]
    if missing:
        hint = ""
        if keep_deleted and set(missing) & set(deleted_nums):
            hint = (f" {sorted(set(missing) & set(deleted_nums))} are pins PlanGrid deleted, kept by "
                    f"deleted_pins=keep; draft them, or set deleted_pins back to drop.")
        sys.exit(f"ERROR: no drafted entry for PlanGrid items {missing}. "
                 f"Every item must be drafted, including undeterminable ones." + hint
                 + "".join(f"\n  {label(i)} (no entry for #{i['number']} carries this task's uid)"
                           for i in shown if entry_of(i) is None and i["number"] in drafted))

    master, display_n = [], 0
    for it in sorted(shown, key=lambda x: x["number"]):
        num = it["number"]
        d = entry_of(it)
        display_n += 1
        uid = {"uid": it["uid"]} if it.get("uid") else {}

        # An empty fill-in page (blank_template.py): every field stays empty so
        # the engineer types into it in Word; nothing reads "N/A".
        if d.get("blank"):
            master.append({
                "display_number": display_n, "plangrid_ref": f"#{num}", **uid, "blank": True,
                "title": "", "description": "", "corrective_action": "", "location": "",
                "sheet_display": "", "sheet_name": "", "sheet_description": "",
                "photo_paths": [], "photo_titles": [], "origin": "blank_template",
                "confidence": None, "field_note_original": None, "precedent_note": None,
                "editor_note": None, "photo_mode": None, "status": None,
                "date_recorded": "", "created_at": None, "photo_date": None,
                "deleted_in_plangrid": False,
            })
            continue

        # Text that a human approved is never altered by the pipeline. It must
        # arrive already clean; anything sanitize would change is an error, not
        # a silent rewrite.
        protected = d.get("origin") in ("reviewer_final", "user_reviewed")
        if protected:
            for field in ("title", "description", "corrective_action"):
                val = d.get(field)
                if val and sanitize(val) != val:
                    sys.exit(f"ERROR: pin {num} has origin {d['origin']!r} but its "
                             f"{field} is not sanitize-clean. Fix the source text "
                             f"explicitly instead of letting the pipeline rewrite "
                             f"approved wording. Offending value: {val!r}")

        ca = d.get("corrective_action") or UNDETERMINED_CA
        sheet_name = normalize_sheet(it.get("sheet_name") or "")
        sheet_desc = it.get("sheet_description") or ""
        sheet_display = f"{sheet_name}, {sheet_desc}" if sheet_desc else (sheet_name or "N/A")

        room = (it.get("room") or "").strip()

        master.append({
            "display_number": display_n,
            "plangrid_ref": f"#{num}",
            **uid,
            "title": d["title"],
            "description": d["description"],
            "corrective_action": ca if protected else capitalize_first(sanitize(ca)),
            # PlanGrid room is empty on 100% of pins in this pull. Say so rather
            # than printing a bare "N/A" the reader has to interpret.
            "location": room or ("Not recorded in PlanGrid, see sheet reference" if sheet_name else ""),
            "sheet_display": sheet_display,
            "sheet_name": sheet_name,
            "sheet_description": sheet_desc,
            # the name normalize_photos.py writes, whatever the original was called
            "photo_paths": [f"{p['uid']}.jpg" for p in it["photos"]],
            "photo_titles": [p["title"] for p in it["photos"]],
            "origin": d.get("origin"),
            "confidence": d.get("confidence"),
            # the engineer's verbatim pin note, carried for traceability and the
            # review spreadsheet; never rendered
            "field_note_original": d.get("field_note"),
            "precedent_note": d.get("precedent_note"),
            "editor_note": d.get("editor_note"),
            # For items without photos: "own_photos" renders the blank paste
            # grid, "none" suppresses the grid and the Photos label entirely,
            # "followup" renders the blank grid (an editor_note should say a
            # revisit is planned). Absent means own_photos.
            "photo_mode": d.get("photo_mode"),
            "status": it.get("status"),
            # The pin's own creation date, which every PlanGrid item has. This is
            # what the Date Recorded row prints; photo_date is record only.
            "date_recorded": fmt_date(it.get("created_at")),
            "created_at": it.get("created_at"),
            # captured can be null: PlanGrid gives no shot time for some photos (field
            # result 2026-10-06, Project Miner Warehouse: all 11, and this line crashed).
            "photo_date": ((it["photos"][0].get("captured") or "")[:8] or None) if it["photos"] else None,
            # True when consolidate.py ran with --keep-deleted and PlanGrid had the
            # pin deleted or archived. Rendered as a red banner plus a TOC marker.
            "deleted_in_plangrid": bool(it.get("deleted_in_plangrid")),
        })

    master = walk_sanitize(master)

    # Belt and braces: assert the dash rule actually held.
    blob = json.dumps(master, ensure_ascii=False)   # escaped, no dash would ever match
    bad = DASH_RE.findall(blob)
    if bad:
        sys.exit(f"ERROR: {len(bad)} em/en dashes survived sanitization.")

    # voice guard, descriptions only. Human-approved text is exempt: the
    # reviewer outranks the style rule.
    offenders = []
    for m in master:
        if m.get("origin") in ("reviewer_final", "user_reviewed"):
            continue
        for pat in VOICE_BANNED:
            hit = re.search(pat, m["description"], re.I)
            if hit:
                offenders.append(f"  {m['plangrid_ref']}: {hit.group(0)!r} in description")
    if offenders:
        sys.exit("ERROR: item descriptions must be in field-report voice, not photo "
                 "narration or third person.\n" + "\n".join(offenders))

    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    json.dump(master, open(args.out, "w", encoding="utf-8"), indent=2)

    # A clip file is named by the number, so with two tasks of one number in the report
    # nothing says whose drawing it is: neither shows it, as in extract_sheet_clips.py. The entry
    # stays under another name, so the drawing is back when only one of them is in the report again.
    dims_path, withheld = os.path.join(os.path.dirname(os.path.abspath(args.out)), "sheet_clip_dims_jpg.json"), []
    if os.path.isfile(dims_path):
        with open(dims_path, encoding="utf-8") as fh:
            dims = json.load(fh)
        was = dict(dims)
        for n, c in counts.items():
            here, aside = f"item_{n}.jpg", f"withheld:item_{n}.jpg"
            if c > 1 and here in dims:
                dims[aside] = dims.pop(here)
            elif c == 1 and aside in dims:
                dims.setdefault(here, dims.pop(aside))
        withheld = [n for n, c in sorted(counts.items()) if c > 1 and f"withheld:item_{n}.jpg" in dims]
        if dims != was:
            with open(dims_path, "w", encoding="utf-8") as fh:
                json.dump(dims, fh, indent=1)

    origins = {}
    for m in master:
        origins[m["origin"]] = origins.get(m["origin"], 0) + 1
    print(f"wrote {args.out}")
    omitted = sorted(i["number"] for i in items if left_out(i))
    print(f"  items          : {len(master)} (omitted {omitted or 'none'})")
    strays = sorted(omit_uids - uids)
    if strays:
        print(f"  omit, not here : {strays} (no task in {args.items} has this uid)")
    if withheld:
        print(f"  no pin clip    : {withheld} is two tasks now, and one drawing cannot be matched to either")
    print(f"  photos         : {sum(len(m['photo_paths']) for m in master)}")
    print(f"  origins        : {origins}")
    print(f"  with precedent : {sum(1 for m in master if m['precedent_note'])}")
    print(f"  editor notes   : {sum(1 for m in master if m['editor_note'])}")
    undated = [m["plangrid_ref"] for m in master if not m["date_recorded"] and not m.get("blank")]
    print(f"  date recorded  : {len(master) - len(undated)} from pin created_at"
          + (f", MISSING on {undated}" if undated else ""))
    deleted = [m["plangrid_ref"] for m in master if m["deleted_in_plangrid"]]
    if deleted:
        print(f"  deleted, kept  : {deleted} (marked in the document; deleted_pins=keep)")
    elif deleted_nums:
        print(f"  deleted, dropped: {['#' + str(n) for n in deleted_nums]} (deleted_pins=drop, the default)")
    print(f"  em/en dashes   : 0 (asserted)")


if __name__ == "__main__":
    main()
