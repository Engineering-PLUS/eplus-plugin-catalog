#!/usr/bin/env python3
"""
prefill_config.py -- fill report.config.json from sources on record, with no questions.

Run from the workspace's _pipeline/ after the data steps (data/items.json exists):

    python3 scripts/prefill_config.py --project-name "<PlanGrid project name>" \
        [--project-folder <path>] [--building "<cover subtitle>"] [--version 0.1]

The report is built first and finished later (0.9.0), so nothing here waits on
the user. Every cover and scope fact comes from exactly one of these, and the
source is written to report.config.json "fact_sources" so a reviewer can see
where each value came from:

  profile    client-profile.json, the client-level facts of earlier reports:
             the project folder's own copy, else the one inside the newest
             package delivered there (copied to the workspace root)
  plangrid   the PlanGrid project name, the pin dates, the pin authors
  plangrid project  PlanGrid's project record, which the connector puts in
             the tasks packet (../plangrid_mcp/tasks.json coverage.project):
             the site address, and the project code as the EP number when
             it is one (4 to 6 digits)
  project name  the EPLUS naming convention "<CLIENT> - <BUILDING> - <EP no>"
             (STACK - POR03C - 27073): client, building and EP number, when
             the profile does not already state them
  task report   the Task Report PDF's header (scripts/task_report_to_pull.py
             writes it to ../plangrid_mcp/project.json): the site address, and
             the project name when --project-name is not given

Field result 2026-10-22: a run asked the user for the client, the building
and the EP number, all three printed in the Task Report header as the project
name, and set the address only because the model noticed it by hand.
  default    the house default (issuance date TBD, cover template,
             deleted pins dropped)
  user       set later by update_report.py from the user's answer
  missing    nobody has supplied it; the cover shows [MISSING: ...] and
             finish_list.py names the command that fills it

Never from memory: a memory note is private to one seat, invisible to the next
engineer and goes stale quietly (field result 2026-09-23: a run filled the
client, address, EP number and inspector from a memory note and labelled them
"the earlier report record"). A value already set by the user is never
overwritten; --force refills the rest.

The file name is <Project>-Punch-Report-<walk date>-DRAFT-v<N.N>.docx: the date of the
walk, "<first>-to-<last>" for several, left out when no record states one. So two
walks in one project folder have two names, each with its own versions. The version
is the next one for this report in --project-folder (under this name, or under the
name without a date that 0.9.19 and earlier gave it), else 0.1; --version forces one.
"""
import argparse
import collections
import json
import os
import re
import sys
import time
import zipfile

IDENTITY = ("cover_title", "cover_subtitle", "client_display_name", "site_address",
            "ep_project_no", "inspector", "inspection_date", "issuance_date")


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
    if isinstance(v, dict):
        return all(missing(x) for x in v.values())
    return False


def slug(s):
    s = re.sub(r"[^A-Za-z0-9]+", "-", s or "").strip("-")
    return s or "Project"


def split_project_name(name):
    """STACK - POR03C - 27073 -> ("STACK", "POR03C", "27073"); a name that does not
    follow the convention gives empty parts, never a guess."""
    parts = [x.strip() for x in re.split(r"\s+-\s+", name or "") if x.strip()]
    if len(parts) == 3 and re.fullmatch(r"\d{4,6}", parts[2]):
        return parts[0], parts[1], parts[2]
    if len(parts) == 2 and re.fullmatch(r"\d{4,6}", parts[1]):
        return parts[0], "", parts[1]
    return "", "", ""


def profile_from_package(folder, project_name=""):
    """client-profile.json from the newest *-Punch-Report-*.zip in folder, or {}.
    A package of this project first: a folder can hold another client's report too. Newest is the one
    delivered last, whichever walk it is: that is where a fact was last corrected."""
    from package import DELIVERIES

    def delivered(path):
        try:
            with zipfile.ZipFile(path) as z:         # the date inside survives a copied or synced folder
                return time.mktime((*z.getinfo(DELIVERIES).date_time, 0, 0, -1))
        except (KeyError, OSError, ValueError, OverflowError, zipfile.BadZipFile):
            return os.path.getmtime(path)
    best = None
    for f in os.listdir(folder):
        m = re.search(r"-DRAFT-v(\d+)\.(\d+)(?:-\d+)?\.zip$", f, re.I)
        if m:
            p = os.path.join(folder, f)
            same = bool(project_name) and f.lower().startswith(slug(project_name).lower() + "-punch-report-")
            key = (same, delivered(p), int(m.group(1)), int(m.group(2)))
            if best is None or key > best[0]:
                best = (key, p)
    if not best:
        return {}
    try:
        with zipfile.ZipFile(best[1]) as z:
            return json.loads(z.read("client-profile.json").decode("utf-8"))
    except (KeyError, OSError, ValueError, zipfile.BadZipFile):
        return {}


def name_from_email(email):
    """leo.manning@eplusadvisors.com -> Leo Manning (a guess the finish list asks to confirm).
    Mc names keep their second capital: jim.mcglynn -> Jim McGlynn (field result
    2026-10-29 printed "Jim Mcglynn"). Mac is left alone; Mack and Macy are names too."""
    local = (email or "").split("@")[0]
    parts = [p for p in re.split(r"[._\-]+", local) if p and not p.isdigit()]

    def cap(p):
        p = p.capitalize()
        return "Mc" + p[2:].capitalize() if p.startswith("Mc") and len(p) > 2 else p
    return " ".join(cap(p) for p in parts) if len(parts) >= 2 else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--project-name", default="",
                    help="the PlanGrid project name (list_projects / the pull); default: the Task Report header")
    ap.add_argument("--building", default="", help="the cover subtitle, only if a source on record states it")
    ap.add_argument("--version", default=None, help="force the draft version in the file name; default: the next one for this report in --project-folder")
    ap.add_argument("--project-folder", default="", help="connected project folder (reads its client-profile.json)")
    ap.add_argument("--pipeline", default=".")
    ap.add_argument("--force", action="store_true", help="refill fields not set by the user")
    args = ap.parse_args()

    pipe = os.path.abspath(args.pipeline)
    ws = os.path.dirname(pipe)
    cfg_path = os.path.join(pipe, "build", "report.config.json")
    cfg = load(cfg_path, None)
    if cfg is None:
        sys.exit(f"ERROR: {cfg_path} not found; run init_workspace.sh first")
    items = load(os.path.join(pipe, "data", "items.json"), None)
    if items is None:
        sys.exit("ERROR: data/items.json not found; run the data steps (run_pipeline.sh) first")

    header = load(os.path.join(ws, "plangrid_mcp", "project.json"), {}) or {}
    # The connector's get_tasks / pull_tasks packet carries PlanGrid's own project
    # record in coverage.project (2026-10-29): the address and the project code.
    packet = load(os.path.join(ws, "plangrid_mcp", "tasks.json"), {})      # a bare list of tasks has no record
    pg = ((packet.get("coverage") or {}) if isinstance(packet, dict) else {}).get("project") or {}
    project_name = (args.project_name.strip() or str(pg.get("name") or "").strip()
                    or str(header.get("name") or "").strip())
    pn_client, pn_building, pn_ep = split_project_name(project_name)

    # The project folder's profile is the client-level record; bring it in once.
    # Since 2026-10-23 it travels inside the package rather than loose in the folder.
    ws_profile = os.path.join(ws, "client-profile.json")
    if args.project_folder and not load(ws_profile, {}).get("_from_project_folder"):
        src = os.path.join(args.project_folder, "client-profile.json")
        prof = load(src, None) if os.path.isfile(src) else None
        if prof is None and os.path.isdir(args.project_folder):
            prof = profile_from_package(args.project_folder, project_name) or None
        if prof:
            prof["_from_project_folder"] = True
            json.dump(prof, open(ws_profile, "w", encoding="utf-8"), indent=1)
    profile = load(ws_profile, {})
    sources = dict(cfg.get("fact_sources") or {})
    filled = set()      # keys a source has answered in this run: the first source wins, with --force too

    def settable(key):
        return sources.get(key) != "user" and key not in filled and (args.force or missing(cfg.get(key)))

    def put(key, value, source):
        if not settable(key):
            return
        if not missing(value):
            cfg[key] = value
            sources[key] = source
            filled.add(key)
        elif missing(cfg.get(key)):
            cfg[key] = [] if key == "site_address" else ""
            sources[key] = "missing"

    # PlanGrid facts
    put("cover_title", project_name, "plangrid")
    from update_report import pin_days
    pin_dates = pin_days(items, str(cfg.get("deleted_pins") or "").lower() == "keep")
    put("inspection_date", (pin_dates if len(pin_dates) > 1 else (pin_dates[0] if pin_dates else "")), "plangrid")

    # Client-level facts: the profile first, then the project name and the
    # Task Report header for whatever the profile does not state
    put("client_display_name", profile.get("client_display_name", ""), "profile")
    put("client_display_name", pn_client, "plangrid project name")
    put("site_address", profile.get("site_address") or [], "profile")
    put("site_address", [str(x).strip() for x in pg.get("address") or [] if str(x).strip()], "plangrid project")
    put("site_address", [str(header["address"]).strip()] if header.get("address") else [], "task report header")
    put("ep_project_no", profile.get("ep_project_no", ""), "profile")
    put("ep_project_no", pn_ep, "plangrid project name")
    code = str(pg.get("custom_id") or "").strip()
    put("ep_project_no", code if re.fullmatch(r"\d{4,6}", code) else "", "plangrid project code")
    put("cover_subtitle", args.building.strip(), "plangrid")
    put("cover_subtitle", pn_building, "plangrid project name")
    if profile.get("cover_template"):
        put("cover_template", profile["cover_template"], "profile")
    insp = profile.get("inspector") or {}
    insp_name = insp.get("name") if isinstance(insp, dict) else str(insp)
    if not missing(insp_name):
        put("inspector", insp_name, "profile")
    else:
        # The pin author is who walked it far more often than not; a guess, so
        # its source says so and the finish list asks for confirmation.
        authors = collections.Counter(i.get("created_by") for i in items if i.get("created_by"))
        guess = name_from_email(authors.most_common(1)[0][0]) if authors else None
        put("inspector", guess or "", "plangrid (pin author, confirm)")

    # House defaults
    put("issuance_date", "TBD", "default")
    # The profile's cover_mode wins over the template's "template": a reviewer who
    # makes their own cover said so once for the project, and the next visit keeps it.
    if sources.get("cover_mode") != "user" and not missing(profile.get("cover_mode")):
        cfg["cover_mode"] = profile["cover_mode"]
        sources["cover_mode"] = "profile"
    elif settable("cover_mode") and missing(cfg.get("cover_mode")):
        cfg["cover_mode"] = "template"
        sources["cover_mode"] = "default"
    if missing(cfg.get("deleted_pins")):
        cfg["deleted_pins"] = "drop"
        sources["deleted_pins"] = "default"

    # File name: <Project>-Punch-Report-<walk date>-DRAFT-v<version>.docx; the version
    # comes from the project folder's own deliveries, never memory. Until 0.9.19 the name
    # had no date, and two walks in one folder differed only in their version.
    from package import base_of, folder_name, last_name, versions_here, with_walk
    out = str(cfg.get("output_filename") or "")
    fresh = missing(out)
    if fresh or args.version or args.force:
        stem = slug(project_name or cfg.get("cover_title") or "")
        # "v0.1" and "0.1" both mean 0.1 (field result 2026-09-23: locate_inputs.py
        # prints "v0.1", and passing that on made "...-DRAFT-vv0.1.docx")
        ver = (args.version or "").strip().lstrip("vV") or (
            re.search(r"-DRAFT-v(\d+\.\d+)", out).group(1) if re.search(r"-DRAFT-v(\d+\.\d+)", out) else "0.1")
        cfg["output_filename"] = f"{stem}-Punch-Report-DRAFT-v{ver}.docx"
        cfg["walk_in_name"] = True
    if cfg.get("walk_in_name"):
        cfg["output_filename"] = with_walk(cfg["output_filename"], cfg.get("inspection_date"))
    moved = not fresh and base_of(cfg["output_filename"]) != base_of(out)
    if (fresh or moved and not last_name(ws)) and not args.version and os.path.isdir(args.project_folder or ""):
        have = versions_here(args.project_folder, cfg["output_filename"], ws)
        if have:
            a, b = max(have)
            cfg["output_filename"] = re.sub(r"-DRAFT-v\d+\.\d+", f"-DRAFT-v{a}.{b + 1}", cfg["output_filename"])
    if args.project_folder:
        cfg["delivery_folder"] = folder_name(args.project_folder) or os.path.basename(os.path.normpath(args.project_folder))

    cfg["fact_sources"] = sources
    sheet = os.path.join(pipe, "build", base_of(out) + "-Review.xlsx")
    with open(cfg_path, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)
    if os.path.isfile(sheet):
        from review_sheet import follow_name
        follow_name(os.path.join(pipe, "build"), sheet)

    print(f"config       : {os.path.relpath(cfg_path, pipe)}  ->  {cfg['output_filename']}")
    for key in IDENTITY + ("cover_mode", "deleted_pins"):
        val = cfg.get(key)
        shown = " | ".join(val) if isinstance(val, list) else (val if not missing(val) else "[MISSING]")
        print(f"  {key:<20}: {shown}   ({sources.get(key, 'template')})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
