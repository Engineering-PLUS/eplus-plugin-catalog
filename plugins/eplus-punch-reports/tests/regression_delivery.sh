# Render, revise and package checks (0.9.19). Every one reproduces a way a report, a reviewer's
# work or an earlier version was lost or misprinted up to 0.9.18.
# A developer check of its own, not part of smoke_test.sh (users wait for that one on every run):
#     cd skills/punch-report/scripts && bash ../../../tests/regression_delivery.sh
# Needs the plugin checkout, npm's docx, and python's python-docx, pymupdf, Pillow and openpyxl.
if ! type ok >/dev/null 2>&1; then
    set -u
    export PYTHONUTF8=1
    PY=""
    for cand in python3 python; do
        if "$cand" -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then PY="$cand"; break; fi
    done
    fail=0
    ok()   { printf '  [PASS] %s\n' "$1"; }
    bad()  { printf '  [FAIL] %s\n' "$1"; fail=$((fail+1)); }
    export SMOKE_BASH="$(cygpath -w "$BASH" 2>/dev/null || echo "$BASH")"
    trap '[ "$fail" -eq 0 ] && echo "all checks passed" || { echo "$fail check(s) FAILED"; exit 1; }' EXIT
fi
# ------------------------------------------------------------------------------------------

if [ -d ../template/_pipeline ] && node -e 'require("docx")' >/dev/null 2>&1; then
SMOKE_LIB="$(mktemp -d)"
cat > "$SMOKE_LIB/smoke_fixture.py" <<'PYLIB'
"""Fixture workspace for the checks below: a stamped workspace with drafted items, ready to render."""
import json, os, re, subprocess, sys, tempfile, zipfile

HERE = os.getcwd()                                # the scripts/ folder under test
BASH = os.environ.get("SMOKE_BASH") or "bash"
ENV = dict(os.environ, PYTHONUTF8="1", NODE_PATH=os.path.join(HERE, "node_modules"), PIPELINE_BASH=BASH)
for k in ("SCOPE", "TITLE", "CREATED_AFTER", "DROP_PHRASES", "PULL", "TASK_REPORT", "RENDER_ONLY", "KEEP_DELETED"):
    ENV.pop(k, None)


def rd(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def wr(p, s):
    os.makedirs(os.path.dirname(os.path.abspath(p)), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write(s)


def jl(p):
    return json.loads(rd(p))


def jd(p, o):
    wr(p, json.dumps(o, indent=1, ensure_ascii=False))


def photo(path, seed, size=(60, 80)):
    import random
    from PIL import Image
    r = random.Random(seed)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im = Image.new("RGB", (6, 8))
    im.putdata([(r.randrange(256), r.randrange(256), r.randrange(256)) for _ in range(48)])
    im.resize(size, Image.NEAREST).save(path, "JPEG", quality=92)


class WS:
    """A stamped workspace with drafted items, ready for RENDER_ONLY."""

    def __init__(self, n=3, photos=0, root=None, name="ws", project="CTX2", day="2026-08-27", first=1, stamp=True,
                 facts=True):
        self.root = root or tempfile.mkdtemp(prefix="punchb_")
        self.ws = os.path.join(self.root, name)
        self.pipe = os.path.join(self.ws, "_pipeline")
        self.build = os.path.join(self.pipe, "build")
        self.proj = os.path.join(self.root, "Proj")
        os.makedirs(self.proj, exist_ok=True)
        if not stamp:
            return
        r = subprocess.run([BASH, "init_workspace.sh", self.ws], cwd=HERE, capture_output=True, text=True)
        assert r.returncode == 0, r.stdout + r.stderr
        items, drafted = [], []
        for k in range(first, first + n):
            ph = []
            for j in range(photos):
                uid = f"p{k}x{j}"
                src = os.path.join(self.ws, "plangrid_pull", "photos", f"{uid}__{day.replace('-', '')}_10{j:02d}00_photo.jpg")
                photo(src, k * 100 + j)
                photo(os.path.join(self.build, "thumbs_uniform", uid + ".jpg"), k * 100 + j, (700, 933))
                ph.append({"uid": uid, "title": f"{day.replace('-', '')}_10{j:02d}00_photo", "path": src,
                           "captured": f"{day.replace('-', '')}T10{j:02d}00", "photographer": "a@b"})
            items.append({"number": k, "uid": f"{day}-t{k}", "photos": ph, "sheet_name": "T02-01A",
                          "sheet_description": "Plan", "room": "", "status": "open", "created_at": f"{day}T10:00:00",
                          "created_by": "jo.field@eplusadvisors.com", "description": f"note {k}"})
            drafted.append({"number": k, "title": f"Title {k}", "description": f"Condition {k} is open.",
                            "corrective_action": f"Close {k}.", "origin": "authored", "confidence": "high"})
        jd(os.path.join(self.pipe, "data", "items.json"), items)
        self.draft({"items": drafted, "merges": [], "omit": []})
        self.paperwork()
        if facts:
            r = self.py("prefill_config.py", "--project-name", project, "--version", "0.1", "--project-folder", self.proj)
            assert r.returncode == 0, r.stdout + r.stderr

    def paperwork(self):
        for rel, marker in (("_pipeline/PROCESS-LOG.md", "<What was included, what was excluded"),
                            ("_pipeline/PROCESS-LOG.md", "- Tools used and roughly how many calls"),
                            ("_pipeline/ISSUES-LIST.md", "### Item <N> (PlanGrid #<N>)"),
                            ("README.md", "<What this report covers, what was excluded"),
                            ("_pipeline/CLAUDE.md", "<State what was excluded and by whose direction")):
            p = os.path.join(self.ws, rel)
            wr(p, rd(p).replace(marker, "Written for the test."))

    def draft(self, doc=None):
        p = os.path.join(self.pipe, "data", "drafted_items.json")
        if doc is not None:
            jd(p, doc)
        return jl(p)

    def cfg(self, **kw):
        p = os.path.join(self.build, "report.config.json")
        c = jl(p)
        if kw:
            c.update(kw)
            jd(p, c)
        return c

    def master(self):
        return jl(os.path.join(self.build, "master_report_items.json"))

    def py(self, script, *a, **env):
        return subprocess.run([sys.executable, "scripts/" + script, *a], cwd=self.pipe, env=dict(ENV, **env),
                              capture_output=True, text=True, encoding="utf-8", errors="replace")

    def render(self, **env):
        return subprocess.run([BASH, "scripts/run_pipeline.sh"], cwd=self.pipe, env={**ENV, "RENDER_ONLY": "1", **env},
                              capture_output=True, text=True, encoding="utf-8", errors="replace")

    def upd(self, *a, **env):
        return self.py("update_report.py", *a, "--mnt-glob", os.path.join(self.root, "*none*"), **env)

    def deliver(self, *a):
        return self.upd("--deliver", self.proj, *a)

    def docx(self):
        return os.path.join(self.build, self.cfg()["output_filename"])


def doc_xml(path, part="word/document.xml"):
    with zipfile.ZipFile(path) as z:
        return z.read(part).decode("utf-8")


def text_of(path):
    from xml.sax.saxutils import unescape
    return unescape(" ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", doc_xml(path))))


def names(zp):
    with zipfile.ZipFile(zp) as z:
        return sorted(z.namelist())


def pulls(ws, tasks, folder="plangrid_pull"):
    """A pre-exported pull consolidate.py reads: tasks.json with inline photos and sheets."""
    jd(os.path.join(ws, folder, "tasks.json"), tasks)
PYLIB
export PYTHONPATH="$(cygpath -w "$SMOKE_LIB" 2>/dev/null || echo "$SMOKE_LIB")"

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: an import survives every later render (wording, drop, order, added row)" \
    || bad "review sheet import check failed"
from smoke_fixture import *
import shutil, time
from openpyxl import load_workbook
w = WS(3); r = w.render(); assert r.returncode == 0, r.stdout[-2000:] + r.stderr
xl = os.path.join(w.build, "CTX2-Punch-Report-Review.xlsx")
early = os.path.join(w.root, "early.xlsx"); shutil.copyfile(xl, early)      # a second reviewer's copy of the same export
def edit(p, fn):
    wb = load_workbook(p); ws = wb["Punch items"]; fn(ws, [c.value for c in ws[1]]); wb.save(p)
def first(ws, h):
    ws.cell(row=2, column=h.index("Description") + 1, value="REVIEWER WORDING \u2013 cabinets 201\u2013204.")
    ws.cell(row=3, column=1, value="N")
    ws.cell(row=4, column=h.index("Order") + 1, value=5)
    ws.append(["Y", 15, None, "Reviewer row", "Added by the reviewer.", "Fix it."])
edit(xl, first)
r = w.py("review_sheet.py", "import", "build", xl); assert r.returncode == 0, r.stdout + r.stderr
want = [("#3", "Condition 3 is open."), ("#1", "REVIEWER WORDING, cabinets 201-204."), ("R1", "Added by the reviewer.")]
for again in range(2):
    r = w.render(); assert r.returncode == 0 and "all checks passed" in r.stdout, r.stdout[-2500:] + r.stderr
    got = [(m["plangrid_ref"], m["description"]) for m in w.master()]
    assert got == want, got
t = text_of(w.docx()); assert "REVIEWER WORDING" in t and "Added by the reviewer." in t and "Condition 2" not in t, t
assert "R1 carry an empty photo grid" in r.stdout or "R1" in r.stdout, r.stdout[-1500:]     # the finish list survives a row with no pin
# the second reviewer's sheet, exported before all that, changes only what that reviewer changed
edit(early, lambda ws, h: ws.cell(row=4, column=h.index("Title") + 1, value="Second reviewer"))
r = w.py("review_sheet.py", "import", "build", early); assert r.returncode == 0, r.stdout + r.stderr
r = w.render(); assert r.returncode == 0, r.stdout[-2000:]
got = [(m["plangrid_ref"], m["title"], m["description"]) for m in w.master()]
assert got == [("#3", "Second reviewer", want[0][1]), ("#1", "Title 1", want[1][1]), ("R1", "Reviewer row", want[2][1])], got
# an edited sheet nobody imported is set aside by the next render and named, never overwritten
edit(xl, lambda ws, h: ws.cell(row=2, column=h.index("Description") + 1, value="NOT IMPORTED YET."))
r = w.upd("--set", "ep_project_no=27625"); assert r.returncode == 0, r.stdout + r.stderr
kept = [f for f in os.listdir(w.build) if "-Review-edited-" in f]
assert len(kept) == 1 and kept[0] in r.stdout, (kept, r.stdout)
assert "NOT IMPORTED YET." in [c.value for c in load_workbook(os.path.join(w.build, kept[0]))["Punch items"]["E"]]
assert any("never imported" in e["what"] for e in jl(os.path.join(w.build, "finish.json"))["review"])
# a sheet from 0.9.18 has no hidden copy: untouched it is simply replaced, edited it is kept
def bare(p):
    wb = load_workbook(p); wb.remove(wb["_exported"]); wb.save(p)
bare(xl); r = w.upd("--item", "3", "--description", "Reworded by the user."); assert r.returncode == 0, r.stdout + r.stderr
assert len([f for f in os.listdir(w.build) if "-Review-edited-" in f]) == 1, r.stdout
bare(xl); edit(xl, lambda ws, h: ws.cell(row=3, column=h.index("Title") + 1, value="Edited in the old sheet")); r = w.render()
assert len([f for f in os.listdir(w.build) if "-Review-edited-" in f]) == 2, r.stdout[-1500:]
# a copy from when the added row was still in: taking it out elsewhere is not undone and does not crash
stale = os.path.join(w.root, "stale.xlsx"); shutil.copyfile(xl, stale); edit(xl, lambda ws, h: ws.cell(row=4, column=1, value="N"))
for p in (xl, stale):
    r = w.py("review_sheet.py", "import", "build", p); assert r.returncode == 0, r.stdout + r.stderr
assert "R1" in r.stdout and jl(os.path.join(w.pipe, "data", "review_sheet.json"))["added"] == [], r.stdout
# a row that names a pin this report does not have stops the import whole
edit(xl, lambda ws, h: ws.append(["Y", 99, "#77", "X", "Y", "Z"])); before = w.draft()
r = w.py("review_sheet.py", "import", "build", xl)
assert r.returncode != 0 and "#77" in r.stdout + r.stderr and w.draft() == before, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: no version is lost across deliveries, another walk's report stays, Word edits are named" \
    || bad "package.py earlier-versions check failed"
from smoke_fixture import *
import shutil
d = tempfile.mkdtemp(); dest = os.path.join(d, "project"); os.makedirs(dest)
def body(words, comments=0):
    import io
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("word/document.xml", '<w:p><w:r><w:t>Item 1. p. 3</w:t></w:r></w:p><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>'
                   f'<w:r><w:t>{words}</w:t></w:r></w:p>')
    return b.getvalue()
def ws(name, ver, pins, day):
    root = os.path.join(d, name); b = os.path.join(root, "_pipeline", "build"); stem = f"X-Punch-Report-DRAFT-v{ver}"
    jd(os.path.join(root, "_pipeline", "data", "items.json"), [{"number": n, "created_at": day, "photos": []} for n in pins])
    jd(os.path.join(root, "_pipeline", "data", "drafted_items.json"), {"items": [{"number": n} for n in pins]})
    jd(os.path.join(b, "master_report_items.json"), [{"plangrid_ref": f"#{n}", "created_at": day} for n in pins])
    jd(os.path.join(b, "report.config.json"), {"output_filename": stem + ".docx"})
    for tail in (".docx", "-Cover.docx"):
        with open(os.path.join(b, stem + tail), "wb") as f: f.write(body(f"{name} {ver} {tail}"))
    return root
def pkg(root, *a):
    r = subprocess.run([sys.executable, "package.py", root, dest, *a], capture_output=True, text=True); assert r.returncode == 0, r.stdout + r.stderr
    return r.stdout
prev = lambda ver: {n.split("/", 1)[1]: 1 for n in names(os.path.join(dest, f"X-Punch-Report-DRAFT-v{ver}.zip")) if n.startswith("previous-versions/X")}
day = "2026-08-27T10:00:00"
for v in ("0.1", "0.2", "0.3"):
    w = ws("walk1", v, [1, 2], day); pkg(w)
assert sorted(os.listdir(dest)) == [f"X-Punch-Report-DRAFT-v0.3{t}" for t in ("-Cover.docx", ".docx", ".zip")], os.listdir(dest)
both = {f"X-Punch-Report-DRAFT-v{v}{t}" for v in ("0.1", "0.2") for t in (".docx", "-Cover.docx")}
assert set(prev("0.3")) == both, prev("0.3")
pkg(w, "--replace"); assert set(prev("0.3")) == both, ("--replace", prev("0.3"))
# a fresh workspace restored from v0.3 and delivered into another, empty folder still carries them
with zipfile.ZipFile(os.path.join(dest, "X-Punch-Report-DRAFT-v0.3.zip")) as z: z.extractall(os.path.join(d, "restored"))
keep, dest = dest, os.path.join(d, "elsewhere"); os.makedirs(dest); pkg(os.path.join(d, "restored")); assert set(prev("0.3")) == both, prev("0.3"); dest = keep
# --prune on a package made by 0.9.18: it lists v0.2's package, which alone still holds v0.1
was, dest = dest, os.path.join(d, "older"); os.makedirs(dest)
with zipfile.ZipFile(os.path.join(dest, "X-Punch-Report-DRAFT-v0.2.zip"), "w") as z: z.writestr("previous-versions/X-Punch-Report-DRAFT-v0.1.docx", "v0.1")
with zipfile.ZipFile(os.path.join(dest, "X-Punch-Report-DRAFT-v0.3.zip"), "w") as z: z.writestr("previous-versions/SUPERSEDED.txt", "X-Punch-Report-DRAFT-v0.2.zip")
subprocess.run([sys.executable, "package.py", "--prune", dest], capture_output=True); assert len(os.listdir(dest)) == 2, "the only holder of v0.1 was deleted"; dest = was
# a second walk, other pins: walk 1's report, cover and package are not touched
out = pkg(ws("walk2", "0.4", [40, 41], "2026-10-05T09:00:00"))
assert "another walk" in out and len(os.listdir(dest)) == 6, out
# numbers alone do not make it the same walk: notes reports count from 1 every time
out = pkg(ws("walk3", "0.5", [1, 2], "2026-11-20T09:00:00"))
assert "X-Punch-Report-DRAFT-v0.3.zip" in os.listdir(dest) and "X-Punch-Report-DRAFT-v0.4.docx" in os.listdir(dest), os.listdir(dest)
# narrowing the scope of a report keeps the drafts, so it is still the same report
w = ws("walk3", "0.6", [1, 2], "2026-11-20T09:00:00"); p = os.path.join(w, "_pipeline", "data", "items.json"); jd(p, jl(p)[:1])
# v0.5 is edited in Word meanwhile: named, and the edited file itself goes along
with open(os.path.join(dest, "X-Punch-Report-DRAFT-v0.5.docx"), "wb") as f: f.write(body("walk3 0.5 EDITED"))
out = pkg(w); assert "X-Punch-Report-DRAFT-v0.5.docx was edited after it was delivered" in out, out
assert "X-Punch-Report-DRAFT-v0.5.zip" not in os.listdir(dest), os.listdir(dest)
with zipfile.ZipFile(os.path.join(dest, "X-Punch-Report-DRAFT-v0.6.zip")) as z:
    with zipfile.ZipFile(z.open("previous-versions/X-Punch-Report-DRAFT-v0.5.docx")) as y: assert b"EDITED" in y.read("word/document.xml")
# only saved again by Word (new contents page numbers, other bytes): not called edited
p = os.path.join(dest, "X-Punch-Report-DRAFT-v0.6.docx")
with open(p, "rb") as f: b = f.read()
with zipfile.ZipFile(__import__("io").BytesIO(b)) as z: x = z.read("word/document.xml").decode().replace("p. 3", "p. 4")
with zipfile.ZipFile(p, "w") as z: z.writestr("word/document.xml", x)
out = pkg(ws("walk3", "0.7", [1, 2], "2026-11-20T09:00:00")); assert "was edited" not in out, out
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: delivers the rendered report and its own PDF, never a stray file or a stale cover" \
    || bad "package.py deliverable check failed"
from smoke_fixture import *
import time
d = tempfile.mkdtemp(); ws = os.path.join(d, "ws"); dest = os.path.join(d, "p"); os.makedirs(dest); b = os.path.join(ws, "_pipeline", "build")
def put(p, s="x"): wr(p, s)
def pkg(*a):
    r = subprocess.run([sys.executable, "package.py", ws, dest, *a], capture_output=True, text=True); assert r.returncode == 0, r.stdout + r.stderr
    return r.stdout
for v in ("0.1", "0.2"):
    jd(os.path.join(b, "report.config.json"), {"output_filename": f"X-DRAFT-v{v}.docx"})
    put(os.path.join(b, f"X-DRAFT-v{v}.docx")); put(os.path.join(b, f"X-DRAFT-v{v}-Cover.docx"), "cover " + v); put(os.path.join(b, f"X-DRAFT-v{v}-convenience.pdf"))
    if v == "0.1":
        put(os.path.join(dest, "X-DRAFT-v0.1.pdf"), "the user's own Word export"); time.sleep(1.1); put(os.path.join(ws, "X reviewed by JM.docx"), "newer")
    pkg("--pdf")
got = sorted(os.listdir(dest))
assert got == ["X-DRAFT-v0.1.pdf", "X-DRAFT-v0.2-Cover.docx", "X-DRAFT-v0.2-convenience.pdf", "X-DRAFT-v0.2.docx", "X-DRAFT-v0.2.zip"], got
inner = names(os.path.join(dest, "X-DRAFT-v0.2.zip"))
assert "previous-versions/X-DRAFT-v0.1-convenience.pdf" in inner and "_pipeline/build/X-DRAFT-v0.1-convenience.pdf" not in inner, inner
# a PDF of another version is never delivered as this one's
jd(os.path.join(b, "report.config.json"), {"output_filename": "X-DRAFT-v0.3.docx"}); put(os.path.join(b, "X-DRAFT-v0.3.docx")); put(os.path.join(b, "X-DRAFT-v0.3-Cover.docx"), "cover 0.3")
put(os.path.join(dest, "X-DRAFT-v0.3-Cover.docx"), "stale cover")
out = pkg("--pdf"); assert "holds no PDF of X-DRAFT-v0.3.docx" in out, out
assert "X-DRAFT-v0.3-2.docx" in os.listdir(dest) and rd(os.path.join(dest, "X-DRAFT-v0.3-2-Cover.docx")) == "cover 0.3", os.listdir(dest)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "import_reviewed_docx.py: merges the reviewer's wording into the drafts and loses nothing" \
    || bad "reviewed .docx import check failed"
from smoke_fixture import *
import docx, shutil
w = WS(2, photos=1)
p = os.path.join(w.pipe, "data", "items.json"); items = jl(p)
items += [dict(items[0], number=n, uid=f"t{n}", photos=[]) for n in (3, 9)]; jd(p, items)
d = w.draft(); one = d["items"][0]; one["editor_note"] = "Confirm the rack."
d["items"] += [dict(one, number=3, title="Title 3", description="Condition 3 is open."), dict(one, number=9, title="T9")]
d["omit"] = [9]; w.draft(d)
r = w.render(); assert r.returncode == 0, r.stdout[-2500:] + r.stderr
rev = os.path.join(w.root, "reviewed.docx"); shutil.copyfile(w.docx(), rev); doc = docx.Document(rev); ps = doc.paragraphs
i = next(i for i, q in enumerate(ps) if q.text == "Condition 1 is open."); ps[i].runs[0].text = "Rack A & B doors are open."
ps[i + 1].insert_paragraph_before("Second paragraph.")
next(q for q in ps if q.text == "Condition 3 is open.").runs[0].text = "Box 3 has no cover."
doc.save(rev)
r = w.py("import_reviewed_docx.py", rev); assert r.returncode == 0, r.stdout + r.stderr
got = w.draft(); by = {e["number"]: e for e in got["items"]}
assert sorted(by) == [1, 2, 3, 9] and got["omit"] == [9], got
assert by[1]["description"] == "Rack A & B doors are open.\nSecond paragraph." and by[1]["editor_note"] == "Confirm the rack.", by[1]
assert by[3]["description"] == "Box 3 has no cover." and by[3]["origin"] == "reviewer_final", by[3]     # no photo: matched by title
assert any(f.startswith("drafted_items.json.") and f.endswith(".bak.json") for f in os.listdir(os.path.join(w.pipe, "data")))
r = w.render(); assert r.returncode == 0 and "Box 3 has no cover." in text_of(w.docx()), r.stdout[-2000:]
# the line break is a line break in Word, and importing the result again changes nothing
assert re.search(r"doors are open\.</w:t></w:r><w:r>(?:(?!</w:r>).)*<w:br/>", doc_xml(w.docx())), "the second paragraph lost its line"
before = w.draft(); r = w.py("import_reviewed_docx.py", w.docx()); assert "wording changed: none" in r.stdout and w.draft()["items"][0]["description"] == before["items"][0]["description"], r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "scope: one changed rule keeps the others, the record says what was filtered, a pull folder may hold spaces" \
    || bad "scope rules check failed"
from smoke_fixture import *
w = WS(3)
T = lambda n, title, desc: {"number": n, "uid": f"t{n}", "title": title, "description": desc, "created_at": "2026-08-27T10:00:00"}
pulls(w.ws, [T(1, "Visit 1", "old pin"), T(2, "Visit 2", "pin two"), T(3, "Visit 2", "Observation only for record")], "CTX2 O'Hare Pull")
have = lambda: [i["number"] for i in jl(os.path.join(w.pipe, "data", "items.json"))]
r = w.render(RENDER_ONLY="", TITLE="Visit 2"); assert r.returncode == 0 and have() == [2, 3], r.stdout + r.stderr
r = w.upd("--drop-phrases", "Observation only for record"); assert r.returncode == 0, r.stdout + r.stderr
assert have() == [2] and "scope kept   : TITLE=Visit 2" in r.stdout, (have(), r.stdout)
rules = lambda: jl(os.path.join(w.build, "run.json"))["scope_rules"]
assert rules() == {"TITLE": "Visit 2", "DROP_PHRASES": "observation only for record"} or rules() == {"TITLE": "Visit 2", "DROP_PHRASES": "Observation only for record"}, rules()
r = w.render(); assert rules()["TITLE"] == "Visit 2", rules()                      # a re-render keeps the record
r = w.upd("--title-filter", ""); assert r.returncode == 0 and have() == [1, 2], (have(), r.stdout + r.stderr)
r = w.render(RENDER_ONLY=""); assert have() == [1, 2, 3] and rules() == {}, (have(), rules())   # the whole pull is recorded as such
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "prefill --force: the first source that states a fact wins, and no fact on record is blanked" \
    || bad "prefill --force check failed"
from smoke_fixture import *
w = WS(1, facts=False); p = os.path.join(w.ws, "client-profile.json"); prof = jl(p)
prof.update(client_display_name="ServerFarm", site_address=["1 Main St,", "Houston, TX"]); jd(p, prof)
jd(os.path.join(w.ws, "plangrid_mcp", "tasks.json"), [])                             # a bare list is a supported packet
for a in ([], ["--force"]):
    r = w.py("prefill_config.py", "--project-name", "SF - CTX2 - 27625", *a); assert r.returncode == 0, r.stdout + r.stderr
    c = w.cfg(); assert (c["client_display_name"], c["site_address"], c["ep_project_no"]) == ("ServerFarm", ["1 Main St,", "Houston, TX"], "27625"), (a, c)
jd(p, {}); r = w.py("prefill_config.py", "--force"); assert w.cfg()["client_display_name"] == "ServerFarm" and w.cfg()["cover_title"], w.cfg()
# a folder with two clients' packages: this project's own package supplies the profile
for stem, who in (("CTX2-Punch-Report-DRAFT-v0.1", "Right Client"), ("OTHER-Punch-Report-DRAFT-v0.9", "Someone Else")):
    with zipfile.ZipFile(os.path.join(w.proj, stem + ".zip"), "w") as z: z.writestr("client-profile.json", json.dumps({"client_display_name": who}))
w = WS(1, root=w.root, name="two", facts=False); r = w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)
assert w.cfg()["client_display_name"] == "Right Client", r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py: a person's sentence keeps its ranges and never dead-ends on another field; odd input is named" \
    || bad "update_report.py edit check failed"
from smoke_fixture import *
w = WS(2); d = w.draft(); d["items"][0].update(title="Cabinet \u2013 Row 2", corrective_action="install the panel."); w.draft(d)
r = w.upd("--item", "1", "--description", "Cabinets 201\u2013204 are open - - see plan."); assert r.returncode == 0, r.stdout + r.stderr
m = w.master()[0]; assert (m["title"], m["description"], m["corrective_action"]) == ("Cabinet, Row 2", "Cabinets 201-204 are open, see plan.", "Install the panel."), m
jd(os.path.join(w.build, "_scratch", "e.json"), {"items": [{"number": 2, "title": "From a drafts file"}]})
r = w.upd("--edits", "build/_scratch/e.json", "--no-render"); assert r.returncode == 0 and w.draft()["items"][1]["title"] == "From a drafts file", r.stdout + r.stderr
jd(os.path.join(w.build, "_scratch", "e.json"), ["x"]); r = w.upd("--edits", "build/_scratch/e.json", "--no-render"); assert r.returncode != 0 and "Traceback" not in r.stderr, r.stderr
r = w.upd("--drop", "2,99", "--no-render"); assert w.draft()["omit"] == [2] and "#99 is not a PlanGrid number" in r.stdout and "drop #2\n" in r.stdout, r.stdout
# a near miss the user already dropped is no longer asked about
jd(os.path.join(w.pipe, "data", "triage.json"), {"near_miss": [[2, "Observation only"]], "possible_duplicates": [[1, 2]]})
r = w.render(); assert r.returncode == 0, r.stdout[-2000:]
assert not [e for e in jl(os.path.join(w.build, "finish.json"))["review"] if "#2" in e["detail"]], r.stdout[-1500:]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "notes report with no walk date: delivers with the date on the finish list, never a file name as the date" \
    || bad "undated notes report check failed"
from smoke_fixture import *
w = WS(1); ph = os.path.join(w.root, "np"); photo(os.path.join(ph, "IMG_0042.jpg"), 5, (600, 800))
jd(os.path.join(w.pipe, "data", "notes_items.json"), [{"title": "Open box", "description": "The box is open.", "location": "MMR-A", "date": "", "photos": ["IMG_0042.jpg"]}])
r = w.py("notes_to_items.py", "data/notes_items.json", "--photos", ph); assert r.returncode == 0, r.stdout + r.stderr
w.cfg(inspection_date="")
r = w.render(); assert r.returncode == 0 and "all checks passed" in r.stdout, r.stdout[-2500:] + r.stderr
assert "Walk date" in [e["what"] for e in jl(os.path.join(w.build, "finish.json"))["blocking"]] and "Date Recorded N/A" in re.sub(r"\s+", " ", text_of(w.docx()))
r = w.upd("--set", "inspection_date=2026-09-01"); assert r.returncode == 0 and "Date Recorded 09/01/2026" in re.sub(r"\s+", " ", text_of(w.docx())), r.stdout + r.stderr
# a PlanGrid item without its date is still a broken pull
w = WS(1); p = os.path.join(w.pipe, "data", "items.json"); it = jl(p); it[0]["created_at"] = None; jd(p, it)
r = w.render(); assert r.returncode != 0 and "every item carries a pin date" in r.stdout, r.stdout[-1500:]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "render: no empty table, photos keep their shape, lost photos and stale clips are handled, '&' and short numbers verify" \
    || bad "render edge cases check failed"
from smoke_fixture import *
w = WS(3, photos=3); p = os.path.join(w.pipe, "data", "items.json"); d = w.draft()
d["items"][0].update(description="Cabinet 127625 is open along the row. " * 34, editor_note="Check. " * 60); w.draft(d)
photo(os.path.join(w.build, "thumbs_uniform", "p2x0.jpg"), 7, (933, 700)); os.remove(os.path.join(w.build, "thumbs_uniform", "p3x1.jpg"))
photo(os.path.join(w.build, "sheet_clips_jpg", "item_2.jpg"), 3, (900, 450)); jd(os.path.join(w.build, "sheet_clip_dims_jpg.json"), {"item_7.jpg": [800, 800]})
w.cfg(cover_subtitle="Data Hall 1 & 2", ep_project_no="27625", visit_breaks=[{"before": 1, "title": "Phase A & B"}])
r = w.render(); assert r.returncode == 0 and "all checks passed" in r.stdout, r.stdout[-3000:] + r.stderr
x = doc_xml(w.docx()); tables = re.findall(r"<w:tbl>(?:(?!<w:tbl>).)*?</w:tbl>", x, re.S)
assert tables and all("<w:tr>" in t for t in tables), "a table with no rows"
sizes = {(int(a), int(b)) for a, b in re.findall(r'<wp:extent cx="(\d+)" cy="(\d+)"', x)}
assert any(abs(a / b - 933 / 700) < 0.02 for a, b in sizes) and not any(a / b > 1.9 for a, b in sizes), sizes     # landscape kept, stale 2:1 clip not drawn
assert text_of(w.docx()).count("(no pin clip)") == 3
assert "#3 p3x1.jpg" in r.stdout and "Photos that could not be placed" in [e["what"] for e in jl(os.path.join(w.build, "finish.json"))["blocking"]], r.stdout[-2500:]
# a body that really lost a picture fails the photo check
import shutil
with zipfile.ZipFile(w.docx()) as z: parts = {n: z.read(n) for n in z.namelist()}
parts["word/document.xml"] = re.sub(rb"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", b"", parts["word/document.xml"], count=1, flags=re.S)
cut = os.path.join(w.build, "cut.docx")
with zipfile.ZipFile(cut, "w") as z:
    for n, b in parts.items(): z.writestr(n, b)
r = w.py("verify_report.py", cut, "build/master_report_items.json"); assert "[FAIL] all photos embedded" in r.stdout, r.stdout
# by_date with an undated first item: the renderer and the verifier count the same sections
w = WS(3); jd(os.path.join(w.build, "master_report_items.json"), [])
m = [{"display_number": i + 1, "plangrid_ref": f"#{i + 1}", "title": "T", "description": "D.", "corrective_action": "C.", "sheet_display": "S", "date_recorded": x, "photo_paths": [], "photo_titles": []} for i, x in enumerate((None, "08/27/2026", "08/27/2026"))]
jd(os.path.join(w.build, "master_report_items.json"), m); jd(os.path.join(w.build, "sheet_clip_dims_jpg.json"), {}); w.cfg(visit_sections="by_date")
subprocess.run(["node", "scripts/gen_report.js", "build"], cwd=w.pipe, env=ENV, check=True, capture_output=True)
r = w.py("verify_report.py", w.docx(), "build/master_report_items.json"); assert "[PASS] 5 PAGEREF fields present" in r.stdout and "[PASS] visit section present: Site Visit 1, date not recorded" in r.stdout, r.stdout
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "paperwork follows the version, the file name and the report's own counts on every revision" \
    || bad "paperwork refresh check failed"
from smoke_fixture import *
w = WS(3); it = os.path.join(w.pipe, "data", "items.json"); master = [{"plangrid_ref": f"#{n}", "photo_paths": []} for n in (1, 2)]
jd(os.path.join(w.build, "master_report_items.json"), master)
for v in ("0.1", "0.2", "0.10"):
    for f in os.listdir(w.build):
        if f.endswith(".docx"): os.remove(os.path.join(w.build, f))
    wr(os.path.join(w.build, f"CTX2-Punch-Report-DRAFT-v{v}.docx"), "x"); r = w.py("run_record.py"); assert r.returncode == 0, r.stderr
    for f in ("ISSUES-LIST.md", "PROCESS-LOG.md", "LESSONS-LEARNED.md"):
        assert rd(os.path.join(w.pipe, f)).splitlines()[0].endswith(f"CTX2 v{v}"), (v, f, rd(os.path.join(w.pipe, f)).splitlines()[0])
    readme = rd(os.path.join(w.ws, "README.md")); assert set(re.findall(r"CTX2-Punch-Report-DRAFT-v([\d.]+)\.docx", readme)) == {v} and "**The draft.** 2 items, 0 photos" in readme, (v, readme[:700])
assert "### Round 1, <date>" in rd(os.path.join(w.pipe, "PROCESS-LOG.md")), "the walk date became the review round's date"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "finish list: unreadable photos, photos and pins that never arrived, and shared numbers reach the user" \
    || bad "finish list check for lost photos and pins failed"
from smoke_fixture import *
w = WS(3); it = os.path.join(w.pipe, "data", "items.json"); items = jl(it); items[0]["photos_unreadable"] = ["IMG_0104.heic"]; jd(it, items)
jd(os.path.join(w.build, "master_report_items.json"), [{"plangrid_ref": f"#{n}", "photo_paths": []} for n in (1, 2, 3)])
jd(os.path.join(w.pipe, "data", "triage.json"), {"missing_photos": [[2, "uid9"], [77, "gone"]], "not_in_pull": [13, 14], "shared_numbers": [3]})
r = w.py("finish_list.py"); assert r.returncode == 0, r.stdout + r.stderr
f = jl(os.path.join(w.build, "finish.json")); got = {e["what"]: e["detail"] for e in f["blocking"] + f["review"]}
assert "#1 IMG_0104.heic" in got["Photos that could not be read"] and "#2 " in got["Photos missing from the pull"] and "77" not in got["Photos missing from the pull"], got
assert "#13, #14" in got["Pins you asked for that are not here"] and "#3" in got["Two PlanGrid tasks with one number"], got
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "cover, staple, PDF and file-name guards: a failed step never replaces a good file" \
    || bad "cover/staple/export guard check failed"
from smoke_fixture import *
import pymupdf
sys.path.insert(0, HERE)
w = WS(2, facts=False); r = w.render(); assert r.returncode != 0 and "prefill_config.py" in r.stderr, r.stdout[-800:] + r.stderr     # never "<PROJECT>-..."
w.py("prefill_config.py", "--project-name", "CTX2", "--version", "0.1"); w.cfg(visit_breaks=[{"before": 2, "title": "Visit 2"}])
r = w.render(); assert r.returncode == 0, r.stdout[-2000:] + r.stderr
p = os.path.join(w.pipe, "covers", "default.json"); s = jl(p); s["fields"]["address_1"] = "no such text"; jd(p, s)
cover = w.docx()[:-5] + "-Cover.docx"
with open(cover, "rb") as f: good = f.read()
w.cfg(ep_project_no="99999"); r = w.py("fill_cover.py", "build"); assert r.returncode == 1, r.stdout
with open(cover, "rb") as f: assert f.read() == good, "a failed fill replaced the good cover"
assert not [f for f in os.listdir(w.build) if f.endswith(".part")]
def pdf(name, *pages):
    d = pymupdf.open()
    for t in pages: d.new_page().insert_text((72, 72), t)
    d.save(os.path.join(w.root, name)); return os.path.join(w.root, name)
c = pdf("c.pdf", "COVER"); run = lambda b, *a: subprocess.run([sys.executable, "staple_pdf.py", c, b, *a], capture_output=True, text=True)
b = pdf("toc.pdf", "Table of Contents", "Item 1."); r = run(b); assert r.returncode != 0 and "--keep-body-page-1" in r.stderr, r.stdout + r.stderr
assert run(b, "--keep-body-page-1").returncode == 0 and run(pdf("blank.pdf", "", "Table of Contents")).returncode == 0
import export_pdf
b = pdf("long.pdf", "", "Table of Contents\nItem 1.  First\np. 4", "Item 2.  Second\np. 5", "Item 1. First\nItem Description\nx", "Visit 2\nItem 2. Second\nItem Description\nx")
pages, total = export_pdf.page_map(b); assert pages == {1: 4, 2: 5}, pages
filled, missing = export_pdf.patch_docx(w.docx(), b + ".docx", pages); assert filled == 3 and not missing, (filled, missing)
assert re.search(r" PAGEREF visit1 \\h </w:instrText></w:r>(?:(?!PAGEREF).)*<w:t>5</w:t>", doc_xml(b + ".docx"), re.S), "the visit title has no page number"
PYCHECK
else
    echo "  [SKIP] render, revise and package checks: needs the plugin checkout and the docx package"
fi
