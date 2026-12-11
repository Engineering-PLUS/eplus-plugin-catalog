#!/usr/bin/env python3
"""
blank_template.py -- the data for an empty, fill-in punch report.

For a user who asked for an empty report instead of one built from PlanGrid
(run order, section 1, "No match", or "a blank report" in so many words): N
blank item pages the engineer fills in by hand in Word, each with an empty
Location and Date Recorded, an empty Item Description and Corrective Action,
and one empty photo row to paste into. No drawing-sheet clip column: there is
no PlanGrid drawing behind an empty report (it sets "sheet_clips": false in
build/report.config.json).

Writes data/items.json and data/drafted_items.json. The rest is the normal
render path, from _pipeline/:

    python3 scripts/blank_template.py [--pages 3]
    python3 scripts/prefill_config.py --project-name "<what the user typed>" [--project-folder <dir>]
    RENDER_ONLY=1 bash scripts/run_pipeline.sh
    python3 scripts/package.py <workspace> "<deliver to>" --template-only

A workspace that already holds a drafted report keeps it: its data files, the
order and rows of an imported review sheet (data/review_sheet.json) included,
are renamed to *.before-blank-N.json first, and the output says so.

build_master.py keeps blank items blank (no title, no N/A, no voice check), and
package.py --template-only delivers the body and the cover only.
"""
import argparse
import json
import os
import sys


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def has_draft(path):
    """True when the file holds at least one drafted (not blank) item."""
    doc = load(path) or []
    rows = doc.get("items", []) if isinstance(doc, dict) else doc
    return any(not d.get("blank") for d in rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pages", type=int, default=3, help="blank item pages (default 3)")
    ap.add_argument("--data", default="data", help="data folder (default data/)")
    args = ap.parse_args()
    if args.pages < 1:
        sys.exit("ERROR: --pages must be at least 1.")

    os.makedirs(args.data, exist_ok=True)
    items = [{"number": n, "title": "", "photos": [], "sheet_name": "", "sheet_description": "",
              "room": "", "status": "", "created_at": None} for n in range(1, args.pages + 1)]
    drafted = {"items": [{"number": n, "blank": True} for n in range(1, args.pages + 1)]}
    stems = ("items", "drafted_items", "review_sheet")
    review = load(os.path.join(args.data, "review_sheet.json"))
    review = review if isinstance(review, dict) else {}
    aside = list(stems[:2]) if has_draft(os.path.join(args.data, "drafted_items.json")) else []
    if review.get("order") or review.get("added"):   # they would be applied to the blank pages
        aside.append("review_sheet")
    aside = [s for s in aside if os.path.isfile(os.path.join(args.data, f"{s}.json"))]
    if aside:
        n = 1
        while any(os.path.exists(os.path.join(args.data, f"{s}.before-blank-{n}.json")) for s in stems):
            n += 1
        for s in aside:
            os.replace(os.path.join(args.data, f"{s}.json"), os.path.join(args.data, f"{s}.before-blank-{n}.json"))
        print(f"KEPT          : this workspace already held a report; its data is now in {args.data}/: "
              + ", ".join(f"{s}.before-blank-{n}.json" for s in aside) + ". Rename every one of them back "
              f"(and set \"sheet_clips\" true in build/report.config.json if it had drawings) to return to it.")
    files = [("items.json", items), ("drafted_items.json", drafted)]
    if "review_sheet" in aside and review.get("imported"):
        # the sheets already imported stay known, or one left in build/ is called "never imported"
        files.append(("review_sheet.json", {"imported": review["imported"]}))
    for name, doc in files:
        with open(os.path.join(args.data, name), "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=2)
    cfg_path = os.path.join(os.path.dirname(os.path.abspath(args.data)), "build", "report.config.json")
    if os.path.isfile(cfg_path):
        with open(cfg_path, encoding="utf-8") as f:
            cfg = json.load(f)
        cfg["sheet_clips"] = False
        with open(cfg_path, "w", encoding="utf-8") as f:
            json.dump(cfg, f, indent=2)
    print(f"blank template: {args.pages} empty item page(s) -> {args.data}/items.json, {args.data}/drafted_items.json"
          " (no sheet-clip column)")


if __name__ == "__main__":
    main()
