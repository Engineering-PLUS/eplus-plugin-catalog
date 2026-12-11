#!/usr/bin/env python3
"""
update_report.py -- surgical edits to a built punch report: change what changed, re-render, deliver.

Run from the workspace's _pipeline/ (the same workspace, or one rebuilt from
the delivered package with init_workspace.sh --from-package in a new session):

    python3 scripts/update_report.py [changes ...] [--deliver [<folder>] [--fill-in]] [--replace]

Changes (any number, in one call):
  --set KEY=VALUE        a cover fact the user supplied. Keys: client_display_name,
                         site_address (lines split on "|"), ep_project_no,
                         cover_subtitle, cover_title, cover_eyebrow, inspector,
                         reviewer (profile only), inspection_date (comma list),
                         issuance_date (YYYY-MM-DD, MM/DD/YYYY or TBD), cover_mode,
                         cover_template (a name in _pipeline/covers/, e.g. stack),
                         visit_sections (by_date | none), footer_text.
                         Source recorded as "user"; client-level facts are also
                         written to client-profile.json for the next report.
  --deleted-pins keep|drop   pins PlanGrid deleted: keep them bannered, or leave them out
  --drop N[,N]           leave these pins out of the report (drafted_items.json "omit")
  --restore N[,N]        put dropped pins back
                         N, here and in --item and --edits, is a PlanGrid number. When two
                         tasks share one it is a uid from items.json, or the review sheet's
                         ref ("7 (2)"); a plain shared number stops and names both tasks
  --item N [--title T] [--description D] [--corrective-action C]
           [--editor-note E] [--photo-mode own_photos|none|followup]
                         reword one item; approved text becomes origin user_reviewed
  --edits FILE.json      many items at once: [{"number": N, "description": "...", ...}];
                         an entry's own "origin"/"confidence" win over user_reviewed;
                         "uid" names one of two tasks with one number, and an empty
                         "removed_photos" brings back photos a reviewer deleted in Word
  --task-report PDF      a Task Report PDF arrived: copy it in, cut the pin clips,
                         re-render (the only step that re-reads a PDF)
  --scope / --title-filter / --created-after / --drop-phrases
                         a scope change: the data steps re-run, then the render. The
                         rules not named keep their last value; "" clears one
  --version X.Y          force the draft version in the file name

Then it re-renders (build master, render, verify, run record, review sheet,
finish list; about a minute) unless --no-render, logs the change in
PROCESS-LOG.md, and with --deliver packages the new version into the project
folder. The version steps up automatically (v0.1 -> v0.2) when the current
file name is already delivered there, so an earlier delivery is never
overwritten. --fill-in is for the answers to the questions asked right after the
run's first delivery: they go into the same version, in place, when the report is
still exactly as this chat delivered it; a copy somebody changed or has open in
Word is left alone and the answers go into the next version. A walk date the user
gives or corrects also changes the date in the file name. --deliver with no folder uses the folder recorded at the first
delivery; a folder is found by name under $HOME/mnt/ ("outputs" for the session
outputs folder). A folder that already holds this report as another chat changed
it stops the delivery: what was approved there is not in this workspace.

Why it exists (0.9.0): supplying a missing piece used to mean a worker rerunning
the stage and a fresh round of reading references; a user who handed over an
EP number and a walker's name waited 8 minutes for a render (field result
2026-09-09). A cover fact, a reworded item or a new Task Report is one command.
"""
import argparse
import datetime as dt
import glob
import importlib.util
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
CFG_KEYS = {"client_display_name", "site_address", "ep_project_no", "cover_subtitle", "cover_title",
            "cover_eyebrow", "inspector", "reviewer", "inspection_date", "issuance_date", "cover_mode",
            "cover_template", "visit_sections", "footer_text"}
PROFILE_KEYS = {"client_display_name", "site_address", "ep_project_no", "inspector", "reviewer", "cover_mode",
                "cover_template"}
COVER_MODES = {"template", "supplied", "blank", "none"}
PHOTO_MODES = {"own_photos", "none", "followup"}
VERSION_RE = re.compile(r"-DRAFT-v(\d+)\.(\d+)", re.I)
REF_RE = re.compile(r"^#?(\d+)(?:\s*\((\d+)\))?$")                # 7, #7, "7 (2)"
REV_START, REV_END = "<!-- revisions:start -->", "<!-- revisions:end -->"


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save(path, obj):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False)


def sanitize_fn():
    spec = importlib.util.spec_from_file_location("build_master", os.path.join(HERE, "build_master.py"))
    bm = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bm)
    return bm.sanitize


def clean(s):
    """Text as build_master.py accepts it from a person: dashes replaced, line breaks kept.

    sanitize() alone decides what becomes of a dash or a blank line, so this text and
    the one the report prints are never cleaned two ways, and build_master.py, which
    refuses approved text it would still change, accepts it.
    """
    global _sanitize
    _sanitize = _sanitize or sanitize_fn()
    return _sanitize(str(s or ""))


_sanitize = None


def quoted(text):
    """The text as one bash word on one line, for a command that is printed and then run as it stands: a
    $, a backtick or a quote stays what it is, and a line break arrives as one."""
    if "\n" not in text:
        return shlex.quote(text)
    return "$'" + text.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n") + "'"


def iso_date(v):
    s = v.strip()
    if s.upper() == "TBD":
        return "TBD"
    m, us = re.match(r"^(\d{4})-(\d{2})-(\d{2})$", s), re.match(r"^(\d{1,2})/(\d{1,2})/(\d{4})$", s)
    try:
        if m or us:
            return dt.date(*(int(x) for x in (m.groups() if m else (us[3], us[1], us[2])))).isoformat()
    except ValueError:
        pass
    sys.exit(f"ERROR: date {v!r} is not a real date written YYYY-MM-DD or MM/DD/YYYY, or TBD")


def pin_days(items, keep_deleted):
    """The days of the pins the report shows: those deleted in PlanGrid only when they are kept, or when
    there are no others."""
    def days(rows):
        return sorted({str(i.get("created_at") or "")[:10] for i in rows if i.get("created_at")})
    return days([i for i in items if keep_deleted or not i.get("deleted_in_plangrid")]) or days(items)


def task_refs(rows):
    """What the review sheet's PlanGrid ref column shows for each master row: "#7", then "#7 (2)"
    for the next task with that number."""
    seen, out = {}, []
    for m in rows:
        ref = str(m.get("plangrid_ref") or "")
        seen[ref] = seen.get(ref, 0) + 1
        out.append(ref if seen[ref] == 1 else f"{ref} ({seen[ref]})")
    return out


class Tasks:
    """Finds the one PlanGrid task a number, a uid or a ref ("7 (2)") names.

    Two tasks can share a number. Until 0.9.19 the number alone was the key, so a
    correction to one landed on the other, under the other's photo, and --drop
    took both out."""

    def __init__(self, pipe, cfg, drafted):
        self.items = load(os.path.join(pipe, "data", "items.json"), [])
        self.by_uid = {str(i["uid"]): i for i in self.items if i.get("uid")}
        self.drafts, self.omit = (drafted["items"], drafted["omit"]) if drafted else ([], [])
        self.keep_deleted = str(cfg.get("deleted_pins") or "").lower() == "keep" \
            or os.environ.get("KEEP_DELETED", "").strip() not in ("", "0")
        master = load(os.path.join(pipe, "build", "master_report_items.json"), [])
        self.place = {m.get("uid"): k for k, m in enumerate(master) if m.get("uid")}
        self.absorbed = []                              # [(task merged into another, the other as the merge names it)]
        for m in (drafted or {}).get("merges") or []:
            end = str(m.get("from")).strip()
            if end in self.by_uid:
                hits = [self.by_uid[end]]
            else:
                hits = self.same_number(int(end.lstrip("#"))) if end.lstrip("#").isdigit() else []
                hits = hits if len(hits) < 2 else [t for t in hits if not self.left_out(t)]      # as build_master.py reads it
            self.absorbed += [(t, m.get("into")) for t in hits if len(hits) == 1]

    def same_number(self, n):
        """The tasks with this number, in the order their refs count them: as the report has them, then the rest."""
        return sorted((i for i in self.items if i["number"] == n),
                      key=lambda i: self.place.get(i.get("uid"), len(self.place)))

    def is_out(self, t):
        return t["number"] in self.omit or t.get("uid") in self.omit

    def left_out(self, t):
        return self.is_out(t) or bool(t.get("deleted_in_plangrid") and not self.keep_deleted)

    def merged_into(self, t):
        return next((str(into) for a, into in self.absorbed if a is t), None)

    def shown(self, n):
        return [t for t in self.same_number(n) if not self.left_out(t) and self.merged_into(t) is None]

    def nth(self, t):
        return next((k for k, x in enumerate(self.same_number(t["number"]), 1) if x is t), 1)

    def ref(self, t):
        k = self.nth(t)
        return f"#{t['number']}" + (f" ({k})" if k > 1 else "")

    def arg(self, t):
        """How to name this task in the next command."""
        n = t["number"]
        return f'"{n} ({self.nth(t)})"' if len(self.same_number(n)) > 1 else str(n)

    def title(self, t):
        d = self.entry(t) or {}
        return d.get("title") or t.get("description") or t.get("title") or "(no note)"

    def entry(self, t):
        """The task's drafted entry: the one with its uid, else the one for its number when no other
        task in the report could own it."""
        mine = next((d for d in self.drafts if t.get("uid") and d.get("uid") == t["uid"]), None)
        if mine is not None:
            return mine
        free = [d for d in self.drafts if int(d["number"]) == t["number"] and d.get("uid") not in self.by_uid]
        rivals = [x for x in self.shown(t["number"]) if x is not t]
        return free[-1] if free and not rivals else None

    def find(self, token, uid=None, option="--item", out=False):
        """The task `token` names. out: the caller wants one that was dropped (--restore)."""
        token = str(token).strip()
        if uid and str(uid) in self.by_uid:
            t = self.by_uid[str(uid)]
            m = REF_RE.match(token)
            if m and int(m.group(1)) != t["number"]:
                sys.exit(f"ERROR: uid {uid} is #{t['number']}, not #{m.group(1)}. Nothing was changed.")
            return t
        m = REF_RE.match(token)
        if not m:
            if token in self.by_uid:
                return self.by_uid[token]
            if re.match(r"^R\d+$", token):
                sys.exit(f"ERROR: {token} is a row a reviewer added in the review sheet. Change or drop it there and import "
                         "the sheet (scripts/review_sheet.py). Nothing was changed.")
            sys.exit(f"ERROR: {token!r} is not a PlanGrid number, a uid in data/items.json or a ref like \"7 (2)\". "
                     "Nothing was changed.")
        n, k = int(m.group(1)), int(m.group(2) or 0)
        hits = self.same_number(n)
        if k:
            if k > max(len(hits), 1):
                sys.exit(f"ERROR: there is no #{n} ({k}); {len(hits)} PlanGrid task(s) have that number. Nothing was changed.")
            return hits[k - 1] if hits else {"number": n}
        if len(hits) > 1:
            hits = ([t for t in hits if self.is_out(t)] if out else self.shown(n)) or hits
        if len(hits) > 1:
            sys.exit(f"ERROR: {len(hits)} PlanGrid tasks have the number {n}. Nothing was changed. Repeat the command "
                     f"with the one you mean:\n" + "\n".join(
                         f"  {self.ref(t)}  {str(self.title(t))[:80]!r}  ->  {option} {self.arg(t)}  (uid {t.get('uid')})" for t in hits))
        return hits[0] if hits else {"number": n}


def tokens(csv):
    return [x.strip() for x in csv.split(",") if x.strip()]


def session_mounts(mnt_glob):
    """The mnt folder(s) to look for connected folders in: this session's own ($HOME/mnt), as in
    locate_inputs.py; /sessions also holds every other session on the machine."""
    home = os.path.join(os.path.expanduser("~"), "mnt")
    if not mnt_glob and os.path.isdir(home):
        return [home]
    return sorted(glob.glob(mnt_glob or "/sessions/*/mnt"))


def resolve_folder(name, mnt_glob):
    if not name:
        return None
    if os.path.isabs(name) and os.path.isdir(name):
        return name
    if os.path.isdir(name):
        return os.path.abspath(name)
    for mnt in session_mounts(mnt_glob):
        cand = os.path.join(mnt, name)
        if os.path.isdir(cand):
            return cand
    return None


def version_of(fname):
    m = VERSION_RE.search(fname)
    return (int(m.group(1)), int(m.group(2))) if m else None


def pins_in(pdf):
    """(the PlanGrid numbers a Task Report PDF has a page for, None), or (None, why) when the file cannot be read."""
    try:
        import pymupdf
        import extract_sheet_clips as clips
        with pymupdf.open(pdf) as doc:
            heads = [c for p in range(clips.first_content_page(doc), doc.page_count)
                     for c in clips.extract_heading_candidates(doc[p], p)]
            return {h[0] for h in clips.select_report_headings(heads)[0]}, None
    except (Exception, SystemExit) as e:
        return None, (f"{os.path.basename(pdf)} cannot be read, so it was not used (damaged or only partly downloaded? The reader "
                      f"says: {e}). Get the file again")


def set_version(fname, ver):
    if VERSION_RE.search(fname):
        return VERSION_RE.sub(f"-DRAFT-v{ver}", fname, count=1)
    return re.sub(r"\.docx$", f"-DRAFT-v{ver}.docx", fname, flags=re.I)


class Once(argparse.Action):
    """Stop when an item option comes twice. argparse would keep the last one, so
    two --item in one call put the first item's words on the second finding."""
    def __call__(self, parser, ns, value, option=None):
        if getattr(ns, self.dest) is not None:
            parser.error(f"{option} is given twice; nothing was changed. One --item per call. For several items in one call use "
                         '--edits FILE.json holding [{"number": 3, "description": "..."}, {"number": 5, "title": "..."}]')
        setattr(ns, self.dest, value)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", action="append", default=[], metavar="KEY=VALUE")
    ap.add_argument("--deleted-pins", choices=["keep", "drop"])
    ap.add_argument("--drop", action="append", default=[], help="may be repeated")
    ap.add_argument("--restore", action="append", default=[], help="may be repeated")
    ap.add_argument("--item", action=Once, help="a PlanGrid number, a uid, or the review sheet's ref (\"7 (2)\"); one item per call")
    ap.add_argument("--title", action=Once)
    ap.add_argument("--description", action=Once)
    ap.add_argument("--corrective-action", action=Once)
    ap.add_argument("--editor-note", action=Once)
    ap.add_argument("--photo-mode", action=Once, choices=sorted(PHOTO_MODES))
    ap.add_argument("--edits", action=Once, help="JSON list of item edits, for several items in one call")
    ap.add_argument("--task-report")
    ap.add_argument("--scope")
    ap.add_argument("--title-filter")
    ap.add_argument("--created-after")
    ap.add_argument("--drop-phrases")
    ap.add_argument("--version")
    ap.add_argument("--deliver", nargs="?", const="", default=None, metavar="FOLDER")
    ap.add_argument("--fill-in", action="store_true",
                    help="with --deliver: the answers to the closing questions go into the version just delivered, "
                         "unless somebody changed or opened it since")
    ap.add_argument("--replace", action="store_true", help="overwrite a delivery of the same name (only when asked)")
    ap.add_argument("--keep-previous", action="store_true",
                    help="leave earlier versions in the folder instead of moving them into the new package")
    ap.add_argument("--no-render", action="store_true")
    ap.add_argument("--pipeline", default=".")
    ap.add_argument("--mnt-glob", default=None, help=argparse.SUPPRESS)
    ap.add_argument("--log", action="append", default=[], help=argparse.SUPPRESS)  # review_sheet.py's own line
    args = ap.parse_args()
    args.drop, args.restore = ",".join(args.drop), ",".join(args.restore)
    if args.fill_in and args.deliver is None:
        ap.error("--fill-in goes with --deliver; nothing was changed")

    t0 = time.time()
    pipe = main.pipe = os.path.abspath(args.pipeline)
    ws = os.path.dirname(pipe)
    cfg_path = os.path.join(pipe, "build", "report.config.json")
    drafted_path = os.path.join(pipe, "data", "drafted_items.json")
    profile_path = os.path.join(ws, "client-profile.json")
    cfg = load(cfg_path, None)
    if cfg is None:
        sys.exit(f"ERROR: {cfg_path} not found. Run from the workspace's _pipeline/ folder; in a new "
                 "session rebuild the workspace first: init_workspace.sh <ws> --from-package <zip>")
    drafted = load(drafted_path, None)
    profile = load(profile_path, {})
    sources = dict(cfg.get("fact_sources") or {})
    changes, data_rerun = list(args.log), False
    walked = cfg.get("inspection_date")

    # --- cover facts ----------------------------------------------------------------
    for kv in args.set:
        if "=" not in kv:
            sys.exit(f"ERROR: --set needs KEY=VALUE, got {kv!r}")
        key, val = kv.split("=", 1)
        key, val = key.strip(), val.strip()
        if key not in CFG_KEYS:
            sys.exit(f"ERROR: unknown key {key!r}; one of {', '.join(sorted(CFG_KEYS))}")
        if key == "site_address":
            value = [ln.strip() for ln in val.split("|") if ln.strip()]
        elif key == "inspection_date":
            ds = [iso_date(x) for x in val.split(",") if x.strip()]
            value = ds if len(ds) > 1 else (ds[0] if ds else "")
        elif key == "issuance_date":
            value = iso_date(val)
        elif key == "cover_mode":
            if val not in COVER_MODES:
                sys.exit(f"ERROR: cover_mode must be one of {sorted(COVER_MODES)}")
            value = val
        elif key == "cover_template":
            value = os.path.splitext(os.path.basename(val))[0].lower()
            if not os.path.isfile(os.path.join(pipe, "covers", value + ".docx")):
                have = sorted(f[:-5] for f in os.listdir(os.path.join(pipe, "covers")) if f.endswith(".docx"))
                sys.exit(f"ERROR: no cover '{value}' in _pipeline/covers/ (have: {', '.join(have)})")
        elif key == "visit_sections":
            if val not in ("by_date", "none"):
                sys.exit("ERROR: visit_sections is by_date or none")
            value = None if val == "none" else val
        else:
            value = val
        if key != "reviewer":
            if value is None:
                cfg.pop(key, None)
            else:
                cfg[key] = value
            sources[key] = "user"
        if key in PROFILE_KEYS:
            if key in ("inspector", "reviewer"):
                old = profile.get(key)
                profile[key] = {"name": value, "title": old.get("title", "") if isinstance(old, dict) else ""}
            else:
                profile[key] = value
        changes.append(f"set {key}={' | '.join(value) if isinstance(value, list) else value}")

    if args.deleted_pins:
        cfg["deleted_pins"] = args.deleted_pins
        sources["deleted_pins"] = "user"
        changes.append(f"deleted pins: {args.deleted_pins}")

    # --- judgment layer -------------------------------------------------------------------
    item_edits = []
    if args.edits:
        batch = load(args.edits, None)
        batch = batch.get("items") if isinstance(batch, dict) else batch     # a drafted_items.json shape
        if not isinstance(batch, list) or not all(isinstance(e, dict) for e in batch):
            sys.exit(f"ERROR: {args.edits} is not a JSON list of item edits, [{{\"number\": N, ...}}]")
        item_edits += batch
    if args.item is not None:
        e = {"number": args.item}
        for f in ("title", "description", "corrective_action", "editor_note", "photo_mode"):
            v = getattr(args, f)
            if v is not None:
                e[f] = v
        if len(e) == 1:
            sys.exit("ERROR: --item needs at least one of --title --description --corrective-action "
                     "--editor-note --photo-mode")
        item_edits.append(e)
    if (item_edits or args.drop or args.restore) and drafted is None:
        sys.exit(f"ERROR: {drafted_path} not found; draft the items first")
    if isinstance(drafted, list):
        drafted = {"items": drafted, "merges": [], "omit": []}
    if drafted is not None:
        drafted.setdefault("omit", [])
        # a number typed as text is still a number; a uid names one task only
        uids = {str(i.get("uid")) for i in load(os.path.join(pipe, "data", "items.json"), [])}
        drafted["omit"] = [int(str(x).strip().lstrip("#")) if str(x) not in uids and str(x).strip().lstrip("#").isdigit()
                           else str(x) for x in drafted["omit"] or []]
    tasks = Tasks(pipe, cfg, drafted)
    if args.deleted_pins and "inspection_date" not in [kv.split("=", 1)[0].strip() for kv in args.set]:
        # the cover and the file name carry the dates of the pins in the report, no others
        keep, by_user = args.deleted_pins == "keep", sources.get("inspection_date") == "user"
        days = pin_days(tasks.items, keep)
        if by_user:                                  # what the user said stays; a pin that comes in adds its day
            said = walked if isinstance(walked, list) else [walked]
            days = sorted({*said, *days}) if keep and walked else []
        if days:
            cfg["inspection_date"] = days if len(days) > 1 else days[0]
    if args.drop:
        gone = []
        for tok in dict.fromkeys(tokens(args.drop)):
            t = tasks.find(tok, option="--drop")
            if tasks.items and t not in tasks.items:
                print(f"WARNING      : #{t['number']} is not a PlanGrid number in this report; nothing dropped for it")
            elif t not in gone:
                gone.append(t)
        refs = [tasks.ref(t) for t in gone]
        for t in gone:
            # the number while it is this task's alone, else the uid: the other one stays in
            key = t["number"] if len(tasks.same_number(t["number"])) < 2 else t["uid"]
            if not tasks.is_out(t):
                drafted["omit"].append(key)
        if gone:
            changes.append(f"drop {', '.join(refs)}")
    if args.restore:
        back = []
        for tok in dict.fromkeys(tokens(args.restore)):
            t = tasks.find(tok, option="--restore", out=True)
            if not tasks.is_out(t):
                print(f"WARNING      : {tasks.ref(t)} was not dropped with --drop; nothing to restore "
                      "(pins deleted in PlanGrid come back with --deleted-pins keep)")
                continue
            back.append(tasks.ref(t))
            if t["number"] in drafted["omit"]:
                # dropped by number, so every task with it is out: the others stay out
                drafted["omit"].remove(t["number"])
                drafted["omit"] += [x["uid"] for x in tasks.same_number(t["number"]) if x is not t and x.get("uid")]
            drafted["omit"][:] = [x for x in drafted["omit"] if x != t.get("uid")]
        if back:
            changes.append(f"restore {', '.join(back)}")
    if item_edits:
        found = []
        for e in item_edits:
            # "item" is accepted for "number" (field result 2026-09-23: a batch file
            # keyed by "item" died on a KeyError)
            key = next((k for k in ("number", "item", "uid") if e.get(k) not in (None, "")), None)
            if key is None:
                sys.exit(f"ERROR: every --edits entry needs \"number\" (the PlanGrid number): {e}")
            found.append((tasks.find(e[key], uid=e.get("uid")), e))
        for t, e in found:
            n, ref, entry = t["number"], tasks.ref(t), tasks.entry(t)
            if entry is None:
                if not (e.get("title") and e.get("description")):
                    sys.exit(f"ERROR: {ref} has no drafted entry; a new entry needs --title and --description")
                entry = {"number": n}
                if len(tasks.same_number(n)) > 1:
                    entry["uid"] = t["uid"]
                    rivals = [x for x in tasks.shown(n) if x is not t]
                    free = [d for d in drafted["items"] if int(d["number"]) == n and not d.get("uid")]
                    if len(rivals) == 1 and len(free) == 1:
                        free[0]["uid"] = rivals[0]["uid"]          # it was the other task's, the only one until now
                drafted["items"].append(entry)
            touched = []
            for f in ("title", "description", "corrective_action"):
                if f in e:
                    entry[f] = clean(e[f])
                    if entry[f] != e[f]:
                        print(f"note         : {ref} {f}: dashes or spacing changed per the house rule")
                    touched.append(f)
            if touched:
                # The fields this edit leaves alone become approved text with it, so they
                # take the form the report already printed; build_master.py refuses
                # approved text it would still have to clean.
                if entry.get("origin") not in ("user_reviewed", "reviewer_final"):
                    for f in ("title", "description", "corrective_action"):
                        if f not in e and entry.get(f):
                            entry[f] = clean(entry[f])
                            if f == "corrective_action":
                                entry[f] = entry[f][:1].upper() + entry[f][1:]
                entry["origin"] = "user_reviewed"
                entry["confidence"] = "reviewer approved"
            # An entry may state its own origin and confidence: wording the model
            # drafted is not reviewer approved (field result 2026-10-29: #87 was sent
            # with "origin": "authored", "confidence": "medium" and came out
            # user_reviewed, protected and exempt from the voice guard).
            for f in ("origin", "confidence"):
                if str(e.get(f) or "").strip():
                    entry[f] = str(e[f]).strip()
                    touched.append(f)
            if "editor_note" in e:
                entry["editor_note"] = e["editor_note"] or None
                touched.append("editor_note")
            if "photo_mode" in e:
                if e["photo_mode"] not in PHOTO_MODES:
                    sys.exit(f"ERROR: photo_mode must be one of {sorted(PHOTO_MODES)}")
                entry["photo_mode"] = e["photo_mode"]
                touched.append("photo_mode")
            if "precedent_note" in e:
                entry["precedent_note"] = e["precedent_note"] or None
                touched.append("precedent_note")
            if "removed_photos" in e:
                entry["removed_photos"] = list(e["removed_photos"] or [])
                touched.append("removed_photos")
            changes.append(f"{ref}: {', '.join(touched)}")
            if tasks.is_out(t):
                print(f"WARNING      : {ref} is dropped from the report, so this edit does not show; "
                      f"--restore {tasks.arg(t)} brings it back")
            elif tasks.merged_into(t) is not None and touched != ["removed_photos"]:       # a photo taken out of it stays out there
                print(f"WARNING      : {ref} is merged into {tasks.merged_into(t)}, so this edit does not show; its photos are "
                      f"there. Reword that item instead (--item {tasks.merged_into(t)})")

    # --- a Task Report PDF arrived --------------------------------------------------------------
    env = dict(os.environ, PYTHONUTF8="1")
    if args.task_report:
        src = args.task_report
        if not os.path.isfile(src):
            sys.exit(f"ERROR: {src} not found")
        unreadable = pins_in(src)[1]
        if not unreadable:
            dst = os.path.join(ws, os.path.basename(src))
            if os.path.abspath(src) != os.path.abspath(dst):
                shutil.copy2(src, dst)
            env["TASK_REPORT"] = dst
            changes.append(f"task report {os.path.basename(dst)}")
        else:
            if not changes and all(v is None for v in (args.scope, args.title_filter, args.created_after, args.drop_phrases)):
                sys.exit(f"ERROR: {unreadable}. Nothing was changed.")
            print(f"WARNING      : {unreadable}. The other changes of this call go on without it")
            args.task_report = None

    # --- scope change: the data steps re-run ---------------------------------------------------------
    for opt, var in (("scope", "SCOPE"), ("title_filter", "TITLE"), ("created_after", "CREATED_AFTER"),
                     ("drop_phrases", "DROP_PHRASES")):
        v = getattr(args, opt)
        if v is not None:
            env[var] = v
            data_rerun = True
            changes.append(f"{var}={v}" if v else f"{var} cleared")
    if data_rerun:
        # The other rules of the last data pass still hold. Each shell call starts
        # with an empty environment, so without this a new drop phrase quietly
        # brought back every pin an earlier --title-filter had left out.
        from run_record import scope_rules
        rec = load(os.path.join(pipe, "build", "run.json"), {})
        kept = scope_rules(load(os.path.join(pipe, "data", "triage.json"), {})) or rec.get("scope_rules") or {}
        for opt, var in (("--scope", "SCOPE"), ("--title-filter", "TITLE"), ("--created-after", "CREATED_AFTER"),
                         ("--drop-phrases", "DROP_PHRASES")):
            if kept.get(var) and var not in env:
                env[var] = kept[var]
                print(f"scope kept   : {var}={kept[var]}  ({opt} \"\" clears it)")
        pull = (rec.get("inputs") or {}).get("pull")
        if pull and "PULL" not in env and os.path.isfile(os.path.join(pipe, pull, "tasks.json")):
            env["PULL"] = pull

    # --- where it goes, and under which name ------------------------------------------------------
    from package import base_of, deliveries, folder_name, foreign, last_name, made_elsewhere, packages, untouched, versions_here, with_walk
    dest, was = None, str(cfg.get("output_filename") or "")
    out = was
    if cfg.get("walk_in_name") and cfg.get("inspection_date") != walked:
        out = with_walk(out, cfg.get("inspection_date"))
    if args.deliver is not None:
        name = args.deliver or cfg.get("delivery_folder") or ""
        if name == "outputs" or (not name and not cfg.get("delivery_folder")):
            dest = resolve_folder("outputs", args.mnt_glob)
        else:
            dest = resolve_folder(name, args.mnt_glob)
        if not dest:
            conn = [os.path.basename(p) for m in session_mounts(args.mnt_glob) for p in glob.glob(os.path.join(m, "*"))
                    if os.path.isdir(p) and not os.path.basename(p).startswith(".")]
            sys.exit(f"ERROR: folder {name!r} is not connected to this session. Connected: "
                     f"{', '.join(conn) or 'none'}. If it lies inside one of those, give its full path: --deliver \"<path>\". Else ask the user to connect it in the Claude desktop app, then --deliver <name>.")
        if args.no_render:
            sys.exit("ERROR: --deliver needs the render: with --no-render the folder would get the report as it was before "
                     "this call. Nothing was changed. Drop --no-render, or run scripts/package.py to deliver what is in build/.")
        if args.fill_in and not (args.version or args.replace or args.keep_previous):
            # into the version just delivered, whatever the report is called by now
            last = last_name(ws) or os.path.splitext(was)[0]
            why, half = untouched(dest, last, ws, cfg), None
            if why and not any(os.path.exists(os.path.join(dest, last + t)) for t in (".docx", "-Cover.docx")):
                # the last try gave it a new name and was cut off while copying: the version it was for still stands
                for d in reversed(deliveries(ws)):
                    n = d.get("name") if not d.get("left") else None
                    if n and n != last and version_of(n) == version_of(last) and untouched(dest, n, ws, cfg) is None:
                        half, last, why = last, n, None
                        break
            if not why:
                filled = set_version(out, "{}.{}".format(*version_of(last)))
                stem = os.path.splitext(filled)[0]
                # a date can give it a name another report has: then it is a version of its own
                taken = any(os.path.exists(os.path.join(dest, stem + t)) for t in (".zip", ".docx", "-Cover.docx")) \
                    or any(foreign(z, ws) for z, b, _ in packages(dest, base_of(stem)) if b.lower() == base_of(stem).lower())
                taken = taken and stem != half
                if stem == last or not taken or not untouched(dest, stem, ws, cfg):
                    args.replace, out = True, filled
            elif os.path.isfile(os.path.join(dest, last + ".zip")):
                print(f"note         : {why}, so the answers go into the next version. What was delivered is not overwritten; "
                      "a copy goes into the new package under previous-versions/")
    if args.version:
        out = set_version(out, args.version.strip().lstrip("vV"))
    elif dest and not args.replace:
        have, mine = versions_here(dest, out, ws), version_of(out) or (0, 1)
        hi = max([*have, mine])
        if os.path.exists(os.path.join(dest, out)) or (have and hi in have):
            out = set_version(out, f"{hi[0]}.{hi[1] + 1}")
    elif out != was and not dest and not last_name(ws):
        # a date given before the first delivery: that walk's own versions count, not those of the old name
        folder = resolve_folder(cfg.get("delivery_folder"), args.mnt_glob)
        have = versions_here(folder, out, ws) if folder else None
        if have:
            out = set_version(out, "{}.{}".format(max(have)[0], max(have)[1] + 1))
    if dest:
        elsewhere = None if args.keep_previous else made_elsewhere(dest, os.path.splitext(out)[0], ws)
        if elsewhere:
            sys.exit(f"ERROR: nothing was changed or delivered: {elsewhere}")
        if folder_name(dest):
            cfg["delivery_folder"] = folder_name(dest)
            # A Task Report PDF waiting in the project folder is used in the same
            # call, so the delivery carries the pin clips. Field result 2026-09-23:
            # the folder connected after the build held one; the run delivered v0.1
            # without clips, then v0.2 with them, one minute apart.
            # Only when not one clip was cut yet, and only a PDF that has a page for one
            # of this report's pins: an earlier walk's export used to be taken too, and
            # then counted as "the report has its clips", so the right one never was.
            if not args.task_report and cfg.get("sheet_clips") is not False \
                    and not load(os.path.join(pipe, "build", "sheet_clip_dims_jpg.json"), {}):
                have = ((load(os.path.join(pipe, "build", "run.json"), {}).get("inputs") or {}).get("task_report")) or ""
                have = os.path.join(ws, os.path.basename(have)) if have else ""
                cands = sorted((os.path.join(dest, f) for f in os.listdir(dest)
                                if f.lower().endswith(".pdf") and "task report" in f.lower().replace("_", " ")),
                               key=os.path.getmtime, reverse=True)
                wanted = {t["number"] for t in tasks.items if t in tasks.shown(t["number"])}
                for src in cands:
                    dst = os.path.join(ws, os.path.basename(src))
                    if dst == have and os.path.isfile(dst) and os.path.getsize(dst) == os.path.getsize(src):
                        continue                                   # the one this report was built with
                    pins, unreadable = pins_in(src)
                    if unreadable:
                        print(f"WARNING      : {unreadable}")
                        continue
                    if not pins & wanted:
                        print(f"task report  : {os.path.basename(src)} in {cfg['delivery_folder']} has no page for any pin "
                              "of this report (another walk's export?); not used")
                        continue
                    shutil.copy2(src, dst)
                    env["TASK_REPORT"] = dst
                    args.task_report = src
                    changes.append(f"task report {os.path.basename(src)} (found in {cfg['delivery_folder']})")
                    break
    cfg["output_filename"] = out
    if out != was:
        changes.append(f"version {was} -> {out}")
    if not changes and args.deliver is None and not args.no_render:
        print("nothing to change; re-rendering as it stands")
    cfg["fact_sources"] = sources
    from review_sheet import default_out, follow_name
    sheet = default_out(os.path.join(pipe, "build"))
    save(cfg_path, cfg)
    follow_name(os.path.join(pipe, "build"), sheet)
    if drafted is not None:
        save(drafted_path, drafted)
    if profile:
        save(profile_path, profile)
    for c in changes:
        print(f"change       : {c}")

    # --- re-render ----------------------------------------------------------------------------------
    if args.task_report:
        r = subprocess.run([sys.executable, "scripts/extract_sheet_clips.py", env["TASK_REPORT"], "build/sheet_clips_jpg",
                            "--items-from", "data/items.json", "--dims-out", "build/sheet_clip_dims_jpg.json"],
                           cwd=pipe, env=env, capture_output=True, text=True)
        print((r.stdout + r.stderr).strip()[-1200:])
        if r.returncode != 0:
            sys.exit(f"ERROR: cutting the drawings from {os.path.basename(env['TASK_REPORT'])} stopped (see above), so the report was "
                     "not re-rendered. The changes are saved: run the command again without --task-report to render them.")
    if not args.no_render:
        if not data_rerun:
            env["RENDER_ONLY"] = "1"
        # PIPELINE_BASH: the smoke test on a Windows dev box points this at Git Bash
        # (a bare "bash" from Windows python resolves to WSL); the sandbox needs nothing.
        bash = os.environ.get("PIPELINE_BASH") or "bash"
        r = subprocess.run([bash, "scripts/run_pipeline.sh"], cwd=pipe, env=env, capture_output=True, text=True,
                           encoding="utf-8", errors="replace")
        log = r.stdout + r.stderr
        with open(os.path.join(pipe, "build", "update_render.log"), "w", encoding="utf-8") as f:
            f.write(log)
        if r.returncode != 0:
            print(log[-3000:])
            sys.exit(f"ERROR: the re-render failed (exit {r.returncode}); full log in build/update_render.log. "
                     "The changes above are saved in the config and drafts, but there is no finished report with "
                     "them yet, and nothing was delivered. Fix what the log names and run again.")
        for ln in log.splitlines():
            if ln.startswith("WARNING"):
                print(ln)
        fails = [ln.strip() for ln in log.splitlines() if "[FAIL]" in ln]
        verdict = "all checks passed" if "all checks passed" in log else "see build/verify_output.txt"
        main.rendered = True
        print(f"render       : {cfg['output_filename']}  (verify: {verdict}{'; ' + '; '.join(fails) if fails else ''})")

    # --- revision log -------------------------------------------------------------------------------------
    plog = os.path.join(pipe, "PROCESS-LOG.md")
    if changes and os.path.isfile(plog):
        with open(plog, encoding="utf-8") as f:
            text = f.read()
        stamp = dt.datetime.now().strftime("%Y-%m-%d %H:%M")
        line = f"- {stamp}, `{cfg['output_filename']}`: " + "; ".join(changes)
        if REV_START in text and REV_END in text:
            pre, rest = text.split(REV_START, 1)
            body, post = rest.split(REV_END, 1)
            body = body.strip("\n")
            text = f"{pre}{REV_START}\n{(body + chr(10)) if body else ''}{line}\n{REV_END}{post}"
        else:
            text = text.rstrip("\n") + (f"\n\n## Revisions (update_report.py)\n\n"
                                        f"{REV_START}\n{line}\n{REV_END}\n")
        with open(plog, "w", encoding="utf-8") as f:
            f.write(text)

    # --- deliver --------------------------------------------------------------------------------------------
    if dest:
        cmd = [sys.executable, "scripts/package.py", ws, dest] + (["--replace"] if args.replace else []) \
            + (["--keep-previous"] if args.keep_previous else [])
        bases = {base_of(x).lower() for x in (was, out)}
        if args.fill_in and any(f.lower().endswith("-review.xlsx") and (base_of(f).lower() in bases or f.lower()[:-12] in bases)
                                for f in os.listdir(dest)):
            cmd.append("--review-sheet")             # it was asked for beside the report, and stays there
        r = subprocess.run(cmd, cwd=pipe, env=env, capture_output=True, text=True)
        print((r.stdout + r.stderr).strip())
        if r.returncode != 0:
            sys.exit("ERROR: delivery failed; the render in build/ is current, fix the message above and "
                     "run with --deliver again" + (" --fill-in. If the report is open in Word and the user wants to keep it open, "
                                                   "leave out --fill-in: the answers then go into the next version" if args.fill_in else ""))
    fin = load(os.path.join(pipe, "build", "finish.json"), {})
    if fin:
        print(f"finish list  : {len(fin.get('blocking', []))} item(s) block issuing, "
              f"{len(fin.get('review', []))} review point(s); python3 scripts/finish_list.py --no-docs prints them")
    print(f"done in {time.time() - t0:.0f} s")
    return 0


main.pipe, main.rendered = os.getcwd(), False

if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit as e:
        # A call that stopped leaves the report without what it was asked to change: package.py must not
        # deliver that report when it is the next command.
        record = os.path.join(main.pipe, "build", "rendered.json")
        if e.code and not main.rendered and os.path.isfile(record):
            save(record, {**load(record, {}), "inputs": ""})
        raise
