#!/usr/bin/env bash
#
# smoke_test.sh -- prove every documented command actually exists and parses.
#
# This exists because the previous generation of this pipeline documented three
# features its shipped code did not have: a TOC dot-leader alignment that was
# really padded dots, an "--items-from" interface on a script that accepted no
# arguments at all, and a review_sheet.py that was simply absent. All three
# would have been caught here in under a second.
#
# Run from the skill's scripts/ directory, or from a project's _pipeline dir:
#     bash scripts/smoke_test.sh
#
set -u
cd "$(dirname "$0")"

# Force UTF-8 for every Python step. Without this, Windows Python reads the
# model-written UTF-8 JSON as the ANSI code page: an em dash becomes mojibake
# that the dash check no longer catches, and it renders into the report.
export PYTHONUTF8=1

# The pipeline normally runs on the Linux side, where the interpreter is
# python3; a Windows host usually only has `python`. Resolve rather than assume,
# so a wrong interpreter name cannot masquerade as a missing dependency.
# Probe by RUNNING the candidate, not with `command -v`: on Windows, a
# Microsoft Store alias stub named python3 sits on PATH and fails when invoked,
# so an existence check picks an interpreter that cannot run anything.
PY=""
for cand in python3 python; do
    if "$cand" -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then
    echo "ERROR: no working python interpreter on PATH (tried python3, then python)." >&2
    exit 1
fi

fail=0
ok()   { printf '  [PASS] %s\n' "$1"; }
bad()  { printf '  [FAIL] %s\n' "$1"; fail=$((fail+1)); }

# The bash running this test, in a form the host python can exec (on a Windows
# dev box a bare "bash" from python resolves to WSL's). Used by the checks that
# run shell scripts from python.
export SMOKE_BASH="$(cygpath -w "$BASH" 2>/dev/null || echo "$BASH")"

echo "smoke test: $(pwd)"
echo

# Every python entry point must answer --help without importing its heavy deps
# failing the run. A missing dep is reported separately from a broken interface.
for s in consolidate.py normalize_photos.py extract_sheet_clips.py \
         build_master.py review_sheet.py verify_report.py read_comments.py \
         package.py fix_bookmark_ids.py render_preview.py \
         import_reviewed_docx.py fetch_photos.py adapt_mcp_pull.py \
         extract_pdf_photos.py export_pdf.py run_record.py staple_pdf.py heic_to_jpg.py \
         locate_inputs.py prefill_config.py finish_list.py update_report.py          task_report_filter.py; do
    if [ ! -f "$s" ]; then bad "$s is missing"; continue; fi
    out=$("$PY" "$s" --help 2>&1)
    case "$?:$out" in
        0:*)                   ok "$s --help" ;;
        *:*ModuleNotFoundError*) bad "$s: missing dependency -> $(printf '%s' "$out" | tail -1)" ;;
        *)                     bad "$s --help exited nonzero -> $(printf '%s' "$out" | tail -1)" ;;
    esac
done

# The renderer has no --help; require it to parse and to refuse a missing build.
if [ ! -f gen_report.js ]; then
    bad "gen_report.js is missing"
elif node --check gen_report.js >/dev/null 2>&1; then
    ok "gen_report.js parses"
else
    bad "gen_report.js has a syntax error"
fi

[ -f run_pipeline.sh ] && bash -n run_pipeline.sh 2>/dev/null \
    && ok "run_pipeline.sh parses" || bad "run_pipeline.sh missing or unparseable"
[ -f install_deps.sh ] && bash -n install_deps.sh 2>/dev/null \
    && ok "install_deps.sh parses" || bad "install_deps.sh missing or unparseable"
[ -f init_workspace.sh ] && bash -n init_workspace.sh 2>/dev/null \
    && ok "init_workspace.sh parses" || bad "init_workspace.sh missing or unparseable"
[ -f requirements.txt ] && ok "requirements.txt present" || bad "requirements.txt missing"

# init_workspace.sh lays the workspace out the one way the pipeline reads it.
# Only testable from a skill checkout (the template sits beside scripts/).
if [ -d ../template/_pipeline ]; then
"$PY" - <<'PYCHECK' 2>&1 && ok "init_workspace.sh: stamps template at the root, refreshes scripts, keeps edits, checks layout" \
    || bad "init_workspace.sh behavioural check failed"
import os, subprocess, sys, tempfile, zipfile
bash = os.environ.get("SMOKE_BASH") or "bash"
d = tempfile.mkdtemp(); ws = os.path.join(d, "ws")
r = subprocess.run([bash, "init_workspace.sh", ws], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
for p in ("_pipeline/CLAUDE.md", "_pipeline/build/report.config.json", "_pipeline/build/assets/logos/ep_logo.jpg",
          "_pipeline/scripts/run_pipeline.sh", "_pipeline/scripts/init_workspace.sh", "client-profile.json", "README.md",
          "_pipeline/build/_scratch", "_pipeline/data"):
    assert os.path.exists(os.path.join(ws, p)), f"missing {p}"
assert not os.path.exists(os.path.join(ws, "_pipeline", "template")), "template nested under _pipeline"
assert not os.path.exists(os.path.join(ws, "_pipeline", "scripts", "node_modules")), "node_modules copied"
assert os.access(os.path.join(ws, "_pipeline", "scripts", "build_master.py"), os.W_OK)
# a second run keeps the filled-in files and refreshes the scripts
claude = os.path.join(ws, "_pipeline", "CLAUDE.md")
open(claude, "a", encoding="utf-8").write("\nFILLED IN\n")
script = os.path.join(ws, "_pipeline", "scripts", "run_pipeline.sh")
open(script, "w").write("broken")
r = subprocess.run([bash, "init_workspace.sh", ws], capture_output=True, text=True)
assert r.returncode == 0 and "existing workspace" in r.stdout, r.stdout + r.stderr
assert "FILLED IN" in open(claude, encoding="utf-8").read()
assert open(script).read() != "broken", "scripts not refreshed from the plugin"
# re-run from a package: data comes from the zip, scripts from the plugin
pkg = os.path.join(d, "pkg.zip")
with zipfile.ZipFile(pkg, "w") as z:
    z.writestr("_pipeline/CLAUDE.md", "FROM PACKAGE")
    z.writestr("_pipeline/data/drafted_items.json", "[]")
    z.writestr("_pipeline/scripts/run_pipeline.sh", "stale")
    z.writestr("_pipeline/build/report.config.json", "{}")
ws2 = os.path.join(d, "ws2")
r = subprocess.run([bash, "init_workspace.sh", ws2, "--from-package", pkg], capture_output=True, text=True)
assert r.returncode != 0, "a package with no assets must fail the layout check\n" + r.stdout
assert open(os.path.join(ws2, "_pipeline", "CLAUDE.md"), encoding="utf-8").read() == "FROM PACKAGE"
assert open(os.path.join(ws2, "_pipeline", "scripts", "run_pipeline.sh")).read() != "stale"
# from a workspace copy there is nothing to stamp from: refuse, do not guess
r = subprocess.run([bash, os.path.join(ws, "_pipeline", "scripts", "init_workspace.sh"), os.path.join(d, "ws3")],
                   capture_output=True, text=True)
assert r.returncode != 0 and "PLUGIN" in r.stdout + r.stderr, r.stdout + r.stderr
PYCHECK
fi

# Behavioural checks on the pure-stdlib helpers, so a regression in the merge or
# protection logic is caught here and not on a live report.
"$PY" - <<'PYCHECK' 2>&1 && ok "build_master.py: merges block, origin protection, photo_mode, pin date, deleted_pins decision, omit, voice guard" \
    || bad "build_master.py behavioural check failed"
import json, os, subprocess, sys, tempfile
d = tempfile.mkdtemp()
items = [
  {"number": 1, "photos": [{"uid": "a", "title": "20260101_100000_a", "captured": "20260101T100000", "path": "/p/a__20260101_100000_a.jpg"}],
   "sheet_name": "TO2-01A", "sheet_description": "Plan", "room": "", "status": "open", "created_at": "2025-12-31T18:05:00.000+00:00"},
  {"number": 2, "photos": [{"uid": "b", "title": "20260101_090000_b", "captured": "20260101T090000", "path": "/p/b__20260101_090000_b.jpg"}],
   "sheet_name": "T02-01A", "sheet_description": "Plan", "room": "", "status": "open", "created_at": "2025-12-31T18:06:00"},
  {"number": 3, "photos": [], "sheet_name": None, "sheet_description": None, "room": "", "status": "open",
   "created_at": "2026-01-02", "deleted_in_plangrid": True},
  {"number": 4, "photos": [{"uid": "c", "title": "photo", "captured": None, "path": "/p/c__photo.jpg"}],
   "sheet_name": "T02-01A", "sheet_description": "Plan", "room": "", "status": "open", "created_at": "2026-01-03"},
]
drafted = {"items": [
  {"number": 1, "title": "Alpha", "description": "Conduit stubbed up.", "corrective_action": "fix it",
   "origin": "photo_inferred", "confidence": "low"},
  {"number": 3, "title": "Gamma", "description": "Approved text, kept verbatim.",
   "corrective_action": "leave as is", "origin": "user_reviewed", "photo_mode": "none"},
  {"number": 4, "title": "Delta", "description": "Tray installed.", "origin": "authored", "confidence": "medium"},
], "merges": [{"into": 1, "from": 2}]}
json.dump(items, open(os.path.join(d, "items.json"), "w", encoding="utf-8"))
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
# deleted pins: the decision lives in report.config.json beside the output (0.9.0)
json.dump({"deleted_pins": "keep"}, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
out = os.path.join(d, "master.json")
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out],
                   capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
m = {x["plangrid_ref"]: x for x in json.load(open(out, encoding="utf-8"))}
assert set(m) == {"#1", "#3", "#4"}, list(m)                # pin 2 absorbed and omitted
assert m["#4"]["photo_date"] is None and m["#4"]["photo_paths"] == ["c.jpg"], m["#4"]   # captured: null
assert m["#1"]["photo_paths"] == ["b.jpg", "a.jpg"], m["#1"]["photo_paths"]  # chronological
assert m["#1"]["corrective_action"] == "Fix it"              # capitalised when not protected
assert m["#3"]["corrective_action"] == "leave as is"         # protected: untouched
assert m["#3"]["photo_mode"] == "none"
assert m["#1"]["sheet_name"] == "T02-01A"                    # OCR letter-O repaired
assert "field_note_original" in m["#1"]
assert m["#1"]["date_recorded"] == "12/31/2025", m["#1"]     # the PIN's date, not the photo's (01/01)
assert m["#3"]["date_recorded"] == "01/02/2026" and m["#3"]["deleted_in_plangrid"] is True
assert m["#1"]["deleted_in_plangrid"] is False
assert "date recorded  : 3 from pin created_at" in r.stdout and "deleted, kept  : ['#3']" in r.stdout, r.stdout
# the voice guard bans narration, not the noun: an absence-of-evidence sentence passes,
# "the photograph shows" does not, and verify_report.py uses the same list
import importlib.util
spec = importlib.util.spec_from_file_location("bm", "build_master.py"); bm = importlib.util.module_from_spec(spec); spec.loader.exec_module(bm)
spec = importlib.util.spec_from_file_location("vr", "verify_report.py"); vr = importlib.util.module_from_spec(spec); spec.loader.exec_module(vr)
assert vr.VOICE_BANNED is bm.VOICE_BANNED or vr.VOICE_BANNED == bm.VOICE_BANNED, "verify_report.py voice list diverged"
import re as _re
hit = lambda s: any(_re.search(p, s, _re.I) for p in bm.VOICE_BANNED)
for ok_text in ("The field note reads only Up, with no accompanying photograph.",
                "No photographs were taken at this pin; condition requires field verification.",
                "Cable tray is not bonded to the building grounding system.",
                "The rack frame is bent at the base.", "The door frame is damaged at the strike."):
    assert not hit(ok_text), ok_text
for bad_text in ("The photograph shows an open junction box.", "Conduit is visible in the frame.",
                 "As seen in the image, the tray is unsupported.", "In the photo the box is open.",
                 "The field engineer recorded the condition.", "This photo captures the stub.",
                 # 0.9.0: statements about the photo or the note, not the site
                 "The image is unclear.", "The photos are too dark to read the label.",
                 "Image unclear.", "The note says the box is missing.", "Per the pin note, conduit is open.",
                 "The pin note requests confirmation of the ground bar.", "The pin note records a missing cover.",
                 "The pin flags a conduit to be relocated."):
    assert hit(bad_text), bad_text
# a spaced dash becomes ", " (not " ,"), a numeric range keeps a hyphen
assert bm.sanitize("Switch Cabinet Position – Cabinets 201 & 202") == "Switch Cabinet Position, Cabinets 201 & 202"
assert bm.sanitize("Rows 10–12") == "Rows 10-12" and bm.sanitize("Open box—no cover") == "Open box, no cover"
drafted["items"][0]["description"] = "Pin note reads Up, with no accompanying photograph."
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out], capture_output=True, text=True)
assert r.returncode == 0, "absence-of-photo sentence must pass the build\n" + r.stdout + r.stderr
drafted["items"][0]["description"] = "The photograph shows conduit stubbed up."
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out], capture_output=True, text=True)
assert r.returncode != 0 and "#1" in r.stdout + r.stderr, "narration must fail the build"
drafted["items"][0]["description"] = "Conduit stubbed up."
# a protected entry that sanitize would alter must fail the build
drafted["items"][1]["description"] = "bad \u2014 dash"
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out],
                   capture_output=True, text=True)
assert r.returncode != 0 and "not sanitize-clean" in (r.stdout + r.stderr)
drafted["items"][1]["description"] = "Approved text, kept verbatim."
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
# 0.9.0: deleted pins are dropped by default at THIS step (consolidate keeps them
# all), so the decision is a re-render; "omit" drops a pin without touching items.json
json.dump({}, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
assert [x["plangrid_ref"] for x in json.load(open(out, encoding="utf-8"))] == ["#1", "#4"], "deleted pin must drop by default"
assert "deleted, dropped: ['#3']" in r.stdout, r.stdout
json.dump({"deleted_pins": "keep"}, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
drafted["omit"] = [3]
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out], capture_output=True, text=True)
assert r.returncode == 0 and [x["plangrid_ref"] for x in json.load(open(out, encoding="utf-8"))] == ["#1", "#4"], r.stdout + r.stderr
# keeping a deleted pin that has no draft names it plainly
drafted = {"items": [drafted["items"][0]], "merges": [{"into": 1, "from": 2}]}
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", out], capture_output=True, text=True)
assert r.returncode != 0 and "deleted_pins=keep" in r.stdout + r.stderr, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "consolidate.py: multi-delta layering, scope rules, --keep-deleted" \
    || bad "consolidate.py behavioural check failed"
import json, os, subprocess, sys, tempfile
d = tempfile.mkdtemp()
def layer(name, tasks):
    p = os.path.join(d, name) if name else d
    os.makedirs(os.path.join(p, "photos"), exist_ok=True)
    json.dump(tasks, open(os.path.join(p, "tasks.json"), "w", encoding="utf-8"))
    json.dump([], open(os.path.join(p, "sheets.json"), "w", encoding="utf-8"))
t = lambda n, uid, desc: {"number": n, "uid": uid, "title": "", "description": desc, "status": "open"}
layer("", [t(1, "u1", "base one")])
layer("delta_2026-08-14_to_2026-08-24", [t(2, "u2", "first delta"), t(1, "u1", "one revised")])
layer("delta_2026-08-25_to_2026-08-26", [t(3, "u3", "second delta")])
out = os.path.join(d, "items.json")
r = subprocess.run([sys.executable, "consolidate.py", d, "-o", out], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
items = {i["number"]: i for i in json.load(open(out, encoding="utf-8"))}
assert set(items) == {1, 2, 3}, list(items)                  # nothing from an older delta lost
assert items[1]["description"] == "one revised"              # later layer wins by uid
assert "delta_2026-08-14" in r.stdout and "delta_2026-08-25" in r.stdout
# scope rules: exact record-only phrase dropped, near miss kept and reported,
# title and date filters, archived always dropped
d2 = tempfile.mkdtemp()
rows = [
  dict(t(10, "a", "Observation only for record"), title="Visit 2", created_at="2026-09-03T10:00:00"),
  dict(t(11, "b", "Observation only, ignore."), title="Visit 2", created_at="2026-09-03T10:00:00"),
  dict(t(12, "c", "Missing box"), title="Visit 2", created_at="2026-09-03T10:00:00"),
  dict(t(13, "d", "Missing box"), title="General", created_at="2026-09-03T10:00:00"),
  dict(t(14, "e", "Missing box"), title="Visit 2", created_at="2026-08-20T10:00:00"),
  dict(t(15, "f", "Missing box"), title="Visit 2", created_at="2026-09-03T10:00:00", archived=True),
  dict(t(16, "g", "Up"), title="Visit 2", created_at="2026-09-03T10:00:00", deleted=True),
]
os.makedirs(os.path.join(d2, "photos")); json.dump(rows, open(os.path.join(d2, "tasks.json"), "w"))
json.dump([], open(os.path.join(d2, "sheets.json"), "w"))
# two kept items pointing at the same photo uid: the shared-photo duplicate signal
os.makedirs(os.path.join(d2, "task_details"))
open(os.path.join(d2, "photos", "p1__20260903_100000_x.jpg"), "wb").write(b"\xff\xd8\xff\xd9")
for uid in ("b", "c"):
    json.dump({"task_uid": uid, "photos": [{"uid": "p1", "title": "20260903_100000_x", "created_by": {"email": "e"}}]},
              open(os.path.join(d2, "task_details", uid + ".json"), "w"))
out2 = os.path.join(d2, "items.json")
r = subprocess.run([sys.executable, "consolidate.py", d2, "-o", out2, "--drop-phrase", "Observation only for record",
                    "--title", "Visit 2", "--created-after", "2026-08-31"], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
got = {i["number"]: i for i in json.load(open(out2, encoding="utf-8"))}
assert sorted(got) == [11, 12], sorted(got)
assert "NEAR-MISS" in r.stdout and "#11" in r.stdout, r.stdout
assert got[11]["possible_duplicate"] == [12] and got[12]["possible_duplicate"] == [11], got
assert got[11]["deleted_in_plangrid"] is False
tri = json.load(open(os.path.join(d2, "triage.json"), encoding="utf-8"))
assert tri["possible_duplicates"] == [[11, 12]], tri
assert tri["dropped_deleted_or_archived"] == [15, 16] and tri["kept_deleted_marked"] == [], tri
# --keep-deleted: the intake decision "keep, marked". Deleted and archived pins
# stay, flagged, and still obey the other scope rules.
out3 = os.path.join(d2, "items_keep.json")
r = subprocess.run([sys.executable, "consolidate.py", d2, "-o", out3, "--drop-phrase", "Observation only for record",
                    "--title", "Visit 2", "--created-after", "2026-08-31", "--keep-deleted"], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
got = {i["number"]: i for i in json.load(open(out3, encoding="utf-8"))}
assert sorted(got) == [11, 12, 15, 16], sorted(got)
assert got[15]["deleted_in_plangrid"] is True and got[16]["deleted_in_plangrid"] is True and got[12]["deleted_in_plangrid"] is False
assert "kept, deleted/archived (marked deleted_in_plangrid) : [15, 16]" in r.stdout, r.stdout
tri = json.load(open(os.path.join(d2, "triage.json"), encoding="utf-8"))
assert tri["kept_deleted_marked"] == [15, 16] and tri["rules"]["keep_deleted"] is True, tri
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "fix_bookmark_ids.py: renumbers duplicate ids, canonical PAGEREF" \
    || bad "fix_bookmark_ids.py behavioural check failed"
import os, re, subprocess, sys, tempfile, zipfile
d = tempfile.mkdtemp()
p = os.path.join(d, "t.docx")
doc = ('<w:document><w:body>'
       '<w:p><w:bookmarkStart w:id="1" w:name="punchitem1"/><w:bookmarkEnd w:id="1"/></w:p>'
       '<w:p><w:bookmarkStart w:id="1" w:name="punchitem2"/><w:bookmarkEnd w:id="1"/></w:p>'
       '<w:p><w:r><w:instrText xml:space="preserve">PAGEREF punchitem1</w:instrText></w:r></w:p>'
       '</w:body></w:document>')
with zipfile.ZipFile(p, "w") as z:
    z.writestr("[Content_Types].xml", "<Types/>")
    z.writestr("word/document.xml", doc)
r = subprocess.run([sys.executable, "fix_bookmark_ids.py", p], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
x = zipfile.ZipFile(p).read("word/document.xml").decode()
ids = re.findall(r'<w:bookmarkStart[^>]*w:id="(\d+)"', x)
assert ids == ["1", "2"], ids
assert ' PAGEREF punchitem1 \\h ' in x, x
assert zipfile.ZipFile(p).namelist()[0] == "[Content_Types].xml"
PYCHECK

# Render a one-item fixture end to end and check the two defects only Word
# rejects: a literal <undefined> element (docx@9.7.1 ImportedXmlComponent bug)
# and duplicate wp:docPr ids (docx@9.7.1 DocProperties bug). Both shipped to a
# reviewer once (2026-09-09) with verify_report.py passing 16/16, because the
# checks lived only in a session workspace. They now live here.
if node -e 'require("docx")' >/dev/null 2>&1; then
"$PY" - <<'PYCHECK' 2>&1 && ok "gen_report.js + fill_cover.py: fixture renders, pin dates, deleted banner, visit sections, no <undefined>, unique wp:docPr ids, EPLUS coversheet filled, verify passes" \
    || bad "gen_report.js render check failed"
import json, os, re, shutil, subprocess, sys, tempfile, zipfile
here = os.getcwd()
assets = None
for cand in ("../template/_pipeline/build/assets", "../build/assets"):
    if os.path.isdir(os.path.join(here, cand, "logos")):
        assets = os.path.join(here, cand)
        break
assert assets, "no assets/logos folder found (expected ../template/_pipeline/build/assets or ../build/assets)"
d = os.path.join(tempfile.mkdtemp(), "_pipeline"); os.makedirs(d)   # README sits one level up, as in a workspace
shutil.copytree(assets, os.path.join(d, "assets"))
os.makedirs(os.path.join(d, "thumbs_uniform"))
os.makedirs(os.path.join(d, "sheet_clips_jpg"))
# Two visit dates, the second item deleted in PlanGrid and kept (intake "keep, marked").
items = [{"number": 1, "photos": [], "sheet_name": "T02-01A", "sheet_description": "Plan",
          "room": "", "status": "open", "created_at": "2026-01-01T10:00:00"},
         {"number": 2, "photos": [], "sheet_name": "T02-01A", "sheet_description": "Plan",
          "room": "", "status": "open", "created_at": "2026-01-02T09:30:00", "deleted_in_plangrid": True}]
drafted = {"items": [{"number": 1, "title": "Alpha", "description": "Conduit stubbed up.",
                      "corrective_action": "Cap it.", "origin": "authored", "photo_mode": "none"},
                     {"number": 2, "title": "Beta", "description": "Pin carries no usable content.",
                      "corrective_action": "None.", "origin": "authored", "photo_mode": "none"}]}
json.dump(items, open(os.path.join(d, "items.json"), "w", encoding="utf-8"))
json.dump(drafted, open(os.path.join(d, "drafted.json"), "w", encoding="utf-8"))
json.dump({"deleted_pins": "keep"}, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
master = os.path.join(d, "master_report_items.json")
r = subprocess.run([sys.executable, "build_master.py", "--items", os.path.join(d, "items.json"),
                    "--drafted", os.path.join(d, "drafted.json"), "-o", master],
                   capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
json.dump({"master_file": "master_report_items.json", "output_filename": "fixture.docx",
           "cover_mode": "template", "cover_eyebrow": "Technology Site Inspection",
           "cover_subtitle": "Building X", "client_display_name": "Fixture Client Project",
           "site_address": ["1 Fixture St.,", "Town, ST"], "ep_project_no": "99999",
           "inspection_date": ["2026-01-01", "2026-01-02"], "issuance_date": "2026-01-03", "inspector": "Fixture",
           "visit_sections": "by_date", "deleted_pins": "keep"},
          open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
json.dump({}, open(os.path.join(d, "sheet_clip_dims_jpg.json"), "w", encoding="utf-8"))
r = subprocess.run(["node", "gen_report.js", d], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
assert "visit_sections=2 deleted_marked=1" in r.stdout and "DATE_RECORDED_MISSING" not in r.stdout, r.stdout
# the cover is the EPLUS coversheet, filled by fill_cover.py (../covers: the plugin's or the workspace's)
covers = os.path.abspath(os.path.join(here, "..", "covers"))
fill = lambda: subprocess.run([sys.executable, "fill_cover.py", d, "--covers", covers], capture_output=True, text=True)
r = fill()
assert r.returncode == 0 and "template default.docx" in r.stdout, r.stdout + r.stderr
out = os.path.join(d, "fixture.docx")
x = zipfile.ZipFile(out).read("word/document.xml").decode("utf-8")
assert "<undefined" not in x, "literal <undefined> element rendered: gen_report.js lost the importXml() unwrap"
ids = re.findall(r'<wp:docPr[^>]*\bid="(\d+)"', x)
assert len(ids) == len(set(ids)), f"duplicate wp:docPr ids: {ids}"  # body may hold no images at all
assert x.count("<w:sectPr") == 2, "body must carry a blank first section in template mode"
body_text = re.sub(r"\s+", " ", " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", x)))
assert "99999" not in body_text, "EP project number leaked into the body"
assert "Date Recorded 01/01/2026" in body_text and "Date Recorded 01/02/2026" in body_text, body_text[-600:]
assert "Date Recorded N/A" not in body_text, "pin date not used for Date Recorded"
assert body_text.count("DELETED IN PLANGRID.") == 1, "deleted banner missing or repeated"
assert "(deleted in PlanGrid)" in body_text, "TOC entry not marked for the deleted pin"
assert "Site Visit 1, 01/01/2026" in body_text and "Site Visit 2, 01/02/2026" in body_text, "visit headings missing"
assert len(re.findall(r"PAGEREF\s+\w+", x)) == 4, "TOC must list 2 items + 2 visit sections"
assert x.count("<w:pageBreakBefore/>") == 2, "one page break per item (carried by the visit heading)"
# a break naming an item that is not in the master must fail the render, not render flat
cfg = json.load(open(os.path.join(d, "report.config.json"), encoding="utf-8"))
cfg["visit_breaks"] = [{"before": 1, "title": "A"}, {"before": 99, "title": "B"}]
json.dump(cfg, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
r2 = subprocess.run(["node", "gen_report.js", d, os.path.join(d, "bad.docx")], capture_output=True, text=True)
assert r2.returncode != 0 and "99" in r2.stderr, "bad visit_breaks must fail loudly"
del cfg["visit_breaks"]
json.dump(cfg, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
# issuance date TBD is the sanctioned draft placeholder; the cover check must accept it
cfg_tbd = dict(cfg, issuance_date="TBD", output_filename="tbd.docx")
json.dump(cfg_tbd, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
r3 = subprocess.run(["node", "gen_report.js", d], capture_output=True, text=True)
assert r3.returncode == 0, r3.stdout + r3.stderr
assert fill().returncode == 0
subprocess.run([sys.executable, "fix_bookmark_ids.py", os.path.join(d, "tbd.docx")], capture_output=True, text=True)
r3 = subprocess.run([sys.executable, "verify_report.py", os.path.join(d, "tbd.docx"), master], capture_output=True, text=True)
assert r3.returncode == 0 and "issuance date TBD" in r3.stdout, "TBD issuance date must verify\n" + r3.stdout + r3.stderr
json.dump(cfg, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
cz = zipfile.ZipFile(os.path.join(d, "fixture-Cover.docx"))
cx = cz.read("word/document.xml").decode("utf-8")
ctext = " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", cx)).replace("&amp;", "&")
assert "<undefined" not in cx
cids = re.findall(r'<wp:docPr[^>]*\bid="(\d+)"', cx)
assert cids and len(cids) == len(set(cids)), f"duplicate wp:docPr ids in cover: {cids}"
for needle in ("99999", "Building X", "Fixture Client Project", "1 Fixture St.,", "Town, ST",
               "01/01/2026 & 01/02/2026", "01/03/2026", "Technology Site Inspection"):
    assert needle in ctext, f"cover missing {needle!r}"
assert "DRAFT" not in ctext.upper(), "draft warning must not be on the cover"
# nothing of the coversheet's own sample project survives the fill
for stale in ("Jake Budnick", "03/05/2026", "03/09/2026", "C&S + 12MW", "4735 Northeast", "27073", "STACK"):
    assert stale not in ctext, f"coversheet sample text {stale!r} left on the cover"
assert "word/media/image1.png" not in cz.namelist(), "the default cover must carry no client logo"
assert "Montserrat" not in cx, "covers are set in Arial"
# a STACK client gets the STACK sheet, its logo, and the building on the client line
cfg_s = dict(cfg, client_display_name="STACK", output_filename="stack.docx")
json.dump(cfg_s, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
r = fill()
assert r.returncode == 0 and "template stack.docx" in r.stdout, r.stdout + r.stderr
sz = zipfile.ZipFile(os.path.join(d, "stack-Cover.docx"))
stext = " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", sz.read("word/document.xml").decode("utf-8")))
assert "STACK Building X" in stext and "word/media/image1.png" in sz.namelist(), stext
# a missing fact is a red marker, never the sample's value
cfg_m = dict(cfg, inspector="", output_filename="missing.docx")
json.dump(cfg_m, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
assert fill().returncode == 0
mx = zipfile.ZipFile(os.path.join(d, "missing-Cover.docx")).read("word/document.xml").decode("utf-8")
assert "[MISSING: inspector]" in mx and 'w:val="B00000"' in mx, "missing inspector not marked in red"
json.dump(cfg, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
fx = zipfile.ZipFile(out).read("word/footer1.xml").decode("utf-8") if "word/footer1.xml" in zipfile.ZipFile(out).namelist() else ""
assert "Technology System Punch List" in " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", fx)), "footer wording not derived"
r = subprocess.run([sys.executable, "fix_bookmark_ids.py", out], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
r = subprocess.run([sys.executable, "verify_report.py", out, master], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
open(os.path.join(d, "verify_output.txt"), "w", encoding="utf-8").write(r.stdout)
# the run record reads the same artifacts and must never need a hand-typed number
r = subprocess.run([sys.executable, "run_record.py", "--pipeline", d, "--build", ".", "--data", ".", "--no-docs"],
                   capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
# the CLAUDE.md current-output line is replaced whole, even when a template wrapped it
open(os.path.join(d, "CLAUDE.md"), "w", encoding="utf-8").write(
    "# X\n\n**Current output:** `<f>.docx`, <N> items, <N> sheet\nclips. Draft.\n\n## Next\n")
r = subprocess.run([sys.executable, "run_record.py", "--pipeline", d, "--build", ".", "--data", "."],
                   capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
cm = open(os.path.join(d, "CLAUDE.md"), encoding="utf-8").read()
assert "clips. Draft.\n" not in cm and "fixture.docx" in cm and "## Next" in cm, cm
# identity placeholders are filled from the config and the artifacts; judgment ones are not
shutil.copy(out, os.path.join(d, "Proj-Bldg-Punch-Report-DRAFT-v0.3.docx"))      # newest render, carries the version
open(os.path.join(d, "ISSUES-LIST.md"), "w", encoding="utf-8").write(
    "# Open questions for the reviewer, <PROJECT> v0.1\n\n### Item <N> (PlanGrid #<N>) - <one-line problem>\n")
open(os.path.join(d, "..", "README.md"), "w", encoding="utf-8").write(
    "# <Project>, <Building / area>, punch report\n\nDraft for the <date> walk.\n| `<report>-DRAFT-v0.1.docx` | <N> items, <N> pages, <N> photos |\n\n<What this report covers, what was excluded>\n")
r = subprocess.run([sys.executable, "run_record.py", "--pipeline", d, "--build", ".", "--data", "."],
                   capture_output=True, text=True)
assert r.returncode == 0 and "placeholders" in r.stdout, r.stdout + r.stderr
il = open(os.path.join(d, "ISSUES-LIST.md"), encoding="utf-8").read()
assert il.startswith("# Open questions for the reviewer, Building X v0.3"), il
assert "### Item <N> (PlanGrid #<N>)" in il, "judgment placeholder must be left for a person"
rd = open(os.path.join(d, "..", "README.md"), encoding="utf-8").read()
assert rd.startswith("# Building X, Building X, punch report") and "2026-01-01 and 2026-01-02 walk" in rd, rd
assert "Proj-Bldg-Punch-Report-DRAFT-v0.3.docx" in rd and "2 items, 0 photos" in rd and "<What this report covers" in rd, rd
rec = json.load(open(os.path.join(d, "run.json"), encoding="utf-8"))
assert rec["counts"]["clip_missing"] == [1, 2], rec["counts"]   # keyed by item_<N>.jpg, none exist here
assert rec["counts"]["items"] == 2 and rec["output"]["verified"] is True, rec
assert rec["counts"]["deleted_retained"] == [2] and rec["counts"]["pin_dates"] == ["2026-01-01", "2026-01-02"], rec["counts"]
# the review sheet lands in the build folder under the report's stem, by default
r = subprocess.run([sys.executable, "review_sheet.py", "export", d], capture_output=True, text=True)
assert r.returncode == 0 and os.path.isfile(os.path.join(d, "fixture-Review.xlsx")), r.stdout + r.stderr
cfg["output_filename"] = "Proj-Bldg-Punch-Report-DRAFT-v0.3.docx"
json.dump(cfg, open(os.path.join(d, "report.config.json"), "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "review_sheet.py", "export", d], capture_output=True, text=True)
assert r.returncode == 0 and os.path.isfile(os.path.join(d, "Proj-Bldg-Punch-Report-Review.xlsx")), r.stdout + r.stderr
from openpyxl import load_workbook
ws = load_workbook(os.path.join(d, "Proj-Bldg-Punch-Report-Review.xlsx")).active
hdr = [c.value for c in ws[1]]
row2 = [c.value for c in ws[3]]
assert row2[hdr.index("Date Recorded")] == "01/02/2026" and row2[hdr.index("Deleted in PlanGrid")] == "Y", row2
shutil.rmtree(d, ignore_errors=True)
PYCHECK
else
    bad "gen_report.js render check skipped: docx package not installed (bash scripts/install_deps.sh)"
fi

# 0.9.0 build first, finish later. locate_inputs.py picks the project folder and
# the version without asking; prefill_config.py fills the cover from sources on
# record only; a draft with gaps renders red [MISSING: ...] markers, verifies,
# and finish_list.py names one update_report.py command per gap; update_report.py
# then edits surgically, re-renders, and delivers the next version beside the last.
"$PY" - <<'PYCHECK' 2>&1 && ok "locate_inputs.py: project folder by hint or the only one, the reports already there, none means outputs" \
    || bad "locate_inputs.py behavioural check failed"
import json, os, subprocess, sys, tempfile
d = tempfile.mkdtemp(); mnt = os.path.join(d, "mnt")
for p in ("outputs", "uploads", ".local-plugins", "CTX2_v2/pull1", "Other Job"):
    os.makedirs(os.path.join(mnt, p))
open(os.path.join(mnt, "CTX2_v2", "pull1", "tasks.json"), "w").write("[]")
open(os.path.join(mnt, "CTX2_v2", "PlanGrid Task Report - Sep 10.pdf"), "wb").write(b"%PDF")
open(os.path.join(mnt, "CTX2_v2", "CTX2-Punch-Report-DRAFT-v0.3.docx"), "wb").write(b"x")
run = lambda *a: subprocess.run([sys.executable, "locate_inputs.py", *a, "--mnt", mnt, "--json"], capture_output=True, text=True)
r = run("ctx2"); assert r.returncode == 0, r.stdout + r.stderr
j = json.loads(r.stdout)
assert j["project_folder"].endswith("CTX2_v2") and j["reports"] == {"CTX2-Punch-Report": "0.3"}, j
assert j["inputs"][j["project_folder"]]["pulls"] and j["inputs"][j["project_folder"]]["task_reports"], j
assert set(os.path.basename(c) for c in j["connected"]) == {"CTX2_v2", "Other Job"}, j["connected"]
r = run(); j = json.loads(r.stdout)
assert j["project_folder"] is None and j["deliver_to"].endswith("outputs"), j   # two connected, no hint: never guess
os.rename(os.path.join(mnt, "Other Job"), os.path.join(mnt, ".hidden"))
j = json.loads(run().stdout)
assert j["project_folder"].endswith("CTX2_v2"), j                                  # the only one connected
os.rename(os.path.join(mnt, "CTX2_v2"), os.path.join(mnt, ".gone"))
j = json.loads(run("ctx2").stdout)
assert j["project_folder"] is None and j["reports"] == {}, j               # nothing connected
PYCHECK

# Needs the plugin checkout (the template beside scripts/), like the stamper check;
# from a workspace copy (eplus-acceptance test-punch step 2) it is skipped, not failed.
if [ ! -d ../template/_pipeline ]; then
    :
elif node -e 'require("docx")' >/dev/null 2>&1; then
"$PY" - <<'PYCHECK' 2>&1 && ok "build first: prefill from records, [MISSING] on the cover, finish list, update_report edits, re-render, deliver v0.1 then v0.2" \
    || bad "build-first flow check failed"
import io, json, os, re, subprocess, sys, tempfile, time, zipfile
bash = os.environ.get("SMOKE_BASH") or "bash"
here = os.getcwd()
d = tempfile.mkdtemp(); mnt = os.path.join(d, "mnt")
os.makedirs(os.path.join(mnt, "outputs")); os.makedirs(os.path.join(mnt, "Proj"))
ws = os.path.join(mnt, "outputs", "ctx2-punch")
r = subprocess.run([bash, "init_workspace.sh", ws], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
pipe = os.path.join(ws, "_pipeline")
env = dict(os.environ, PYTHONUTF8="1", NODE_PATH=os.path.join(here, "node_modules"), PIPELINE_BASH=bash)
items = [{"number": 1, "photos": [], "sheet_name": "T02-01A", "sheet_description": "Plan", "room": "", "status": "open",
          "created_at": "2026-08-27T10:00:00", "created_by": "leo.manning@eplusadvisors.com", "description": "Open box"},
         {"number": 2, "photos": [], "sheet_name": "T02-01A", "sheet_description": "Plan", "room": "", "status": "open",
          "created_at": "2026-08-28T09:00:00", "created_by": "leo.manning@eplusadvisors.com", "description": "Up",
          "deleted_in_plangrid": True}]
json.dump(items, open(os.path.join(pipe, "data", "items.json"), "w", encoding="utf-8"))
json.dump({"near_miss": [[1, "Observation only, ignore."]]}, open(os.path.join(pipe, "data", "triage.json"), "w"))
json.dump({"items": [{"number": 1, "title": "Open Junction Box", "description": "Junction box is open with no cover.",
                      "corrective_action": "Install the cover.", "origin": "authored", "confidence": "high",
                      "photo_mode": "none"}]},
          open(os.path.join(pipe, "data", "drafted_items.json"), "w", encoding="utf-8"))
py = lambda *a: subprocess.run([sys.executable, *a], cwd=pipe, env=env, capture_output=True, text=True)
# the data-only run records BEFORE prefill; a template hint must never become the project name
r = py("scripts/run_record.py")
assert r.returncode == 0, r.stdout + r.stderr
assert "<PlanGrid project name" not in open(os.path.join(pipe, "ISSUES-LIST.md"), encoding="utf-8").read().splitlines()[0]
r = py("scripts/prefill_config.py", "--project-name", "CTX2", "--version", "v0.1")   # "v0.1" and "0.1" both mean 0.1
assert r.returncode == 0, r.stdout + r.stderr
cfg = json.load(open(os.path.join(pipe, "build", "report.config.json"), encoding="utf-8"))
src = cfg["fact_sources"]
assert cfg["output_filename"] == "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx" and cfg["issuance_date"] == "TBD", cfg
assert cfg["inspector"] == "Leo Manning" and "confirm" in src["inspector"], src          # a guess, flagged
assert cfg["client_display_name"] == "" and src["client_display_name"] == "missing", src  # never invented
assert cfg["inspection_date"] == "2026-08-27" and cfg["deleted_pins"] == "drop", cfg
r = subprocess.run([bash, "scripts/run_pipeline.sh"], cwd=pipe, env=dict(env, RENDER_ONLY="1"), capture_output=True, text=True)
assert r.returncode == 0, r.stdout[-2500:] + r.stderr[-1500:]
assert "all checks passed" in r.stdout and "To finish this report" in r.stdout, r.stdout[-2000:]
cz = zipfile.ZipFile(io.BytesIO(open(os.path.join(pipe, "build", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1-Cover.docx"), "rb").read()))  # never hold the file: Windows will not replace an open file
ct = " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", cz.read("word/document.xml").decode("utf-8")))
for needle in ("[MISSING: client name]", "[MISSING: site address]", "[MISSING: EP project number]",
               "[MISSING: building or area]", "TBD", "Leo Manning", "08/27/2026"):
    assert needle in ct, (needle, ct)
assert "&lt;" not in ct, "template hint text on the cover"
fin = json.load(open(os.path.join(pipe, "build", "finish.json"), encoding="utf-8"))
blocking = {e["what"] for e in fin["blocking"]}
for w in ("Client name", "Site address", "EP project number", "Building or area (cover subtitle)",
          "Inspector (who walked it)", "Issuance date", "Drawing pin clips", "Delivery"):
    assert w in blocking, (w, blocking)
assert any("CLAUDE.md" in x for x in fin["paperwork"]) and any("PROCESS-LOG.md" in x for x in fin["paperwork"]), fin["paperwork"]
review = " ".join(e["detail"] + " " + (e["command"] or "") for e in fin["review"])
assert "#2 left out" in review and "--deleted-pins keep" in review and "--drop 1" in review, review
il = open(os.path.join(pipe, "ISSUES-LIST.md"), encoding="utf-8").read()
assert "<!-- finish-list:start -->" in il and il.startswith("# Open questions for the reviewer, CTX2 v0.1"), il[:200]
m = json.load(open(os.path.join(pipe, "build", "master_report_items.json"), encoding="utf-8"))
assert [x["plangrid_ref"] for x in m] == ["#1"], m                                       # deleted pin dropped by default
# surgical: the user supplies the cover facts; one command, re-render, no data steps
t = time.time()
r = py("scripts/update_report.py", "--set", "client_display_name=ServerFarm CTX2", "--set", "ep_project_no=27625",
       "--set", "site_address=15515 Cutten Road, | Houston, TX", "--set", "cover_subtitle=Data Hall 1",
       "--set", "inspector=Leo Manning", "--set", "issuance_date=09/30/2026", "--mnt-glob", os.path.join(d, "*"))
assert r.returncode == 0, r.stdout + r.stderr
assert "render only" in open(os.path.join(pipe, "build", "update_render.log"), encoding="utf-8").read()
cz = zipfile.ZipFile(io.BytesIO(open(os.path.join(pipe, "build", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1-Cover.docx"), "rb").read()))  # never hold the file: Windows will not replace an open file
ct = " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", cz.read("word/document.xml").decode("utf-8")))
assert "[MISSING" not in ct and "27625" in ct and "ServerFarm CTX2" in ct and "09/30/2026" in ct, ct
cfg = json.load(open(os.path.join(pipe, "build", "report.config.json"), encoding="utf-8"))
assert cfg["fact_sources"]["ep_project_no"] == "user" and cfg["site_address"] == ["15515 Cutten Road,", "Houston, TX"], cfg
prof = json.load(open(os.path.join(ws, "client-profile.json"), encoding="utf-8"))
assert prof["ep_project_no"] == "27625" and prof["inspector"]["name"] == "Leo Manning", prof   # for the next report
assert "set ep_project_no=27625" in open(os.path.join(pipe, "PROCESS-LOG.md"), encoding="utf-8").read()
fin = json.load(open(os.path.join(pipe, "build", "finish.json"), encoding="utf-8"))
assert {e["what"] for e in fin["blocking"]} == {"Drawing pin clips", "Delivery"}, fin["blocking"]
# keeping the deleted pin is a re-render; with no draft for it the error says so
r = py("scripts/update_report.py", "--deleted-pins", "keep")
assert r.returncode != 0 and "deleted_pins=keep" in r.stdout + r.stderr, r.stdout + r.stderr
r = py("scripts/update_report.py", "--deleted-pins", "keep", "--item", "2", "--title", "Unlabeled Pin",
       "--description", "Pin note reads only Up — nothing further recorded.", "--photo-mode", "none")
assert r.returncode == 0, r.stdout + r.stderr
cfg = json.load(open(os.path.join(pipe, "build", "report.config.json"), encoding="utf-8"))      # its day comes in with it
assert cfg["inspection_date"] == ["2026-08-27", "2026-08-28"] and cfg["output_filename"] == "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.docx", cfg
# a batch file keyed by "item" instead of "number" is accepted
json.dump([{"item": 1, "title": "Open Junction Box – Level 1"}], open(os.path.join(pipe, "build", "_scratch", "edits.json"), "w"))
r = py("scripts/update_report.py", "--edits", "build/_scratch/edits.json")
assert r.returncode == 0, r.stdout + r.stderr
m1 = json.load(open(os.path.join(pipe, "build", "master_report_items.json"), encoding="utf-8"))[0]
assert m1["title"] == "Open Junction Box, Level 1", m1["title"]
# an entry's own origin and confidence are kept: drafted wording is not reviewer approved
json.dump([{"number": 1, "description": "The junction box cover is missing.", "origin": "authored",
            "confidence": "medium"}], open(os.path.join(pipe, "build", "_scratch", "edits.json"), "w"))
r = py("scripts/update_report.py", "--edits", "build/_scratch/edits.json")
assert r.returncode == 0, r.stdout + r.stderr
m1 = json.load(open(os.path.join(pipe, "build", "master_report_items.json"), encoding="utf-8"))[0]
assert (m1["origin"], m1["confidence"]) == ("authored", "medium"), m1
m = json.load(open(os.path.join(pipe, "build", "master_report_items.json"), encoding="utf-8"))
assert [x["plangrid_ref"] for x in m] == ["#1", "#2"] and m[1]["deleted_in_plangrid"] is True, m
assert m[1]["origin"] == "user_reviewed" and "—" not in m[1]["description"], m[1]      # dashes cleaned on the way in
# delivery: paperwork written, then v0.1 to the project folder, then a change delivers v0.2 beside it
for rel, marker in (("_pipeline/PROCESS-LOG.md", "<What was included, what was excluded"),
                    ("_pipeline/PROCESS-LOG.md", "- Tools used and roughly how many calls"),
                    ("_pipeline/ISSUES-LIST.md", "### Item <N> (PlanGrid #<N>)"),
                    ("README.md", "<What this report covers, what was excluded"),
                    ("_pipeline/CLAUDE.md", "<State what was excluded and by whose direction")):
    p = os.path.join(ws, rel); s = open(p, encoding="utf-8").read()
    open(p, "w", encoding="utf-8").write(s.replace(marker, "Written for the test."))
r = py("scripts/update_report.py", "--deliver", "Proj", "--mnt-glob", os.path.join(d, "*"))
assert r.returncode == 0, r.stdout + r.stderr
assert os.path.isfile(os.path.join(mnt, "Proj", "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.docx")), os.listdir(os.path.join(mnt, "Proj"))
assert json.load(open(os.path.join(pipe, "build", "report.config.json"), encoding="utf-8"))["delivery_folder"] == "Proj"
fin = json.load(open(os.path.join(pipe, "build", "finish.json"), encoding="utf-8"))
assert "Delivery" not in {e["what"] for e in fin["blocking"]}, fin["blocking"]
assert fin["paperwork"] == [], fin["paperwork"]
r = py("scripts/update_report.py", "--set", "issuance_date=2026-10-01", "--deliver", "--mnt-glob", os.path.join(d, "*"))
assert r.returncode == 0, r.stdout + r.stderr
got = sorted(os.listdir(os.path.join(mnt, "Proj")))
# the folder holds the current version only, three files: the report, its cover, the package.
# v0.1's body and cover are inside the v0.2 package under previous-versions/, v0.1's package is
# replaced (never packed inside), and the review sheet and client profile travel in the package
assert got == ["CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2-Cover.docx", "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2.docx",
               "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2.zip"], got
inner = set(zipfile.ZipFile(os.path.join(mnt, "Proj", "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2.zip")).namelist())
assert {"previous-versions/CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.docx", "previous-versions/SUPERSEDED.txt",
        "previous-versions/CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1-Cover.docx", "client-profile.json"} <= inner, inner
assert any(n.startswith("_pipeline/build/") and n.endswith("-Review.xlsx") for n in inner), inner
assert not any(n.startswith("_pipeline/covers/") for n in inner), "the blank coversheets were packaged"
# the next report reads the client profile from the package
pf = os.path.join(d, "pf"); os.makedirs(os.path.join(pf, "_pipeline", "build")); os.makedirs(os.path.join(pf, "_pipeline", "data"))
json.dump({"output_filename": "x.docx"}, open(os.path.join(pf, "_pipeline", "build", "report.config.json"), "w"))
json.dump([], open(os.path.join(pf, "_pipeline", "data", "items.json"), "w"))
rp = subprocess.run([sys.executable, os.path.join(pipe, "scripts", "prefill_config.py"), "--pipeline", os.path.join(pf, "_pipeline"),
                     "--project-name", "SERVERFARM - CTX2 - 27625", "--project-folder", os.path.join(mnt, "Proj")],
                    capture_output=True, text=True)
assert rp.returncode == 0 and "Leo Manning   (profile)" in rp.stdout and "CTX2   (plangrid project name)" in rp.stdout, rp.stdout + rp.stderr
assert not any(n.endswith(".zip") for n in inner), "an earlier package was packed inside the new one"
assert "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.zip" in zipfile.ZipFile(os.path.join(mnt, "Proj", "CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2.zip")).read(
    "previous-versions/SUPERSEDED.txt").decode()
assert "moved       : CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.docx" in r.stdout, r.stdout
assert "version CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.1.docx -> CTX2-Punch-Report-2026-08-27-to-2026-08-28-DRAFT-v0.2.docx" in r.stdout, r.stdout
# an unconnected folder is refused with the list of what is connected, never a picker
r = py("scripts/update_report.py", "--deliver", "Nowhere", "--no-render", "--mnt-glob", os.path.join(d, "*"))
assert r.returncode != 0 and "not connected" in r.stdout + r.stderr and "Proj" in r.stdout + r.stderr, r.stdout + r.stderr
print(f"update round trip {time.time() - t:.0f} s")
PYCHECK
else
    bad "build-first flow check skipped: docx package not installed (bash scripts/install_deps.sh)"
fi

# package.py: the zip carries the workspace and nothing that was superseded
# during the run; re-delivery suffixes by default and overwrites only with
# --replace.
"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: clean manifest (no strays, no earlier renders, no duplicate photos), suffix vs --replace" \
    || bad "package.py behavioural check failed"
import os, subprocess, sys, tempfile, time, zipfile
d = tempfile.mkdtemp(); ws = os.path.join(d, "ws"); dest = os.path.join(d, "project"); os.makedirs(dest)
def w(rel, data=b"x"):
    p = os.path.join(ws, rel); os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, "wb").write(data); return p
w("_pipeline/CLAUDE.md"); w("_pipeline/PROCESS-LOG.md"); w("client-profile.json", b"{}")
w("_pipeline/data/items.json", b'[{"number": 1, "photos": [{"path": "/sessions/s/mnt/outputs/ws/plangrid_pull/photos/p.jpg"}]}]')
w("_pipeline/data/_write_probe.json"); w("plangrid_pull/photos/other_visit.jpg")
w("_pipeline/scripts/build_master.py"); w("_pipeline/scripts/_write_probe.py"); w("_pipeline/scripts/node_modules/docx/x.js")
w("_pipeline/template/_pipeline/CLAUDE.md"); w("_pipeline/templates/item-preview.html")
w("_pipeline/build/master_report_items.json"); w("_pipeline/build/master_report_items.json.20260914.bak.json")
w("_pipeline/build/assets/logos/ep_logo.jpg"); w("_pipeline/build/thumbs_uniform/a.jpg"); w("_pipeline/build/sheet_clips_jpg/item_1.jpg")
w("_pipeline/build/_scratch/preview.pdf"); w("_pipeline/build/v0.2/X-DRAFT-v0.2.docx"); w("_pipeline/covers/default.docx")
w("plangrid_mcp/tasks.json"); w("plangrid_mcp/photos/p.jpg"); w("plangrid_pull/tasks.json"); w("plangrid_pull/photos/p.jpg")
old = w("_pipeline/build/X-DRAFT-v0.1.docx"); w("_pipeline/build/X-DRAFT-v0.1-Cover.docx"); w("_pipeline/build/X-Review-old.xlsx")
time.sleep(1.1)
new = w("_pipeline/build/X-DRAFT-v0.2.docx"); w("_pipeline/build/X-DRAFT-v0.2-Cover.docx"); w("_pipeline/build/X-Review.xlsx")
# unfilled paperwork blocks delivery unless explicitly allowed
w("_pipeline/PROCESS-LOG.md", b"## Scope decision\n\n<What was included, what was excluded, on whose direction>\n")
r = subprocess.run([sys.executable, "package.py", ws, dest], capture_output=True, text=True)
assert r.returncode != 0 and "template text" in r.stdout + r.stderr and not os.listdir(dest), r.stdout + r.stderr
r = subprocess.run([sys.executable, "package.py", ws, dest, "--dry-run"], capture_output=True, text=True)
assert r.returncode == 0 and "WARNING" in r.stdout, r.stdout + r.stderr
w("_pipeline/PROCESS-LOG.md", b"## Scope decision\n\nAll 2 items.\n")
r = subprocess.run([sys.executable, "package.py", ws, dest], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
names = set(zipfile.ZipFile(os.path.join(dest, "X-DRAFT-v0.2.zip")).namelist())
must = {"_pipeline/CLAUDE.md", "_pipeline/data/items.json", "_pipeline/scripts/build_master.py", "client-profile.json",
        "_pipeline/build/master_report_items.json", "_pipeline/build/assets/logos/ep_logo.jpg",
        "_pipeline/build/thumbs_uniform/a.jpg", "_pipeline/build/sheet_clips_jpg/item_1.jpg",
        "_pipeline/build/X-DRAFT-v0.2.docx", "_pipeline/build/X-DRAFT-v0.2-Cover.docx", "_pipeline/build/X-Review.xlsx",
        "plangrid_mcp/tasks.json", "plangrid_pull/tasks.json", "plangrid_pull/photos/p.jpg"}
assert must <= names, must - names
for bad_name in ("_pipeline/data/_write_probe.json", "_pipeline/scripts/_write_probe.py", "_pipeline/scripts/node_modules/docx/x.js",
                 "_pipeline/template/_pipeline/CLAUDE.md", "_pipeline/templates/item-preview.html",
                 "_pipeline/build/master_report_items.json.20260914.bak.json", "_pipeline/build/_scratch/preview.pdf",
                 "_pipeline/build/v0.2/X-DRAFT-v0.2.docx", "plangrid_mcp/photos/p.jpg",
                 "_pipeline/build/X-DRAFT-v0.1.docx", "_pipeline/build/X-DRAFT-v0.1-Cover.docx", "_pipeline/build/X-Review-old.xlsx",
                 "plangrid_pull/photos/other_visit.jpg", "_pipeline/covers/default.docx"):
    assert bad_name not in names, f"{bad_name} should not be packaged"
assert "not packaged:" in r.stdout and "outside this report's scope" in r.stdout, r.stdout
# photos and Office files are stored, text is deflated; the zip was built and checked before the copy
info = {i.filename: i.compress_type for i in zipfile.ZipFile(os.path.join(dest, "X-DRAFT-v0.2.zip")).infolist()}
assert info["plangrid_pull/photos/p.jpg"] == zipfile.ZIP_STORED and info["_pipeline/build/X-DRAFT-v0.2.docx"] == zipfile.ZIP_STORED, info
assert info["_pipeline/CLAUDE.md"] == zipfile.ZIP_DEFLATED, info
assert "checked before the copy" in r.stdout, r.stdout
assert sorted(os.listdir(dest)) == ["X-DRAFT-v0.2-Cover.docx", "X-DRAFT-v0.2.docx", "X-DRAFT-v0.2.zip"], os.listdir(dest)
assert "review sheet: inside the package" in r.stdout, r.stdout
# second delivery: suffixed together; the earlier body, cover and sheet move INSIDE the new
# package (previous-versions/), the earlier package is replaced and never packed inside
r = subprocess.run([sys.executable, "package.py", ws, dest], capture_output=True, text=True)
assert r.returncode == 0 and "'-2' suffix" in r.stdout, r.stdout + r.stderr
assert sorted(os.listdir(dest)) == ["X-DRAFT-v0.2-2-Cover.docx", "X-DRAFT-v0.2-2.docx", "X-DRAFT-v0.2-2.zip"], os.listdir(dest)
prev = set(zipfile.ZipFile(os.path.join(dest, "X-DRAFT-v0.2-2.zip")).namelist())
assert {"previous-versions/SUPERSEDED.txt", "previous-versions/X-DRAFT-v0.2.docx",
        "previous-versions/X-DRAFT-v0.2-Cover.docx"} <= prev, sorted(prev)
assert "previous-versions/X-DRAFT-v0.2.zip" not in prev, "an earlier package was packed inside the new one"
# --replace (with --keep-previous): same names overwritten in place, nothing else touched, no third set
open(new, "wb").write(b"newer body")
for _ in range(2):
    r = subprocess.run([sys.executable, "package.py", ws, dest, "--replace", "--keep-previous"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
assert "(replaced)" in r.stdout and "-3" not in r.stdout, r.stdout
assert open(os.path.join(dest, "X-DRAFT-v0.2.docx"), "rb").read() == b"newer body"
assert "X-DRAFT-v0.2-2.zip" in os.listdir(dest), "--keep-previous must leave earlier deliveries alone"
# a folder that does not allow deletes yet: nothing is lost, CLEANUP PENDING names the files and the
# follow-up; --prune then removes exactly the files the newest package holds an identical copy of
# (Cowork lets a folder take new files but not lose old ones until the user allows deletes.
# A read-only file reproduces that on Windows; on Linux it does not block a delete, so there
# the move simply succeeds and the else branch checks the result.)
import stat
w("_pipeline/build/X-DRAFT-v0.3.docx"); w("_pipeline/build/X-DRAFT-v0.3-Cover.docx")
locked = [os.path.join(dest, f) for f in os.listdir(dest) if f != "client-profile.json"]   # the profile is rewritten
for p in locked:
    os.chmod(p, stat.S_IREAD)
r = subprocess.run([sys.executable, "package.py", ws, dest], capture_output=True, text=True)
if r.returncode == 0 and "CLEANUP PENDING" in r.stdout:
    assert "--prune" in r.stdout and "X-DRAFT-v0.2.docx" in os.listdir(dest), r.stdout
    # the message for the user names every file to be deleted, before the permission step
    msg = r.stdout.split("STEP 1.", 1)[1].split("STEP 2.", 1)[0]
    assert "exactly what I will delete" in msg and "nothing else in the folder is touched" in msg, msg
    for n in ("X-DRAFT-v0.2.docx", "X-DRAFT-v0.2-2.zip", "X-DRAFT-v0.2-2-Cover.docx"):
        assert f"- {n}" in msg, (n, msg)
    for p in locked:
        if os.path.exists(p):
            os.chmod(p, stat.S_IREAD | stat.S_IWRITE)
    r = subprocess.run([sys.executable, "package.py", "--prune", dest], capture_output=True, text=True)
    assert r.returncode == 0 and "removed" in r.stdout, r.stdout + r.stderr
else:
    assert r.returncode == 0, r.stdout + r.stderr
for p in os.listdir(dest):
    os.chmod(os.path.join(dest, p), stat.S_IREAD | stat.S_IWRITE)
assert sorted(os.listdir(dest)) == ["X-DRAFT-v0.3-Cover.docx", "X-DRAFT-v0.3.docx", "X-DRAFT-v0.3.zip"], os.listdir(dest)
inner = set(zipfile.ZipFile(os.path.join(dest, "X-DRAFT-v0.3.zip")).namelist())
assert "previous-versions/X-DRAFT-v0.2.docx" in inner and not any(n.endswith(".zip") for n in inner), sorted(inner)
assert "X-DRAFT-v0.2-2.zip" in zipfile.ZipFile(os.path.join(dest, "X-DRAFT-v0.3.zip")).read("previous-versions/SUPERSEDED.txt").decode()
# the review sheet goes beside the report only when asked for
r = subprocess.run([sys.executable, "package.py", ws, dest, "--replace", "--keep-previous", "--review-sheet"],
                   capture_output=True, text=True)
assert r.returncode == 0 and "X-Review.xlsx" in os.listdir(dest), r.stdout + r.stderr
PYCHECK

# MCP route: a get_tasks packet as pull_mcp.sh fetches it (photos and sheets inline, native
# types) must flow through fetch_photos -> adapt_mcp_pull -> consolidate with
# titles and photos intact, and list_sheets must fill a title a row lacks.
"$PY" - <<'PYCHECK' 2>&1 && ok "MCP route: get_tasks shape -> fetch -> adapt -> consolidate" \
    || bad "MCP route behavioural check failed"
import json, os, subprocess, sys, tempfile
d = tempfile.mkdtemp(); mcp = os.path.join(d, "plangrid_mcp"); os.makedirs(os.path.join(mcp, "photos"))
uid = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
row = lambda n, sheet, photos: {"number": n, "uid": f"t{n}", "title": "V", "status": "open", "room": "", "published": True,
    "sheet_uid": sheet["uid"], "stamp": "4", "photos_count": len(photos), "comments_count": 0,
    "created_by": "e@x", "created_at": "2026-09-03T19:20:23", "updated_at": "2026-09-10T13:06:58", "deleted": False,
    "pin_deleted": False, "description": "d", "sheet": sheet, "photos": photos}
json.dump({"coverage": {}, "tasks": [
    row(41, {"uid": "s1", "name": "TO2-01B2", "description": "FLOOR PLAN B2"},
        [{"uid": uid, "title": "20260903_132033_photo", "source_url": "https://s3/x.jpg", "download_url": "http://127.0.0.1:9/photo/x.jpg"}]),
    row(42, {"uid": "s2", "name": "TO5-09", "description": ""}, [])]}, open(os.path.join(mcp, "tasks.json"), "w"))
json.dump({"sheets": [{"uid": "s2", "name": "TO5-09", "description": "DETAILS", "deleted": False}]}, open(os.path.join(mcp, "sheets.json"), "w"))
open(os.path.join(mcp, "photos", f"{uid}__20260903_132033_photo.jpg"), "wb").write(b"\xff\xd8\xff\xd9")
r = subprocess.run([sys.executable, "fetch_photos.py", "--pull", mcp, "--timeout", "2"], capture_output=True, text=True)
assert r.returncode == 0 and "already present" in r.stdout, r.stdout + r.stderr
assert json.load(open(os.path.join(mcp, "mcp_photo_urls.json")))["41"][0]["url"].startswith("http://127.0.0.1:9/")
pull = os.path.join(d, "plangrid_pull")
r = subprocess.run([sys.executable, "adapt_mcp_pull.py", "--pull", mcp, "--dest", pull], capture_output=True, text=True)
assert r.returncode == 0 and "all 2 sheets titled" in r.stdout, r.stdout + r.stderr
sheets = {s["name"]: s["description"] for s in json.load(open(os.path.join(pull, "sheets.json")))}
assert sheets == {"TO2-01B2": "FLOOR PLAN B2", "TO5-09": "DETAILS"}, sheets
r = subprocess.run([sys.executable, "consolidate.py", pull, "-o", os.path.join(d, "items.json")], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
items = {i["number"]: i for i in json.load(open(os.path.join(d, "items.json")))}
assert items[41]["sheet_description"] == "FLOOR PLAN B2" and items[42]["sheet_description"] == "DETAILS"
assert items[41]["photos"][0]["uid"] == uid
PYCHECK

# pull_mcp.sh: fetches a packet by url, proves it by sha256, refuses a bad sha
# and reports a 404 as an expired packet. Served from a throwaway local server.
# (SMOKE_BASH: the bash running this test, in a form the host python can exec;
#  on a Windows dev box a bare "bash" from python resolves to WSL's.)
SMOKE_BASH="$(cygpath -w "$BASH" 2>/dev/null || echo "$BASH")" "$PY" - <<'PYCHECK' 2>&1 && ok "pull_mcp.sh: fetch, sha check, mismatch refused, 404 reported" \
    || bad "pull_mcp.sh behavioural check failed"
import hashlib, http.server, json, os, socketserver, subprocess, sys, tempfile, threading
d = tempfile.mkdtemp(); job = os.path.join(d, "files", "0123456789abcdef0123456789abcdef"); os.makedirs(job)
tasks = json.dumps({"coverage": {}, "tasks": [{"number": 1, "photos": [{"uid": "a", "download_url": "http://x/photo/a.jpg"}]}]}).encode()
open(os.path.join(job, "tasks.json"), "wb").write(tasks)
sheets = json.dumps({"sheets": [{"name": "T1", "description": "PLAN"}]}).encode()
open(os.path.join(job, "sheets.json"), "wb").write(sheets)
class Q(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=d, **k)
    def log_message(self, *a): pass
socketserver.TCPServer.allow_reuse_address = True
srv = socketserver.TCPServer(("127.0.0.1", 0), Q); port = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{port}/files/0123456789abcdef0123456789abcdef"
dest = os.path.join(d, "mcp")
def run(*specs):
    r = subprocess.run([os.environ.get("SMOKE_BASH") or "bash", "pull_mcp.sh", "--dest", dest, *specs], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr
rc, out = run(f"{base}/tasks.json#{hashlib.sha256(tasks).hexdigest()}", f"{base}/sheets.json#{hashlib.sha256(sheets).hexdigest()}")
assert rc == 0 and "1 tasks, 1 photos (1 with download_url)" in out and "1 sheets, 1 titled" in out and out.count("sha ok") == 2, out
assert open(os.path.join(dest, "tasks.json"), "rb").read() == tasks
rc, out = run(f"{base}/tasks.json#" + "0" * 64)
assert rc != 0 and "SHA256 MISMATCH" in out and open(os.path.join(dest, "tasks.json"), "rb").read() == tasks, out   # the earlier good file stays
rc, out = run(f"{base}/photos.json")
assert rc != 0 and "HTTP 404" in out and "expired" in out, out
assert "Permission denied" not in out, out
# a stale, unwritable /tmp/pull_mcp.err from another session must not matter
import re as _re
assert not _re.search(r"2>\s*/tmp/\w", open("pull_mcp.sh", encoding="utf-8").read()), "fixed /tmp redirect is back"
srv.shutdown()
PYCHECK

# fetch_task_report.sh: saves a whole PDF under the report's name beside _pipeline/,
# refuses a link that is not a PlanGrid report download, reports an expired link and
# a truncated file, never prints the signature, and records every outcome in
# task_report_route.json, which run_record.py and finish_list.py turn into the
# PROCESS-LOG route row and the finish-list entry. Then run_pipeline.sh finds the
# browser's underscore spelling and a render-only pass cuts the clips of a PDF that
# arrived after the data steps (asserted on the script text: no real PDF here).
[ -f fetch_task_report.sh ] && bash -n fetch_task_report.sh 2>/dev/null \
    && ok "fetch_task_report.sh parses" || bad "fetch_task_report.sh missing or unparseable"
SMOKE_BASH="$(cygpath -w "$BASH" 2>/dev/null || echo "$BASH")" "$PY" - <<'PYCHECK' 2>&1 && ok "fetch_task_report.sh: fetch, name, refuse, expired, truncated, skip, route row, finish list" \
    || bad "fetch_task_report.sh behavioural check failed"
import http.server, json, os, re, socketserver, subprocess, sys, tempfile, threading
d = tempfile.mkdtemp()
pdf = b"%PDF-1.4\n" + b"x" * 4000 + b"\n%%EOF\n"
class Q(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body, code = {"/ok.pdf": (pdf, 200), "/cut.pdf": (pdf[:2000], 200),
                      "/old.pdf": (b"<Error><Code>AccessDenied</Code><Message>Request has expired</Message></Error>", 403)
                      }.get(self.path.split("?")[0], (b"", 404))
        self.send_response(code); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
socketserver.TCPServer.allow_reuse_address = True
srv = socketserver.TCPServer(("127.0.0.1", 0), Q); port = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()
host = f"127.0.0.1:{port}"
sig = "AWSAccessKeyId=AKIATEST&Signature=SECRETSIG%3D&Expires=1"
cd = "response-content-disposition=attachment%3B%20filename%3DPlanGrid_Task_Report_-_Oct_1_2026.pdf"
env = dict(os.environ, TASK_REPORT_TEST_HOST=host)
dest = os.path.join(d, "ws")
def run(*a):
    r = subprocess.run([os.environ.get("SMOKE_BASH") or "bash", "fetch_task_report.sh", "--dest", dest, *a],
                       capture_output=True, text=True, env=env)
    out = r.stdout + r.stderr
    assert "SECRETSIG" not in out, "signature printed:\n" + out
    return r.returncode, out
route = lambda: json.load(open(os.path.join(dest, "task_report_route.json"), encoding="utf-8"))
rc, out = run(f"http://{host}/ok.pdf?{cd}&{sig}", "--staple", "https://app.plangrid.com/projects/u/staple/s")
saved = os.path.join(dest, "PlanGrid Task Report - Oct 1 2026.pdf")
assert rc == 0 and os.path.isfile(saved) and open(saved, "rb").read() == pdf, out
assert route()["status"] == "fetched" and route()["file"] == os.path.basename(saved), route()
rc, out = run(f"http://{host}/ok.pdf?{cd}&{sig}")  # same file again: no "(2)" copy
assert rc == 0 and len([f for f in os.listdir(dest) if f.endswith(".pdf")]) == 1, os.listdir(dest)
rc, out = run(f"http://{host}/old.pdf?{sig}", "--report-name", "PlanGrid Task Report - Oct 2, 2026")
assert rc == 1 and "expired" in out and route()["status"] == "fallback", out
rc, out = run(f"http://{host}/cut.pdf?{sig}", "--report-name", "PlanGrid Task Report - Oct 3, 2026")
assert rc == 1 and "NOT A COMPLETE PDF" in out and not os.path.exists(os.path.join(dest, "PlanGrid Task Report - Oct 3, 2026.pdf")), out
rc, out = run("https://app.plangrid.com/projects/u/staple/s")
assert rc == 2 and "REFUSED" in out, out
env.pop("TASK_REPORT_TEST_HOST")
rc, out = run(f"http://{host}/ok.pdf?{sig}")  # the test host is only allowed when the test says so
assert rc == 2 and "REFUSED" in out, out
rc, out = run("--skipped", "not signed in to PlanGrid", "--report-name", "PlanGrid Task Report - Oct 1, 2026")
assert rc == 0 and route()["status"] == "skipped", out
srv.shutdown()
# run_record.py: the route row, from the record and the PDF the run used
sys.path.insert(0, os.getcwd())
from run_record import task_report_route as trr
assert trr("../PlanGrid Task Report - Oct 1 2026.pdf",
           {"status": "fetched", "file": "PlanGrid Task Report - Oct 1 2026.pdf", "host": "h"}).startswith("browser export (fetched")
assert trr("../X Task Report.pdf", {}) == "on disk"
assert trr(None, {"status": "skipped", "reason": "not signed in"}) == "browser export (skipped: not signed in)"
assert trr(None, {}) == "none"
# finish_list.py: a skipped export names where the report waits in PlanGrid
src = open("finish_list.py", encoding="utf-8").read()
assert "task_report_route_detail" in src and "Tasks > Reports" in src, "finish list does not use the route record"
# run_pipeline.sh: both spellings, and the render-only pickup
rp = open("run_pipeline.sh", encoding="utf-8").read()
assert "*task_report*.pdf" in rp and "arrived after the data steps" in rp, "run_pipeline.sh lost the late Task Report pickup"
PYCHECK

# verify_report.py: the verbatim-note guard matches the label the old block carried
# ("Field engineer's original note:"), not an Editor's Note that mentions "the original note"
"$PY" - <<'PYCHECK' 2>&1 && ok "verify_report.py: verbatim-note guard matches the label only" \
    || bad "verify_report.py verbatim-note guard check failed"
import re
src = open("verify_report.py", encoding="utf-8").read()
m = re.search(r're\.search\(r"(engineer[^"]+)", text, re\.I\)', src)
assert m, "guard not found"
pat = m.group(1)
assert re.search(pat, "Field engineer's original note: \"Up\"", re.I)
assert re.search(pat, "Field engineer\u2019s original note:", re.I)
assert not re.search(pat, "The original note contains a duplicated word", re.I)
PYCHECK

# task_report_filter.py: the task-list url that limits the PlanGrid export to the report's
# pins, from the date part of their created_at (PlanGrid's own date; 00:36 stays on its day)
"$PY" - <<'PYCHECK' 2>&1 && ok "task_report_filter.py: created_after/created_before from the scoped items"     || bad "task_report_filter.py behavioural check failed"
import json, os, subprocess, sys, tempfile
d = tempfile.mkdtemp(); items = os.path.join(d, "items.json")
json.dump([{"number": 59, "created_at": "2026-10-05T17:20:40.654265"}, {"number": 94, "created_at": "2026-10-05T00:36:00.175693"},
           {"number": 60, "created_at": "2026-10-04T16:00:00Z"}, {"number": 61}], open(items, "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "task_report_filter.py", "--project-uid", "u1", "--items", items], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
assert "https://app.plangrid.com/projects/u1/issues/?created_after=2026-10-04&created_before=2026-10-05" in r.stdout, r.stdout
assert "at least 4 filtered tasks" in r.stdout, r.stdout
# 00:36 stays on its own day, as PlanGrid dates it (no UTC-to-local shift)
json.dump([{"number": 1, "created_at": "2026-10-06T00:36:00.175693"}, {"number": 2, "created_at": "2026-10-06T10:51:01"}],
          open(items, "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "task_report_filter.py", "--project-uid", "u1", "--items", items], capture_output=True, text=True)
assert "created_after=2026-10-06&created_before=2026-10-06" in r.stdout, r.stdout
json.dump([{"number": 1}], open(items, "w", encoding="utf-8"))
r = subprocess.run([sys.executable, "task_report_filter.py", "--project-uid", "u1", "--items", items], capture_output=True, text=True)
assert r.returncode != 0 and "Export (All)" in r.stdout + r.stderr, r.stdout + r.stderr
PYCHECK

# No connector: a Task Report PDF alone is the pull. A synthetic export laid out
# as PlanGrid prints one (header band, labelled blocks, a wrapped e-mail, a
# description over two blocks, two photos on the item page and a third on the
# continuation page, field result 2026-10-22) must give every task field, the
# header, and every photo matched to its own caption.
"$PY" - <<'PYCHECK' 2>&1 && ok "Task Report only: task_report_to_pull -> extract_pdf_photos (continuation page) -> adapt" \
    || bad "Task Report only route check failed"
import json, os, subprocess, sys, tempfile
try:
    import pymupdf as f
except ImportError:
    import fitz as f
d = tempfile.mkdtemp(); pdf = os.path.join(d, "PlanGrid Task Report - Oct 22, 2026.pdf"); mcp = os.path.join(d, "plangrid_mcp")
doc = f.open()
def hdr(p):
    p.insert_text((31, 34), "STACK - POR03C - 27073", fontsize=9)
    p.insert_text((31, 46), "4735 Northeast Starr Boulevard, Hillsboro, Oregon", fontsize=7)
    p.insert_text((31, 765), "Prepared by j\n2\nCreated with PlanGrid", fontsize=6)
def photo(p, x, y, color, cap):
    pm = f.Pixmap(f.csRGB, f.IRect(0, 0, 350, 620), False); pm.set_rect(pm.irect, color)
    p.insert_image(f.Rect(x, y, x + 242, y + 176), pixmap=pm)
    for k, t in enumerate((cap, "j o", "Oct 22, 2026 9:09 AM")):
        p.insert_text((x, y + 186 + 11 * k), t, fontsize=7)
p = doc.new_page(); p.insert_text((31, 34), "STACK - POR03C - 27073", fontsize=12)
p.insert_text((31, 300), "Contents\n#317 General.............. 2", fontsize=9)
p = doc.new_page(); hdr(p)
p.insert_text((31, 98), "#317 General", fontsize=12)
p.insert_text((35, 134), "Status\nOpen", fontsize=9)
p.insert_text((219, 134), "Created\nOct 22, 2026 9:05 AM\njoshua.ortega@eplusadvisor\ns.com", fontsize=9)
p.insert_text((402, 134), "Sheet\nT02-01B.1", fontsize=9)
p.insert_text((35, 239), "Description\nHorizontal cabling missing\nbarrel labels.", fontsize=9)
p.insert_text((35, 380), "Clean with a HEPA filter.", fontsize=9)
p.insert_text((31, 410), "Photos", fontsize=10)
photo(p, 37, 420, (200, 30, 30), "Labels 1.6-3"); photo(p, 291, 420, (30, 200, 30), "Labels 1.6")
p = doc.new_page(); hdr(p); photo(p, 37, 78, (30, 30, 200), "Labels 1.6-2")
doc.save(pdf)
r = subprocess.run([sys.executable, "task_report_to_pull.py", pdf, "--out", mcp], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
t = json.load(open(os.path.join(mcp, "tasks.json"), encoding="utf-8"))["tasks"]
assert len(t) == 1 and t[0]["number"] == 317 and t[0]["status"] == "open", t
assert t[0]["created_by"] == "joshua.ortega@eplusadvisors.com" and t[0]["created_at"] == "2026-10-22T09:05:00", t[0]
assert t[0]["description"] == "Horizontal cabling missing barrel labels. Clean with a HEPA filter.", t[0]["description"]
assert t[0]["sheet"]["name"] == "T02-01B.1" and [x["title"] for x in t[0]["photos"]] == ["Labels 1.6-3", "Labels 1.6", "Labels 1.6-2"], t[0]
assert json.load(open(os.path.join(mcp, "project.json"), encoding="utf-8")) == {
    "name": "STACK - POR03C - 27073", "address": "4735 Northeast Starr Boulevard, Hillsboro, Oregon", "source": "task_report_pdf"}
r = subprocess.run([sys.executable, "extract_pdf_photos.py", pdf, "--pull", mcp], capture_output=True, text=True)
assert r.returncode == 0 and "WARNING" not in r.stderr, r.stdout + r.stderr
want = {"Labels 1.6-3": (200, 30, 30), "Labels 1.6": (30, 200, 30), "Labels 1.6-2": (30, 30, 200)}
got = sorted(os.listdir(os.path.join(mcp, "pdf_photos")))
assert len(got) == 3, got
for name in got:
    pm = f.Pixmap(os.path.join(mcp, "pdf_photos", name)); px = pm.pixel(pm.width // 2, pm.height // 2)
    cap = name.split("__", 1)[1][:-4]
    assert all(abs(a - b) < 12 for a, b in zip(px, want[cap])), (name, px)   # each photo carries its own caption
r = subprocess.run([sys.executable, "adapt_mcp_pull.py", "--pull", mcp, "--dest", os.path.join(d, "plangrid_pull")],
                   capture_output=True, text=True)
assert r.returncode == 0 and "0 live originals, 3 from the Task Report PDF" in r.stdout, r.stdout + r.stderr
PYCHECK

# MCP route: the connector carries no address, so the Task Report header gives it
# (--header-only, no tasks.json). A project with no address in PlanGrid prints
# "Prepared by <name>" and the page number under the name, and neither is an
# address (field result 2026-10-29). Pin authors' Mc names keep their capital.
"$PY" - <<'PYCHECK' 2>&1 && ok "Task Report header: --header-only, no address read from 'Prepared by', McGlynn" \
    || bad "Task Report header / name check failed"
import json, os, subprocess, sys, tempfile
try:
    import pymupdf as f
except ImportError:
    import fitz as f
from prefill_config import name_from_email
d = tempfile.mkdtemp()
def report(path, second):
    doc = f.open()
    for _ in range(2):
        p = doc.new_page(); p.insert_text((31, 34), "Project Miner - Operations", fontsize=9)
        p.insert_text((31, 46), second + "\n1", fontsize=7)
    doc.save(path)
for second, want in (("Prepared by Victor Ortega", ""), ("4735 Northeast Starr Boulevard, Hillsboro, Oregon",
                                                         "4735 Northeast Starr Boulevard, Hillsboro, Oregon")):
    pdf, mcp = os.path.join(d, "tr.pdf"), os.path.join(d, "mcp-" + str(len(want)))
    report(pdf, second)
    r = subprocess.run([sys.executable, "task_report_to_pull.py", pdf, "--header-only", "--out", mcp],
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    assert os.listdir(mcp) == ["project.json"], os.listdir(mcp)
    pj = json.load(open(os.path.join(mcp, "project.json"), encoding="utf-8"))
    assert pj["name"] == "Project Miner - Operations" and pj["address"] == want, pj
assert name_from_email("jim.mcglynn@eplusadvisors.com") == "Jim McGlynn"
assert name_from_email("leo.manning@eplusadvisors.com") == "Leo Manning"
assert name_from_email("ed.mack@eplusadvisors.com") == "Ed Mack"
PYCHECK

# No PlanGrid at all: notes and photos give items with Location and no clip
# column, and an empty fill-in report has no clip column either.
if node -e 'require("docx")' >/dev/null 2>&1; then
"$PY" - <<'PYCHECK' 2>&1 && ok "notes report and blank report: Location row, no sheet-clip column, prefill from the project name" \
    || bad "notes / blank report check failed"
import json, os, shutil, subprocess, sys, tempfile, zipfile
from PIL import Image
here = os.getcwd()
assets = next(os.path.join(here, c) for c in ("../template/_pipeline/build/assets", "../build/assets")
              if os.path.isdir(os.path.join(here, c, "logos")))
d = tempfile.mkdtemp(); pipe = os.path.join(d, "_pipeline")
for sub in ("data", "build/thumbs_uniform", "build/sheet_clips_jpg", "scripts"):
    os.makedirs(os.path.join(pipe, sub))
shutil.copytree(assets, os.path.join(pipe, "build", "assets"))
os.makedirs(os.path.join(d, "site"))
Image.new("RGB", (400, 300), (10, 20, 30)).save(os.path.join(d, "site", "IMG_1.jpg"))
json.dump({"output_filename": "N.docx", "master_file": "master_report_items.json", "cover_mode": "none"},
          open(os.path.join(pipe, "build", "report.config.json"), "w"))
json.dump({}, open(os.path.join(pipe, "build", "sheet_clip_dims_jpg.json"), "w"))
json.dump({"items": [{"title": "Missing Cable Labels", "location": "IDF 1, cabinet 1:6", "date": "2026-10-22",
                      "description": "Horizontal cabling is missing barrel labels.", "corrective_action": "Label both ends.",
                      "photos": ["IMG_1.jpg"]},
                     {"title": "Debris in Cabinet", "description": "Debris remains in the cabinet.",
                      "corrective_action": "Clean the cabinet.", "photos": []}]},
          open(os.path.join(pipe, "data", "notes_items.json"), "w"))
r = subprocess.run([sys.executable, os.path.join(here, "notes_to_items.py"), os.path.join(pipe, "data", "notes_items.json"),
                    "--photos", os.path.join(d, "site"), "--pipeline", pipe], capture_output=True, text=True)
assert r.returncode == 0 and "2 item(s), 1 photo(s)" in r.stdout, r.stdout + r.stderr
assert os.path.isfile(os.path.join(d, "notes_photos", "note-1-1__IMG_1.jpg"))
cfg = json.load(open(os.path.join(pipe, "build", "report.config.json")))
assert cfg["sheet_clips"] is False, cfg
r = subprocess.run([sys.executable, os.path.join(here, "prefill_config.py"), "--pipeline", pipe,
                    "--project-name", "STACK - POR03C - 27073"], capture_output=True, text=True)
assert r.returncode == 0 and "STACK   (plangrid project name)" in r.stdout and "27073   (plangrid project name)" in r.stdout, r.stdout
r = subprocess.run([sys.executable, os.path.join(here, "build_master.py"), "--items", os.path.join(pipe, "data", "items.json"),
                    "--drafted", os.path.join(pipe, "data", "drafted_items.json"), "-o",
                    os.path.join(pipe, "build", "master_report_items.json")], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
# run as the render check above does: from scripts/, environment untouched. The sandbox
# resolves docx through its own NODE_PATH; overriding it failed this check on a seat
# (field result 2026-10-29) and sent the model off to npm install by hand.
r = subprocess.run(["node", "gen_report.js", os.path.join(pipe, "build")], capture_output=True, text=True, cwd=here)
assert r.returncode == 0, r.stdout + r.stderr
x = zipfile.ZipFile(os.path.join(pipe, "build", "N.docx")).read("word/document.xml").decode("utf-8")
import re
t = " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", x))
assert "Location" in t and "IDF 1, cabinet 1:6" in t and "Drawing Sheet" not in t and "(no pin clip)" not in t, t[-800:]
assert "Not recorded in PlanGrid" not in t, "a notes item with no location must not mention PlanGrid"
# the blank report: no clip column either
r = subprocess.run([sys.executable, os.path.join(here, "blank_template.py"), "--pages", "1", "--data", os.path.join(pipe, "data")],
                   capture_output=True, text=True)
assert r.returncode == 0 and "no sheet-clip column" in r.stdout, r.stdout + r.stderr
assert json.load(open(os.path.join(pipe, "build", "report.config.json")))["sheet_clips"] is False
PYCHECK
fi

# The reviewer's own cover (cover_mode supplied): the project's profile choice
# beats the template's "template", no cover is written, and the finish list
# asks for none of the cover-only facts.
"$PY" - <<'PYCHECK' 2>&1 && ok "own cover: profile cover_mode kept by prefill, no -Cover.docx, finish list skips cover facts" \
    || bad "own-cover check failed"
import json, os, subprocess, sys, tempfile
here = os.getcwd()
d = tempfile.mkdtemp(); pipe = os.path.join(d, "_pipeline"); pf = os.path.join(d, "project")
for sub in ("data", "build"):
    os.makedirs(os.path.join(pipe, sub))
os.makedirs(pf)
json.dump({"output_filename": "O.docx", "cover_mode": "template"}, open(os.path.join(pipe, "build", "report.config.json"), "w"))
json.dump([{"number": 1, "created_at": "2026-10-23T09:00:00", "created_by": "jim.mcglynn@eplusadvisors.com"}],
          open(os.path.join(pipe, "data", "items.json"), "w"))
json.dump({"cover_mode": "supplied"}, open(os.path.join(pf, "client-profile.json"), "w"))
r = subprocess.run([sys.executable, os.path.join(here, "prefill_config.py"), "--pipeline", pipe, "--project-folder", pf,
                    "--project-name", "Project Miner - Operations"], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
cfg = json.load(open(os.path.join(pipe, "build", "report.config.json")))
assert cfg["cover_mode"] == "supplied" and cfg["fact_sources"]["cover_mode"] == "profile", cfg
r = subprocess.run([sys.executable, os.path.join(here, "fill_cover.py"), os.path.join(pipe, "build")], capture_output=True, text=True)
assert r.returncode == 0 and "not written (cover_mode supplied)" in r.stdout, r.stdout + r.stderr
assert not os.path.exists(os.path.join(pipe, "build", "O-Cover.docx"))
r = subprocess.run([sys.executable, os.path.join(here, "finish_list.py"), "--pipeline", pipe, "--no-docs"], capture_output=True, text=True)
assert r.returncode == 0, r.stdout + r.stderr
fin = json.load(open(os.path.join(pipe, "build", "finish.json")))
blocking = [e["what"] for e in fin["blocking"]]
assert not any(w in blocking for w in ("Site address", "EP project number", "Issuance date",
                                       "Building or area (cover subtitle)", "Inspector (who walked it)")), blocking
assert "Client name" in blocking, blocking          # the footer still carries it
assert any(e["what"] == "Cover" and "blank for your own coversheet" in e["detail"] for e in fin["review"]), fin["review"]
PYCHECK

# PlanGrid's project record rides in the tasks packet (coverage.project, the
# connector since 2026-10-29): its address beats the Task Report header, and its
# project code is the EP number when it is one. An empty record leaves the
# header's address in place.
"$PY" - <<'PYCHECK' 2>&1 && ok "prefill: address and EP number from PlanGrid's project record, header as fallback" \
    || bad "PlanGrid project record prefill check failed"
import json, os, subprocess, sys, tempfile
here = os.getcwd()
def run(project):
    d = tempfile.mkdtemp(); pipe = os.path.join(d, "_pipeline"); mcp = os.path.join(d, "plangrid_mcp")
    for sub in ("data", "build"):
        os.makedirs(os.path.join(pipe, sub))
    os.makedirs(mcp)
    json.dump({"output_filename": "O.docx"}, open(os.path.join(pipe, "build", "report.config.json"), "w"))
    json.dump([{"number": 1, "created_at": "2026-10-23T09:00:00"}], open(os.path.join(pipe, "data", "items.json"), "w"))
    json.dump({"coverage": {"project_uid": "u1", "project": project}, "tasks": []}, open(os.path.join(mcp, "tasks.json"), "w"))
    json.dump({"name": "Project Miner - Operations", "address": "1 Header Way, Mesa, AZ"}, open(os.path.join(mcp, "project.json"), "w"))
    r = subprocess.run([sys.executable, os.path.join(here, "prefill_config.py"), "--pipeline", pipe], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    return json.load(open(os.path.join(pipe, "build", "report.config.json")))
cfg = run({"uid": "u1", "name": "Project Miner - Operations", "custom_id": "27616", "owner": "ACME",
           "address": ["900 Exposition Blvd", "Los Angeles, California 90007"]})
src = cfg["fact_sources"]
assert cfg["site_address"] == ["900 Exposition Blvd", "Los Angeles, California 90007"], cfg["site_address"]
assert (src["site_address"], cfg["ep_project_no"], src["ep_project_no"]) == ("plangrid project", "27616", "plangrid project code"), cfg
assert cfg["cover_title"] == "Project Miner - Operations", cfg["cover_title"]   # the record's name when --project-name is not given
cfg = run({"uid": "u1", "name": "Project Miner - Operations", "custom_id": "MINER-OPS", "owner": None, "address": []})
assert (cfg["site_address"], cfg["fact_sources"]["site_address"]) == (["1 Header Way, Mesa, AZ"], "task report header"), cfg
assert cfg["fact_sources"]["ep_project_no"] == "missing", cfg     # a code that is not an EP number is not used
PYCHECK

# The wording-review preview markup ships with the skill, not the workspace, so
# only assert it when running from a skill checkout.
if [ -d ../templates ]; then
    [ -f ../templates/item-preview.html ] && ok "templates/item-preview.html present" \
        || bad "templates/item-preview.html missing"
fi

# Deps the pipeline cannot run without.
"$PY" -c 'import pymupdf' 2>/dev/null && ok "pymupdf"  || bad "pymupdf not installed (bash scripts/install_deps.sh)"
"$PY" -c 'import PIL'     2>/dev/null && ok "pillow"   || bad "pillow not installed (bash scripts/install_deps.sh)"
"$PY" -c 'import openpyxl' 2>/dev/null && ok "openpyxl" || bad "openpyxl not installed (bash scripts/install_deps.sh)"
node -e 'require("docx")'   2>/dev/null && ok "docx"     || bad "docx not installed (bash scripts/install_deps.sh)"

echo
if [ "$fail" -gt 0 ]; then
    echo "$fail check(s) FAILED"
    exit 1
fi
echo "all checks passed"
