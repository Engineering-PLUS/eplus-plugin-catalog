#!/usr/bin/env python3
"""
finish_list.py -- what the built draft still needs, each with the command that supplies it.

run_pipeline.sh calls this after every verified render; run it by hand from
_pipeline/ with no arguments. It reads what the pipeline produced
(build/report.config.json, build/master_report_items.json, build/run.json,
data/items.json, data/triage.json) and writes:

  build/finish.json   the list, machine-readable
  ISSUES-LIST.md      the block between <!-- finish-list:start --> and
                      <!-- finish-list:end --> (appended if the markers are absent)
  stdout              the same list as markdown, for the final message

Why it exists (0.9.0): the report is built first with every decision at its
house default and delivered, and the questions come after. Users fire and forget; a run that
asked before building sat waiting for an answer and never produced a draft
(field result 2026-09-09: 47 minutes of waiting across three question rounds).
Now the draft always exists, and this list is the whole of what is left, split
into what blocks issuing and what is a review point. Every entry names one
update_report.py command, so supplying a missing piece is a surgical re-render,
not a rebuild.
"""
import argparse
import hashlib
import json
import os
import re
import sys

START, END = "<!-- finish-list:start -->", "<!-- finish-list:end -->"
UPD = "python3 scripts/update_report.py"

LABELS = {
    "client_display_name": ("Client name", '--set client_display_name="<as it reads on the cover>"'),
    "site_address": ("Site address", '--set site_address="<street>, | <city, state>"'),
    "ep_project_no": ("EP project number", '--set ep_project_no=<number>'),
    "cover_subtitle": ("Building or area (cover subtitle)", '--set cover_subtitle="<Building A>"'),
    "inspector": ("Inspector (who walked it)", '--set inspector="<First Last>"'),
    "inspection_date": ("Walk date", '--set inspection_date=YYYY-MM-DD'),
}


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def missing(v):
    if v is None:
        return True
    if isinstance(v, str):
        return not v.strip() or v.strip().startswith("<")
    if isinstance(v, list):
        return not v or all(missing(x) for x in v)
    return False


def refs(nums):
    return ", ".join(f"#{n}" if str(n).isdigit() else str(n) for n in nums)


def refnum(m):
    """12 for "#12"; a row the reviewer added in the sheet keeps its own ref (R1)."""
    r = str(m.get("plangrid_ref") or "").lstrip("#")
    return int(r) if r.isdigit() else r


def row_names(master):
    """One name per row, as the review sheet shows it: 12, R1, and "#7 (2)" for a second task numbered 7."""
    nums = [refnum(m) for m in master]
    return [f"#{n} ({nums[:i].count(n) + 1})" if n in nums[:i] else n for i, n in enumerate(nums)]


def replace_block(text, block):
    if START in text and END in text:
        pre, rest = text.split(START, 1)
        _, post = rest.split(END, 1)
        return f"{pre}{START}\n{block}\n{END}{post}"
    lines = text.split("\n", 1)
    head, tail = (lines[0], lines[1] if len(lines) > 1 else "")
    # right under the H1, so the reviewer sees it first
    return f"{head}\n\n{START}\n{block}\n{END}\n{tail}"


def imported(path, data):
    with open(path, "rb") as f:
        digest = hashlib.md5(f.read()).hexdigest()
    return digest in load(os.path.join(data, "review_sheet.json"), {}).get("imported", []) \
        + [r.get("md5") for r in load(os.path.join(data, "reviewed_docx.json"), {}).get("imported", [])]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--pipeline", default=".")
    ap.add_argument("--build", default="build")
    ap.add_argument("--data", default="data")
    ap.add_argument("--no-docs", action="store_true", help="write build/finish.json and stdout only")
    args = ap.parse_args()

    pipe = os.path.abspath(args.pipeline)
    build = os.path.join(pipe, args.build)
    data = os.path.join(pipe, args.data)
    cfg = load(os.path.join(build, "report.config.json"), {})
    master = load(os.path.join(build, "master_report_items.json"), [])
    items = load(os.path.join(data, "items.json"), [])
    triage = load(os.path.join(data, "triage.json"), {})
    run = load(os.path.join(build, "run.json"), {})
    sources = cfg.get("fact_sources") or {}

    blocking, review = [], []

    def add(lst, what, detail, cmd=None):
        lst.append({"what": what, "detail": detail, "command": f"{UPD} {cmd}" if cmd else None})

    # --- cover facts ------------------------------------------------------------
    # With the reviewer's own cover (cover_mode supplied, blank or none) no cover
    # is written, so its facts are not asked for; the client name stays, the
    # body's footer carries it. Field request 2026-10-29: "an option to create my
    # own coversheet so it doesn't waste time doing it".
    mode = cfg.get("cover_mode") or ("none" if cfg.get("include_cover") is False else "template")
    own_cover = mode != "template"
    if own_cover:
        add(review, "Cover", f"not built (cover_mode {mode}); "
            + ("the report starts at the contents page" if mode == "none"
               else "page 1 of the body is blank for your own coversheet"),
            "--set cover_mode=template")
    for key, (label, cmd) in LABELS.items():
        if own_cover and key != "client_display_name":
            continue
        val, src = cfg.get(key), str(sources.get(key) or "")
        if missing(val):
            add(blocking, label, "missing; the cover shows [MISSING]", cmd)
        elif "confirm" in src:
            add(blocking, label, f"'{val}' is a guess from {src.replace(', confirm', '')}; confirm or correct", cmd)
    iss = str(cfg.get("issuance_date") or "").strip()
    if not own_cover and (missing(iss) or iss.upper() == "TBD"):
        add(blocking, "Issuance date", "TBD on the cover; the reviewer decides it, it is never inferred",
            "--set issuance_date=YYYY-MM-DD")
    from_profile = [LABELS[k][0] for k in LABELS if sources.get(k) == "profile" and not missing(cfg.get(k))
                    and not (own_cover and k != "client_display_name")]
    if from_profile:
        add(review, "Facts from client-profile.json", ", ".join(from_profile)
            + " came from the project folder's client profile; confirm they are still current")

    # --- pin clips --------------------------------------------------------------
    counts = run.get("counts") or {}
    task_report = (run.get("inputs") or {}).get("task_report")
    in_report = {refnum(m) for m in master}
    clip_missing = [n for n in dict.fromkeys(counts.get("clip_missing", [])) if n in in_report]
    in_pdf = (run.get("clip_similarity") or {}).get("headings")     # None: clips cut before this was recorded
    tr_route = (run.get("inputs") or {}).get("task_report_route_detail") or {}
    if cfg.get("sheet_clips") is False:
        pass  # a report with no drawings (notes, or an empty fill-in report): no clips to ask for
    elif not task_report and tr_route.get("status") in ("fallback", "skipped"):
        where = (f"It is in PlanGrid under Tasks > Reports as '{tr_route['report_name']}'"
                 if tr_route.get("report_name") else "Export it in PlanGrid (Tasks > Export (All) > PDF)")
        add(blocking, "Drawing pin clips", f"none: the PlanGrid Task Report export did not reach the workspace "
            f"({tr_route.get('reason') or 'no reason recorded'}), so all {len(master)} items read '(no pin clip)'. "
            f"{where}: Save it, then put it in the project folder or upload it",
            '--task-report "<path to the Task Report PDF>"')
    elif not task_report:
        add(blocking, "Drawing pin clips", f"none: no readable PlanGrid Task Report PDF was available, so all "
            f"{len(master)} items read '(no pin clip)'. Export the Task Report from PlanGrid, put it in the "
            "project folder or upload it", '--task-report "<path to the Task Report PDF>"')
    elif clip_missing and in_pdf is not None and not in_report & set(in_pdf) \
            and set(clip_missing) >= {n for n in in_report if isinstance(n, int)}:
        add(blocking, "Drawing pin clips", f"none: {os.path.basename(task_report)} has no page for any of the {len(master)} "
            "items, so it is another walk's export or one from before these pins. Export the Task Report of this walk from "
            "PlanGrid, put it in the project folder or upload it", '--task-report "<path to the Task Report PDF>"')
    elif clip_missing:
        add(review, "Drawing pin clips", f"no clip for {refs(clip_missing)} in {os.path.basename(task_report)}; "
            "a task that is not placed on a sheet has no drawing; for the others a newer Task Report export may hold it", '--task-report "<newer Task Report PDF>"')

    # extract_sheet_clips.py keeps the drawing of a pin the current PDF does not hold. Right for a
    # job of several visits; wrong when the earlier PDF was another job's or older than the pin's place.
    older = [n for n in (run.get("clip_similarity") or {}).get("kept_from_earlier") or [] if n in in_report]
    if older and task_report and cfg.get("sheet_clips") is not False:
        add(review, "Drawings from an earlier Task Report", f"the drawings for {refs(older)} come from an earlier Task Report, "
            f"not {os.path.basename(task_report)}; check they are current", '--task-report "<Task Report PDF with these pins>"')

    # --- scope decisions made by default ------------------------------------------
    deleted = [i["number"] for i in items if i.get("deleted_in_plangrid")]
    if deleted:
        kept = str(cfg.get("deleted_pins") or "drop").lower() == "keep"
        if kept:
            add(review, "Pins deleted in PlanGrid", f"{refs(deleted)} kept with a red DELETED IN PLANGRID banner",
                "--deleted-pins drop")
        else:
            add(review, "Pins deleted in PlanGrid", f"{refs(deleted)} left out (the default), so the report's "
                "numbering skips them; keep them, bannered, to match PlanGrid", "--deleted-pins keep")
    near = [n for n, _ in triage.get("near_miss", []) if n in in_report]
    if near:
        add(review, "Near-miss record-only notes", f"{refs(near)} look like record-only notes but did not match a "
            "drop phrase exactly, so they are in the report", f"--drop {','.join(str(n) for n in near)}")
    dups = [(a, b) for a, b in triage.get("possible_duplicates") or [] if a in in_report and b in in_report]
    if dups:
        add(review, "Possible duplicates", "; ".join(f"#{a} and #{b} share a photo" for a, b in dups)
            + ". Merge or drop one if they are the same condition", f"--drop <N>")
    # the renderer falls back to a photo's date, then to the only walk date, then prints N/A
    undated = [refnum(m) for m in master if not m.get("date_recorded") and not m.get("blank")]
    if undated:
        add(review, "Items nobody dated", f"{refs(undated)} show the date of their photos or the walk, or N/A when there is "
            "neither" + ("" if isinstance(cfg.get("inspection_date"), str) and cfg["inspection_date"][:1].isdigit()
                         else "; give the walk date (one date for all: --set inspection_date; several: in the notes or the sheet)"))
    # the days of the items in the report; run.json counts every pin of the pull, the deleted ones too
    shown = {re.sub(r"^(\d\d)/(\d\d)/(\d{4})$", r"\3-\1-\2", str(m.get("date_recorded") or "").strip()) for m in master}
    pin_dates = sorted(d for d in shown if re.fullmatch(r"\d{4}-\d\d-\d\d", d))
    walks = cfg.get("inspection_date") if isinstance(cfg.get("inspection_date"), list) else []
    empty = [d for d in walks if d not in shown]
    if empty and len(empty) < len(walks) and not undated and sources.get("inspection_date") == "plangrid":
        add(review, "A walk date without items", f"{', '.join(empty)} is on the cover and in the file name, and no item in the "
            "report is from that day", "--set inspection_date=" + ",".join(d for d in walks if d in shown))
    if len(pin_dates) > 1 and not (cfg.get("visit_sections") or cfg.get("visit_breaks")):
        add(review, "Two or more walk dates", f"{', '.join(pin_dates)}: one flat list, "
            + ("each item dated; " if not undated else "the items that have a date show it; ") +
            "add a 'Site Visit N' heading per date if wanted", "--set visit_sections=by_date")

    if cfg.get("visit_sections") == "by_date" and not cfg.get("visit_breaks"):
        from verify_report import visits_by_date
        mixed = visits_by_date(master)[1]
        if mixed:
            add(review, "No 'Site Visit' headings", "the items of one date do not stand together ("
                + ", then ".join(a + (f" to {b}" if b != a else "") + f" of {day}" for day, a, b in mixed[:8])
                + (", ..." if len(mixed) > 8 else "") + "), and a heading at every change of date would state visits that never took "
                "place. Each item still shows its date. For the headings, give the items of one date Order numbers next to each other in "
                "the review sheet; for a flat list, turn them off", "--set visit_sections=none")

    if isinstance(cfg.get("visit_breaks"), list) and cfg["visit_breaks"]:
        from verify_report import visits_by_breaks
        for note in visits_by_breaks(cfg["visit_breaks"], master, items)[1]:
            add(review, "Visit headings to check", f"{note}. The headings are visit_breaks in build/report.config.json; the order is the "
                "Order column of the review sheet")

    # --- items to review ------------------------------------------------------------
    def nums(pred):
        return [n for n, m in zip(names, master) if pred(m)]
    names = row_names(master)
    protected = ("user_reviewed", "reviewer_final")
    low = nums(lambda m: str(m.get("confidence") or "").lower() == "low" and m.get("origin") not in protected)
    undet = nums(lambda m: str(m.get("origin") or "") == "undetermined")
    inferred = nums(lambda m: str(m.get("origin") or "") == "photo_inferred" and m.get("origin") not in protected)
    nophoto = nums(lambda m: not m.get("photo_paths") and (m.get("photo_mode") or "own_photos") != "none")
    if undet:
        add(review, "Not determinable", f"{refs(undet)} ship marked not determinable (house policy); "
            "supply the condition if you know it", '--item <N> --description "..."')
    if low:
        add(review, "Low-confidence wording", f"{refs(low)}; each has an Editor's Note saying why",
            '--item <N> --description "..."')
    if inferred:
        add(review, "Wording inferred from photos", f"{refs(inferred)} had no usable note; the description "
            "states what the photos show", '--item <N> --description "..."')
    if nophoto:
        rows_added = not any(str(n).isdigit() for n in nophoto)
        add(review, "Items without photos", f"{refs(nophoto)} carry an empty photo grid to paste into in Word; "
            "or remove the grid" + (" there" if rows_added else " (for an added row, R1 and so on, in Word)" if any(not str(n).isdigit() for n in nophoto) else ""),
            "" if rows_added else "--item <N> --photo-mode none")

    gone = nums(lambda m: any(not os.path.isfile(os.path.join(build, "thumbs_uniform", os.path.basename(p)))
                              for p in m.get("photo_paths") or []))
    if gone:
        add(blocking, "Photos that could not be placed", f"{refs(gone)} read '[image unavailable]' where a photo belongs; "
            "get the photo back (the data pass fetches and sizes it) or paste it in Word")
    # found by the data pass, and until 0.9.19 only printed there
    unread = [(i["number"], p) for i in items for p in i.get("photos_unreadable") or [] if i["number"] in in_report]
    phone = [(n, p) for n, p in unread if p.lower().endswith((".heic", ".heif"))]
    if phone:
        add(blocking, "iPhone photos that could not be read", "; ".join(f"#{n} {p}" for n, p in phone)
            + ": left out of the report, they could not be opened here. Save them as JPG and upload those, or paste them in "
            "Word; get a photo again if it does not open on your side either")
    if len(unread) > len(phone):
        add(blocking, "Photos that could not be read", "; ".join(f"#{n} {p}" for n, p in unread if (n, p) not in phone)
            + ": left out of the report, the file cannot be opened (damaged, or only partly copied). Get the photo again, "
            "or paste it in Word")
    lost = sorted({n for n, _ in triage.get("missing_photos") or [] if n in in_report})
    if lost:
        add(blocking, "Photos missing from the pull", f"{refs(lost)} list photos whose files never arrived; "
            "run the photo download again or paste them in Word")
    absent = triage.get("not_in_pull") or []
    if absent:
        add(blocking, "Pins you asked for that are not here", f"{refs(absent)} are in the scope but not in what PlanGrid "
            "returned; check the numbers, or the pull was too narrow")
    # counted in the report itself: one of the two may be deleted in PlanGrid or left out
    shared = [n for n in sorted(in_report, key=str) if [refnum(m) for m in master].count(n) > 1]
    if shared:
        add(review, "Two PlanGrid tasks with one number", f"{refs(shared)}: both are in the report, each with its own "
            "text; renumber one in PlanGrid")
    for f in sorted(os.listdir(build)) if os.path.isdir(build) else []:
        if "-Review-edited-" in f and f.endswith(".xlsx") and not imported(os.path.join(build, f), data):
            add(review, "An edited review sheet was never imported", f"build/{f} holds edits that are not in the report; "
                f"python3 scripts/review_sheet.py import build build/{f} brings them in")
    for a in load(os.path.join(build, "rendered.json"), {}).get("aside", []):
        f = os.path.join(build, a["file"])
        if not a.get("edited") or not os.path.isfile(f) or imported(f, data):
            continue
        if "-Cover-edited-" in a["file"]:
            add(review, "A cover edited in Word was set aside", f"build/{a['file']} holds edits that are not on the cover; "
                "copy them onto it in Word, then delete that file")
        else:
            add(review, "A report edited in Word was set aside", f"build/{a['file']} holds edits that are not in the report; "
                f"python3 scripts/import_reviewed_docx.py build/{a['file']} brings them in")
    # a photo pasted in Word has no way back into the pull; its file stays until somebody placed it
    for r in load(os.path.join(data, "reviewed_docx.json"), {}).get("imported", []):
        waiting = [p for p in r.get("pasted") or [] if os.path.isfile(os.path.join(pipe, p["file"]))]
        if waiting:
            add(review, "Photos pasted in Word", f"{r['file']} had "
                + "; ".join(f"{p['file']} on '{p['item']}'" for p in waiting)
                + ", and the pipeline cannot place them: paste them into this version in Word, then delete the file(s)")

    # --- verification and delivery -------------------------------------------------
    if run and not (run.get("output") or {}).get("verified"):
        add(blocking, "Verification", "the last render did not pass verify_report.py; see build/verify_output.txt")
    if not cfg.get("delivery_folder"):
        add(blocking, "Delivery", "the report is in the session outputs folder, not a project folder. "
            "Connect the project folder in the Claude desktop app", '--deliver "<connected folder name>"')

    # --- paperwork the model still has to write (never shown to the reviewer) ------
    try:
        from package import unfilled_paperwork
        paperwork = [f"{rel}: still contains {marker!r}" for rel, marker in unfilled_paperwork(os.path.dirname(pipe))]
    except Exception:  # a missing packager must not stop the finish list
        paperwork = []

    out_file = cfg.get("output_filename") or "(not rendered)"
    lines = [f"Generated by `scripts/finish_list.py` for `{out_file}`, {len(master)} items. "
             "Re-run after every change; do not edit inside the markers.", ""]
    if blocking:
        lines += [f"**Before it can be issued ({len(blocking)})**", ""]
        lines += [f"- **{e['what']}:** {e['detail']}." + (f" `{e['command']}`" if e["command"] else "") for e in blocking]
        lines.append("")
    if review:
        lines += [f"**Review points ({len(review)})**", ""]
        lines += [f"- **{e['what']}:** {e['detail']}." + (f" `{e['command']}`" if e["command"] else "") for e in review]
        lines.append("")
    if not blocking and not review:
        lines += ["Nothing outstanding: every cover fact is supplied, clips are in, and the draft verified.", ""]
    lines.append("Each command re-renders only what changed, verifies, and (with `--deliver`) delivers "
                 "the next version; the earlier one moves into the new package. Only the answers to the questions asked "
                 "right after the delivery, in the same run, go into that version (`--deliver --fill-in`).")
    block = "\n".join(lines)

    os.makedirs(build, exist_ok=True)
    with open(os.path.join(build, "finish.json"), "w", encoding="utf-8") as f:
        json.dump({"output": out_file, "blocking": blocking, "review": review, "paperwork": paperwork}, f, indent=1)
    if not args.no_docs:
        il = os.path.join(pipe, "ISSUES-LIST.md")
        if os.path.isfile(il):
            with open(il, encoding="utf-8") as f:
                text = f.read()
            with open(il, "w", encoding="utf-8") as f:
                f.write(replace_block(text, block))
    print("## To finish this report\n")
    print(block)
    if paperwork:
        # Field results 2026-10-06: two runs reached package.py with template text left
        # and were refused; listing it after every render gets it written in time.
        print("\nPAPERWORK TO WRITE before the delivery (package.py refuses to deliver until it is done):")
        for p in paperwork:
            print(f"  - {p}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
