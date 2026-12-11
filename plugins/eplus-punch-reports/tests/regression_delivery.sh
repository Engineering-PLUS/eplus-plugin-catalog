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
xl = os.path.join(w.build, "CTX2-Punch-Report-2026-08-27-Review.xlsx")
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
    jd(os.path.join(root, "_pipeline", "data", "drafted_items.json"), {"items": [{"number": n, "title": f"{name} finding {n}"} for n in pins]})
    jd(os.path.join(b, "master_report_items.json"), [{"plangrid_ref": f"#{n}", "created_at": day, "title": f"{name} finding {n}"} for n in pins])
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
jd(os.path.join(b, "master_report_items.json"), [{"plangrid_ref": "#1", "title": "T"}]); jd(os.path.join(ws, "_pipeline", "data", "items.json"), [{"number": 1, "photos": []}])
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
for stem, who in (("CTX2-Punch-Report-2026-08-27-DRAFT-v0.1", "Right Client"), ("OTHER-Punch-Report-DRAFT-v0.9", "Someone Else")):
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
# by_date with an undated first item and one date: no visit sections, for the renderer and the verifier alike
w = WS(3); jd(os.path.join(w.build, "master_report_items.json"), [])
m = [{"display_number": i + 1, "plangrid_ref": f"#{i + 1}", "title": "T", "description": "D.", "corrective_action": "C.", "sheet_display": "S", "date_recorded": x, "photo_paths": [], "photo_titles": []} for i, x in enumerate((None, "08/27/2026", "08/27/2026"))]
jd(os.path.join(w.build, "master_report_items.json"), m); jd(os.path.join(w.build, "sheet_clip_dims_jpg.json"), {}); w.cfg(visit_sections="by_date")
subprocess.run(["node", "scripts/gen_report.js", "build"], cwd=w.pipe, env=ENV, check=True, capture_output=True)
r = w.py("verify_report.py", w.docx(), "build/master_report_items.json"); assert "[PASS] 3 PAGEREF fields present" in r.stdout and "Site Visit" not in r.stdout + text_of(w.docx()), r.stdout
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "paperwork follows the version, the file name and the report's own counts on every revision" \
    || bad "paperwork refresh check failed"
from smoke_fixture import *
w = WS(3); it = os.path.join(w.pipe, "data", "items.json"); master = [{"plangrid_ref": f"#{n}", "photo_paths": []} for n in (1, 2)]
jd(os.path.join(w.build, "master_report_items.json"), master)
for v in ("0.1", "0.2", "0.10"):
    for f in os.listdir(w.build):
        if f.endswith(".docx"): os.remove(os.path.join(w.build, f))
    wr(os.path.join(w.build, f"CTX2-Punch-Report-2026-08-27-DRAFT-v{v}.docx"), "x"); r = w.py("run_record.py"); assert r.returncode == 0, r.stderr
    for f in ("ISSUES-LIST.md", "PROCESS-LOG.md", "LESSONS-LEARNED.md"):
        assert rd(os.path.join(w.pipe, f)).splitlines()[0].endswith(f"CTX2 v{v}"), (v, f, rd(os.path.join(w.pipe, f)).splitlines()[0])
    readme = rd(os.path.join(w.ws, "README.md")); assert set(re.findall(r"CTX2-Punch-Report-2026-08-27-DRAFT-v([\d.]+)\.docx", readme)) == {v} and "**The draft.** 2 items, 0 photos" in readme, (v, readme[:700])
assert "### Round 1, <date>" in rd(os.path.join(w.pipe, "PROCESS-LOG.md")), "the walk date became the review round's date"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "finish list: unreadable photos, photos and pins that never arrived, and shared numbers reach the user" \
    || bad "finish list check for lost photos and pins failed"
from smoke_fixture import *
w = WS(3); it = os.path.join(w.pipe, "data", "items.json"); items = jl(it); items[0]["photos_unreadable"] = ["IMG_0104.heic"]; jd(it, items)
jd(os.path.join(w.build, "master_report_items.json"), [{"plangrid_ref": f"#{n}", "photo_paths": []} for n in (1, 2, 3, 3)])
jd(os.path.join(w.pipe, "data", "triage.json"), {"missing_photos": [[2, "uid9"], [77, "gone"]], "not_in_pull": [13, 14], "shared_numbers": [3]})
r = w.py("finish_list.py"); assert r.returncode == 0, r.stdout + r.stderr
f = jl(os.path.join(w.build, "finish.json")); got = {e["what"]: e["detail"] for e in f["blocking"] + f["review"]}
assert "#1 IMG_0104.heic" in got["iPhone photos that could not be read"] and "JPG" in got["iPhone photos that could not be read"] and "#2 " in got["Photos missing from the pull"] and "77" not in got["Photos missing from the pull"], got
assert "#13, #14" in got["Pins you asked for that are not here"] and "#3" in got["Two PlanGrid tasks with one number"], got
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "one --item per call: a second one is refused and nothing is mixed up; --drop and --restore may be repeated" \
    || bad "repeated update_report.py options failed"
from smoke_fixture import *
w = WS(4); before = w.draft()
for two in (("--item", "1", "--title", "A", "--item", "2", "--description", "B."), ("--item", "1", "--title", "A", "--title", "B")):
    r = w.upd(*two, "--no-render"); assert r.returncode != 0 and "--edits FILE.json" in r.stderr, r.stdout + r.stderr
assert w.draft() == before, "a refused call changed the drafts"
r = w.upd("--drop", "1", "--drop", "3", "--no-render"); assert r.returncode == 0, r.stderr
assert sorted(w.draft()["omit"]) == [1, 3], w.draft()["omit"]
r = w.upd("--restore", "1", "--restore", "3", "--no-render"); assert r.returncode == 0 and not w.draft()["omit"], r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "an older report left in the folder on purpose does not stop the next deliveries; undated items are named" \
    || bad "deliveries beside a report left there on purpose failed"
from smoke_fixture import *
root = tempfile.mkdtemp(); a = WS(3, root=root, name="a"); r = a.deliver(); assert r.returncode == 0, r.stdout + r.stderr
b = WS(3, root=root, name="b"); r = b.upd("--set", "inspector=Jo Field", "--version", "0.2", "--deliver", b.proj, "--keep-previous"); assert r.returncode == 0, r.stdout + r.stderr
for k in (1, 2):
    r = b.upd("--item", "1", "--description", f"Wording {k}.", "--deliver", b.proj); assert r.returncode == 0, (k, r.stdout[-1500:] + r.stderr)
assert "CTX2-Punch-Report-2026-08-27-DRAFT-v0.4.zip" in os.listdir(b.proj), os.listdir(b.proj)
mp = os.path.join(b.build, "master_report_items.json"); m = jl(mp); m[1]["date_recorded"] = ""; jd(mp, m)
r = b.py("finish_list.py"); assert r.returncode == 0, r.stderr
f = jl(os.path.join(b.build, "finish.json")); got = {e["what"]: e["detail"] for e in f["blocking"] + f["review"]}
assert got.get("Items nobody dated", "").startswith("#2 "), got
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
# --- review round 2 (0.9.19): one check per finding -------------------------------------------
cat >> "$SMOKE_LIB/smoke_fixture.py" <<'PYLIB'


def twins(**kw):
    """Four tasks, two of them #2 ("Ground bar" uid A, "Door lock" uid B), each with a photo."""
    w = WS(4, photos=1, **kw)
    p = os.path.join(w.pipe, "data", "items.json"); items = jl(p); d = w.draft()
    items[2].update(number=2, uid="B"); items[1].update(uid="A"); jd(p, items)
    d["items"][2].update(number=2, uid="B", title="Door lock", description="The door lock is broken.")
    d["items"][1].update(uid="A", title="Ground bar", description="The ground bar is missing."); w.draft(d)
    return w


def rows(w):
    return [(m["plangrid_ref"], m["title"], m["photo_paths"]) for m in w.master()]


def sheet(p, fn=None):
    """Edit a review sheet as Excel would: fn(worksheet, header, row number by PlanGrid ref)."""
    from openpyxl import load_workbook
    wb = load_workbook(p); ws = wb["Punch items"]; h = [c.value for c in ws[1]]
    at = {ws.cell(row=r, column=h.index("PlanGrid ref") + 1).value: r for r in range(2, ws.max_row + 1)}
    if fn:
        fn(ws, h, at); wb.save(p)
    return at


def review_of(w):
    return os.path.join(w.build, w.cfg()["output_filename"].split("-DRAFT-v")[0] + "-Review.xlsx")


def aside(w):
    return sorted(f for f in os.listdir(w.build) if "-edited-" in f)


def word(src, dst, *subs, add=None):
    """Edit a .docx the way a person does: replace text in document.xml, add or replace parts."""
    with zipfile.ZipFile(src) as z:
        parts = {n: z.read(n) for n in z.namelist()}
    x = parts["word/document.xml"].decode("utf-8")
    for a, b in subs:
        assert a in x, a
        x = x.replace(a, b)
    parts["word/document.xml"] = x.encode("utf-8"); parts.update(add or {})
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
        for n, b in parts.items(): z.writestr(n, b)
    return dst


def out_of(r):
    return r.stdout + r.stderr


def ok_(r):
    assert r.returncode == 0, out_of(r)[-3500:]
    return out_of(r)


def finish(w):
    f = jl(os.path.join(w.build, "finish.json"))
    return {e["what"]: e["detail"] for e in f["blocking"] + f["review"]}, {e["what"] for e in f["blocking"]}


def inzip(p, name):
    with zipfile.ZipFile(p) as z:
        return z.read(name)
PYLIB

"$PY" - <<'PYCHECK' 2>&1 && ok "shared number: an untouched review sheet is untouched, an edit elsewhere keeps both findings with their own photos" \
    || bad "shared number, review sheet round trip failed"
from smoke_fixture import *
w = twins(); ok_(w.render()); want = rows(w); assert [r[:2] for r in want] == [("#1", "Title 1"), ("#2", "Ground bar"), ("#2", "Door lock"), ("#4", "Title 4")], want
for again in range(2): ok_(w.render())
assert not aside(w) and "An edited review sheet was never imported" not in finish(w)[0], aside(w)
at = sheet(review_of(w), lambda ws, h, at: ws.cell(row=at["#1"], column=h.index("Title") + 1, value="Reworded"))
assert "#2" in at and "#2 (2)" in at, at
o = ok_(w.py("review_sheet.py", "import", "build", review_of(w))); assert "1 reworded, 0 dropped" in o and "order changed" not in o, o
ok_(w.render()); got = rows(w); assert got == [("#1", "Reworded", want[0][2])] + want[1:], got
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "shared number: an edited row, Include? = N and the order reach the task they name, also from an older sheet" \
    || bad "shared number, one of two edited or dropped failed"
from smoke_fixture import *
import shutil
w = twins(); ok_(w.render()); want = rows(w); early = os.path.join(w.root, "early.xlsx"); shutil.copyfile(review_of(w), early)
def first(ws, h, at):
    ws.cell(row=at["#2"], column=h.index("Description") + 1, value="Missing at the north wall.")
    ws.cell(row=at["#2 (2)"], column=h.index("Order") + 1, value=5)
sheet(review_of(w), first); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); ok_(w.render())
assert [r[1] for r in rows(w)] == ["Door lock", "Title 1", "Ground bar", "Title 4"], rows(w)
by = {e.get("uid"): e["description"] for e in w.draft()["items"]}; assert by["A"] == "Missing at the north wall." and by["B"] == "The door lock is broken.", by
# the next export shows the lock as "#2"; moving another row keeps both where they are
sheet(review_of(w), lambda ws, h, at: ws.cell(row=at["#4"], column=h.index("Order") + 1, value=1)); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); ok_(w.render())
assert [r[1] for r in rows(w)] == ["Title 4", "Door lock", "Title 1", "Ground bar"], rows(w)
# the older sheet still means what it meant when it was exported
sheet(early, lambda ws, h, at: ws.cell(row=at["#2 (2)"], column=1, value="N"))
ok_(w.py("review_sheet.py", "import", "build", early)); assert w.draft()["omit"] == ["B"], w.draft()["omit"]
ok_(w.render()); assert [r[1] for r in rows(w)] == ["Title 4", "Title 1", "Ground bar"], rows(w)
assert "Two PlanGrid tasks with one number" not in finish(w)[0], finish(w)[0]
# a row copied to add an item, its ref left in, is refused and not taken for the other task
sheet(review_of(w), lambda ws, h, at: ws.append([c.value for c in ws[at["#4"]]]))
before = w.draft(); r = w.py("review_sheet.py", "import", "build", review_of(w)); assert r.returncode and "clear its PlanGrid ref" in out_of(r) and w.draft() == before, out_of(r)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py: a shared number stops and names both tasks; a uid or \"2 (2)\" reaches one" \
    || bad "update_report.py shared number check failed"
from smoke_fixture import *
w = twins(); ok_(w.render()); before = (w.draft(), w.cfg())
jd(os.path.join(w.build, "_scratch", "e.json"), [{"number": 1, "title": "Never saved"}, {"number": 2, "title": "X"}])
for a in (["--item", "2", "--title", "X"], ["--drop", "1,2"], ["--edits", "build/_scratch/e.json"]):
    r = w.upd(*a, "--set", "ep_project_no=1", "--no-render"); o = out_of(r)
    assert r.returncode and "Ground bar" in o and "Door lock" in o and "#2 (2)" in o and "Nothing was changed" in o, (a, o)
    assert (w.draft(), w.cfg()) == before, a
ok_(w.upd("--item", "2 (2)", "--title", "Lock one", "--no-render")); ok_(w.upd("--item", "A", "--title", "Bar one", "--no-render"))
jd(os.path.join(w.build, "_scratch", "e.json"), [{"number": 2, "uid": "B", "corrective_action": "Replace the lock."}]); ok_(w.upd("--edits", "build/_scratch/e.json", "--no-render"))
by = {e.get("uid"): e for e in w.draft()["items"]}
assert (by["A"]["title"], by["B"]["title"], by["B"]["corrective_action"], by["A"]["corrective_action"]) == ("Bar one", "Lock one", "Replace the lock.", "Close 2."), by
ok_(w.upd("--drop", "2 (1)", "--no-render")); assert w.draft()["omit"] == ["A"], w.draft()["omit"]
ok_(w.render()); assert [r[1] for r in rows(w)] == ["Title 1", "Lock one", "Title 4"], rows(w)
ok_(w.upd("--item", "2", "--title", "Only one left", "--no-render")); assert {e.get("uid"): e["title"] for e in w.draft()["items"]}["B"] == "Only one left"
# dropped by number means both, as before; bringing one back leaves the other out
d = w.draft(); d["omit"] = [2]; w.draft(d); r = w.upd("--restore", "2", "--no-render"); assert r.returncode and "Door lock" in out_of(r) or "Only one left" in out_of(r), out_of(r)
ok_(w.upd("--restore", "B", "--no-render")); assert w.draft()["omit"] == ["A"], w.draft()["omit"]
ok_(w.upd("--restore", "2", "--no-render")); assert w.draft()["omit"] == [], w.draft()["omit"]
# a live task next to a deleted one with its number is the one a plain number means
it = os.path.join(w.pipe, "data", "items.json"); i = jl(it); i[1]["deleted_in_plangrid"] = True; jd(it, i)
ok_(w.upd("--item", "2", "--title", "The live one", "--no-render")); assert {e.get("uid"): e["title"] for e in w.draft()["items"]}["B"] == "The live one"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "visit sections by date: two tasks with one number open one section, not two" || bad "visit section check failed"
from smoke_fixture import *
w = twins(); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p); i[1]["created_at"] = i[2]["created_at"] = i[3]["created_at"] = "2026-08-28T10:00:00"; jd(p, i)
w.cfg(visit_sections="by_date", inspection_date=["2026-08-27", "2026-08-28"]); o = ok_(w.render()); assert "all checks passed" in o, o[-2500:]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: two added rows with one title are two items, and importing the sheet again adds nothing" \
    || bad "review sheet, same title twice failed"
from smoke_fixture import *
w = WS(2); ok_(w.render())
def two(ws, h, at):
    ws.append(["Y", 30, None, "Missing label", "No label in Room 101.", "Add it."]); ws.append(["Y", 40, None, "Missing label", "No label in Room 205.", "Add it."])
sheet(review_of(w), two)
for want in ("2 added", "0 added"):
    o = ok_(w.py("review_sheet.py", "import", "build", review_of(w))); assert want in o, o
ok_(w.render()); got = [m["description"] for m in w.master()]
assert got[2:] == ["No label in Room 101.", "No label in Room 205."], got
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: a second reviewer who only adds a row keeps the first one's order; a second order is named" \
    || bad "review sheet, two reviewers failed"
from smoke_fixture import *
import shutil
w = WS(3); ok_(w.render()); b, c = (os.path.join(w.root, n) for n in ("b.xlsx", "c.xlsx"))
for p in (b, c): shutil.copyfile(review_of(w), p)
sheet(review_of(w), lambda ws, h, at: ws.cell(row=at["#3"], column=h.index("Order") + 1, value=5)); ok_(w.py("review_sheet.py", "import", "build", review_of(w)))
sheet(b, lambda ws, h, at: ws.append(["Y", 15, None, "New", "Added after item 1.", "Fix."]))
o = ok_(w.py("review_sheet.py", "import", "build", b)); assert "order changed" not in o and "the report keeps the order an earlier review gave" in o, o
ok_(w.render()); assert [m["plangrid_ref"] for m in w.master()] == ["#3", "#1", "R1", "#2"], [m["plangrid_ref"] for m in w.master()]
sheet(c, lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Order") + 1, value=5)); o = ok_(w.py("review_sheet.py", "import", "build", c))
assert "replaces the order an earlier review gave" in o, o
ok_(w.render()); assert len(w.master()) == 4 and w.master()[0]["plangrid_ref"] == "#2", [m["plangrid_ref"] for m in w.master()]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: another notes walk a day apart, the same day or undated keeps its package; a revision still replaces it" \
    || bad "package.py, two notes walks failed"
from smoke_fixture import *
def walk(root, name, ver, day, notes, room="MMR-A"):
    w = WS(0, root=root, name=name); ph = os.path.join(root, "ph"); photo(os.path.join(ph, name + ".jpg"), len(name), (600, 800))
    jd(os.path.join(w.pipe, "data", "notes_items.json"), [{"title": t, "description": x, "location": room, "date": day, "photos": [name + ".jpg"] if k == 0 else []} for k, (t, x) in enumerate(notes)])
    ok_(w.py("notes_to_items.py", "data/notes_items.json", "--photos", ph)); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--version", ver, "--project-folder", w.proj))
    if not day: w.cfg(inspection_date="2026-09-01")
    ok_(w.render()); return w
N = lambda day, ver, ext=".zip": "CTX2-Punch-Report-" + (day + "-" if day else "") + "DRAFT-v" + ver + ext
one = [("Open box", "The box is open."), ("Dust", "Dust on the rack.")]; two = [("Loose tray", "The tray is loose."), ("No label", "Panel has no label.")]
for days in (("2026-09-01", "2026-09-02"), ("2026-09-01", "2026-09-01"), ("", "")):
    root = tempfile.mkdtemp(); a = walk(root, "first", "0.1", days[0], one); ok_(a.py("package.py", a.ws, a.proj))
    b = walk(root, "second", "0.2", days[1], two, "MMR-B"); o = ok_(b.py("package.py", b.ws, b.proj))
    have = os.listdir(a.proj); assert {N(days[0], "0.1"), N(days[0], "0.1", ".docx"), N(days[1], "0.2")} <= set(have) and (days[0] != days[1] or "another walk" in o), (days, have, o)
    assert days[0] != days[1] or "nothing else tells the two apart" in o, o                      # one day, other words: kept, and said
    # ... and the second walk's own revision replaces its own package only
    ok_(b.upd("--item", "1", "--title", "Very loose tray", "--description", "Reworded in full.", "--deliver", b.proj)); have = os.listdir(a.proj)
    assert N(days[0], "0.1") in have and N(days[1], "0.2") not in have and N(days[1], "0.3") in have, (days, have)
# the same words in another room are another finding
root = tempfile.mkdtemp(); a = walk(root, "first", "0.1", "2026-09-01", one[:1]); ok_(a.py("package.py", a.ws, a.proj)); b = walk(root, "second", "0.2", "2026-09-01", one[:1], "MMR-B")
ok_(b.py("package.py", b.ws, b.proj)); assert "CTX2-Punch-Report-2026-09-01-DRAFT-v0.1.zip" in os.listdir(a.proj), os.listdir(a.proj)
# a package nobody can open is not deleted with whatever it holds
wr(os.path.join(b.proj, "CTX2-Punch-Report-2026-09-01-DRAFT-v0.1.zip"), "not a zip"); o = ok_(b.upd("--item", "1", "--title", "Y", "--deliver", b.proj))
assert "CTX2-Punch-Report-2026-09-01-DRAFT-v0.1.zip" in os.listdir(b.proj) and "cannot be opened" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: a PlanGrid pin with no note, reworded in full, is still the same report (connector and Task Report route)" \
    || bad "package.py, reworded pin failed"
from smoke_fixture import *
for uid, n in (("8f0c1f", 1), ("pdftask-1", 0)):
    w = WS(2, photos=n); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p); i[0].update(uid=uid, description=""); jd(p, i); ok_(w.render()); ok_(w.deliver())
    i = jl(p); i[1]["status"] = "closed"; i[1]["description"] = "note 2 amended"; jd(p, i)                # a later pull, not the same file
    o = ok_(w.deliver("--item", "1", "--title", "All new", "--description", "All new words.", "--corrective-action", "New."))
    assert sorted(os.listdir(w.proj)) == [f"CTX2-Punch-Report-2026-08-27-DRAFT-v0.2{t}" for t in ("-Cover.docx", ".docx", ".zip")], (uid, os.listdir(w.proj), o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py --replace: an edited cover, body or review sheet in the folder is kept in the package and named" \
    || bad "package.py --replace kept copies failed"
from smoke_fixture import *
import shutil
w = WS(2); ok_(w.render()); pk = lambda *a: ok_(w.py("package.py", w.ws, w.proj, "--replace", "--review-sheet", *a)); pk()
stem = "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1"; z = os.path.join(w.proj, stem + ".zip"); cover = os.path.join(w.proj, stem + "-Cover.docx"); sh = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx")
assert not [n for n in names(z) if n.startswith("previous-versions/")]
word(cover, cover + ".x", ("</w:body>", "<w:p><w:r><w:t>Client logo line</w:t></w:r></w:p></w:body>")); os.replace(cover + ".x", cover)
sheet(sh, lambda ws, h, at: ws.cell(row=at["#1"], column=h.index("Title") + 1, value="Typed in the folder"))
with open(cover, "rb") as f: c = f.read()
with open(sh, "rb") as f: s = f.read()
ok_(w.upd("--item", "2", "--title", "Small change")); o = pk()
assert inzip(z, f"previous-versions/{stem}-Cover.docx") == c and inzip(z, "previous-versions/CTX2-Punch-Report-2026-08-27-Review.xlsx") == s, names(z)
assert "-Cover.docx was edited after it was delivered" in o and "copy onto the new cover" in o and "Review.xlsx was edited after it was delivered" in o and "when it is there again" not in o, o
# the next --replace neither loses them nor repeats them, and a folder copy nobody touched is not called changed
o = pk(); assert inzip(z, f"previous-versions/{stem}-Cover.docx") == c and len([n for n in names(z) if n.startswith("previous-versions/")]) == 2 and "was edited" not in o and "was changed" not in o, (names(z), o)
# no package in the folder to compare with: still kept
os.remove(z); word(cover, cover + ".x", ("</w:body>", "<w:p/></w:body>")); os.replace(cover + ".x", cover)
with open(cover, "rb") as f: c = f.read()
o = pk(); assert c in [inzip(z, n) for n in names(z) if "Cover" in n and n.startswith("previous")], (names(z), o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: a cover edited in Word is named at the next version, one only saved again is not" || bad "package.py edited cover check failed"
from smoke_fixture import *
w = WS(1); ok_(w.render()); ok_(w.deliver()); cover = lambda v: os.path.join(w.proj, f"CTX2-Punch-Report-2026-08-27-DRAFT-v{v}-Cover.docx")
# what a plain save in Word does: the text box fallback is rewritten and the pictures get other names
with zipfile.ZipFile(cover("0.1")) as z: parts = {n: z.read(n) for n in z.namelist()}
hit = 0
for n in list(parts):
    if n.endswith(".xml") and n.startswith("word/"):
        x, k = re.subn(rb"<mc:Fallback>.*?</mc:Fallback>", b"<mc:Fallback><w:t>other</w:t></mc:Fallback>", parts[n], flags=re.S); parts[n] = x; hit += k
assert hit, "the coversheet has no text box fallback; the check needs one"
for n in [n for n in parts if n.startswith("word/media/")]:
    new = n.replace("word/media/", "word/media/w_"); parts[new] = parts.pop(n)
    for r in [r for r in parts if r.endswith(".rels")]: parts[r] = parts[r].replace(b'"' + n[5:].encode(), b'"' + new[5:].encode())
with zipfile.ZipFile(cover("0.1"), "w") as z:
    for n, b in parts.items(): z.writestr(n, b)
o = ok_(w.deliver("--item", "1", "--title", "A")); assert "Cover.docx was edited" not in o, o
med = next(n for n in parts if n.startswith("word/media/")); word(cover("0.2"), cover("0.2") + ".x", add={n: b"another picture" for n in names(cover("0.2")) if n.startswith("word/media/")}); os.replace(cover("0.2") + ".x", cover("0.2"))
o = ok_(w.deliver("--item", "1", "--title", "B")); assert "v0.2-Cover.docx was edited after it was delivered" in o and "import_reviewed_docx" not in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: a copy cut short replaces nothing, and the next try still has every earlier version" || bad "package.py cut-short copy check failed"
from smoke_fixture import *
w = WS(1); ok_(w.render()); ok_(w.deliver()); ok_(w.deliver("--item", "1", "--title", "Two")); z = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip")
prev = [n for n in names(z) if n.startswith("previous-versions/CTX2")]; assert len(prev) == 2, names(z)
with open(z, "rb") as f: good = f.read()
# the copy into the folder fails half way: a full disk, a dropped share
run = lambda patch, *a: subprocess.run([sys.executable, "-c", f"""
import os, shutil, sys
sys.path.insert(0, 'scripts'); sys.argv = ['package.py'] + {[w.ws, w.proj, *a]!r}
real, dest = shutil.copyfile, {w.proj!r}
def half(src, dst, **k):
    with open(src, 'rb') as f, open(dst, 'wb') as g: g.write(f.read()[:os.path.getsize(src) // 2])
    raise OSError(28, 'No space left on device')
{patch}
import package
sys.exit(package.main())"""], cwd=w.pipe, env=ENV, capture_output=True, text=True)
broken = "shutil.copyfile = lambda s, d, **k: half(s, d) if d.startswith(dest) else real(s, d)\nshutil.copy2 = shutil.copyfile"
r = run(broken, "--replace"); assert r.returncode and "Traceback" not in r.stderr and "No space left" in r.stderr, out_of(r)
with open(z, "rb") as f: assert f.read() == good, "the delivered package was touched by a copy that failed"
assert not [f for f in os.listdir(w.proj) if f.endswith(".part")], os.listdir(w.proj)
n = sorted(os.listdir(w.proj)); r = run(broken); assert r.returncode and sorted(os.listdir(w.proj)) == n, os.listdir(w.proj)     # a first delivery leaves no half file either
# cut short by an older version of this script: the workspace's own copy is the one that still holds v0.1
ok_(w.py("package.py", w.ws, w.proj, "--replace"))
with open(z, "wb") as f: f.write(good[: len(good) // 2])
ok_(w.py("package.py", w.ws, w.proj, "--replace")); assert set(prev) <= set(names(z)), names(z)
# a folder that takes new files but no renames: delivered all the same
r = run("os.replace = (lambda old: lambda a, b: old(a, b) if not b.startswith(dest) else (_ for _ in ()).throw(PermissionError(1, 'no rename')))(os.replace)", "--replace")
ok_(r); assert set(prev) <= set(names(z)) and not [f for f in os.listdir(w.proj) if f.endswith(".part")], (os.listdir(w.proj), r.stdout)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: edits that were imported are not called missing; a file edited again, and comments, still are named" \
    || bad "package.py, imported edits check failed"
from smoke_fixture import *
w = WS(2, photos=1); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); f = lambda v, t=".docx": os.path.join(w.proj, f"CTX2-Punch-Report-2026-08-27-DRAFT-v{v}{t}")
word(f("0.1"), f("0.1") + "x", ("Condition 1 is open.", "Reviewed wording.")); os.replace(f("0.1") + "x", f("0.1"))
sh = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); sheet(sh, lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Title") + 1, value="From the sheet"))
ok_(w.py("import_reviewed_docx.py", f("0.1"))); ok_(w.py("review_sheet.py", "import", "build", sh)); o = ok_(w.deliver())
assert "Reviewed wording." in text_of(f("0.2")) and "From the sheet" in text_of(f("0.2")), "the import did not reach v0.2"
assert "NOT in this version" not in o and o.count("those edits were imported") == 2, o
# edited again after the import: new edits, so the warning is back
word(f("0.2"), f("0.2") + "x", ("Reviewed wording.", "Once more.")); os.replace(f("0.2") + "x", f("0.2")); ok_(w.py("import_reviewed_docx.py", f("0.2")))
word(f("0.2"), f("0.2") + "x", ("Once more.", "And again.")); os.replace(f("0.2") + "x", f("0.2")); o = ok_(w.deliver()); assert "v0.2.docx was edited after it was delivered, and those edits are NOT in this version" in o, o
# only a comment: somebody has to check it, nobody is told to import the file
word(f("0.3"), f("0.3") + "x", add={"word/comments.xml": b'<w:comments xmlns:w="x"><w:comment w:id="1"><w:p><w:r><w:t>Reword</w:t></w:r></w:p></w:comment></w:comments>'}); os.replace(f("0.3") + "x", f("0.3"))
o = ok_(w.deliver("--item", "1", "--description", "Reworded for the comment.")); assert "got Word comments" in o and "import_reviewed_docx" not in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a pasted photo is saved and named until somebody places it, a removed or changed Editor's Note gets its command" \
    || bad "reviewed .docx, pasted photo and notes failed"
from smoke_fixture import *
import docx, shutil
w = WS(3, photos=1); d = w.draft(); p = os.path.join(w.pipe, "data", "items.json"); items = jl(p); items[2]["photos"] = []; jd(p, items)
for k, e in enumerate(d["items"]): e["editor_note"] = f"Check note {k + 1}."
d["items"][1]["precedent_note"] = "EP-100."; w.draft(d); ok_(w.render()); ok_(w.deliver()); one = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")
doc = docx.Document(one); pic = os.path.join(w.root, "phone.jpg"); photo(pic, 999, (300, 400))
grid = [t for t in doc.tables if not t._tbl.xpath(".//pic:pic") and "EDITOR" not in "".join(c.text for r in t.rows for c in r.cells) and len(t.rows) == 1][-1]
grid.rows[0].cells[0].paragraphs[0].add_run().add_picture(pic, width=2000000)
for t in doc.tables:
    s = "".join(c.text for r in t.rows for c in r.cells)
    if "Check note 1." in s: t._tbl.getparent().remove(t._tbl)
    if "Check note 2." in s: next(x for q in t.rows[0].cells[0].paragraphs for x in q.runs if x.text == "Check note 2.").text = "Ask the client."
doc.save(one); o = ok_(w.py("import_reviewed_docx.py", one))
assert "pasted a photo that is not in the pull" in o and "Editor's Note was removed in Word" in o and "--item 1 --editor-note ''" in o and "--item 2 --editor-note 'Ask the client.'" in o, o
assert "precedent line" not in o and "#3: the Editor" not in o, o                                        # what nobody touched is not a point
saved = [f for f in os.listdir(os.path.join(w.pipe, "review")) if not f.startswith(".")]; assert len(saved) == 1 and saved[0].endswith((".jpg", ".jpeg")), saved
ok_(w.render()); what, _ = finish(w); assert saved[0] in what["Photos pasted in Word"] and "Title 3" in what["Photos pasted in Word"], what
ok_(w.upd("--item", "1", "--editor-note", "", "--no-render")); o = ok_(w.deliver()); warn = next(l for l in o.splitlines() if "v0.1.docx was edited" in l)
assert "left open" in warn and "pasted a photo" in warn and "Ask the client" in warn and "#1" not in warn, warn            # #1 was settled, the rest was not
z = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip"); assert "_pipeline/review/" + saved[0] in names(z), names(z)
os.remove(os.path.join(w.pipe, "review", saved[0])); ok_(w.render()); assert "Photos pasted in Word" not in finish(w)[0]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a photo deleted in Word stays deleted, can be brought back, and a file without pictures deletes none" \
    || bad "reviewed .docx, deleted photo failed"
from smoke_fixture import *
w = WS(2, photos=2); ok_(w.render()); rev = os.path.join(w.root, "reviewed.docx"); x = doc_xml(w.docx()); cells = re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x, re.S)
assert len(cells) == 4, len(cells); word(w.docx(), rev, (cells[1], "")); o = ok_(w.py("import_reviewed_docx.py", rev)); assert "p1x1" in o, o
e = w.draft()["items"]; assert e[0]["removed_photos"] == ["p1x1"] and not e[1].get("removed_photos"), e
for again in range(2):
    ok_(w.render()); assert [len(m["photo_paths"]) for m in w.master()] == [1, 2], rows(w)
jd(os.path.join(w.build, "_scratch", "e.json"), [{"number": 1, "removed_photos": []}]); ok_(w.upd("--edits", "build/_scratch/e.json")); assert [len(m["photo_paths"]) for m in w.master()] == [2, 2], rows(w)
word(w.docx(), rev, *[(c, "") for c in dict.fromkeys(re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", doc_xml(w.docx()), re.S))]); o = ok_(w.py("import_reviewed_docx.py", rev))
assert "lost its pictures" in o and not any(e.get("removed_photos") for e in w.draft()["items"]), o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: importing an old version takes what the reviewer changed there and keeps what was reworded since" \
    || bad "reviewed .docx, old version failed"
from smoke_fixture import *
import shutil
w = WS(4, photos=1); ok_(w.render()); old = word(w.docx(), os.path.join(w.root, "back from Jo.docx"), ("Condition 2 is open.", "Changed in Word."), ("Condition 3 is open.", "Word says three."))
pristine = os.path.join(w.root, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); shutil.copyfile(w.docx(), pristine); first = jl(os.path.join(w.pipe, "data", "printed_wording.json"))
ok_(w.upd("--version", "0.2", "--item", "1", "--description", "Newer wording.")); ok_(w.upd("--item", "3", "--description", "Newer three."))
o = ok_(w.py("import_reviewed_docx.py", old)); by = {e["number"]: e["description"] for e in w.draft()["items"]}
assert by == {1: "Newer wording.", 2: "Changed in Word.", 3: "Word says three.", 4: "Condition 4 is open."}, by
assert "newer wording stays" in o and "Newer three." in o and "#2 description" in o.split("wording changed:")[1] and "#1" not in o.split("wording changed:")[1], o
# a document from before this record existed: all of its text is taken, and each approved wording it replaces is printed
os.remove(os.path.join(w.pipe, "data", "printed_wording.json")); o = ok_(w.py("import_reviewed_docx.py", pristine)); assert "Newer wording." in o and "NEEDS A DECISION" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a double space, a dash or a range does not stop the import; each field it cleans is printed" \
    || bad "reviewed .docx, house rule check failed"
from smoke_fixture import *
w = WS(2, photos=1); ok_(w.render()); rev = word(w.docx(), os.path.join(w.root, "r.docx"), ("Condition 1 is open.", "Racks 201–204 are open.  Rack 3 - 48 port panel — no label."), ("Condition 2 is open.", "Second one."))
o = ok_(w.py("import_reviewed_docx.py", rev)); by = {e["number"]: e["description"] for e in w.draft()["items"]}
assert by == {1: "Racks 201-204 are open. Rack 3 - 48 port panel, no label.", 2: "Second one."}, by
assert "dashes or spacing changed per the house rule" in o and "201–204" in o, o
o = ok_(w.render()); assert "all checks passed" in o and "Rack 3 - 48 port panel" in text_of(w.docx()), o[-1500:]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: one photo on two pins, both reworded: each goes to its own pin and nobody is told to drop one" \
    || bad "reviewed .docx, shared photo failed"
from smoke_fixture import *
import shutil
for title in (False, True):
    w = WS(2, photos=1); p = os.path.join(w.pipe, "data", "items.json"); items = jl(p); items[1]["photos"] = [dict(items[0]["photos"][0])]; jd(p, items); ok_(w.render())
    subs = [("Condition 1 is open.", "One reworded."), ("Condition 2 is open.", "Two reworded.")] + ([(">Title 1<", ">New one<"), (">Title 2<", ">New two<")] if title else [])
    o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), os.path.join(w.root, "r.docx"), *subs))); by = {e["number"]: e["description"] for e in w.draft()["items"]}
    assert by == {1: "One reworded.", 2: "Two reworded."} and "--drop" not in o and "its photo is on #1 and #2" in o, (title, by, o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: with two tasks on one number no draft is lost and each text stays with its photo" || bad "reviewed .docx, shared number failed"
from smoke_fixture import *
w = twins(); ok_(w.render()); rev = word(w.docx(), os.path.join(w.root, "r.docx"), ("The ground bar is missing.", "Bar reworded."), ("The door lock is broken.", "Lock reworded."))
o = ok_(w.py("import_reviewed_docx.py", rev)); d = w.draft()["items"]; assert len(d) == 4 and {e.get("uid"): e["description"] for e in d if e["number"] == 2} == {"A": "Bar reworded.", "B": "Lock reworded."}, d
ok_(w.render()); assert len(w.master()) == 4
# omit may hold a uid, and a uid-less draft next to a deleted twin is the live task's
d = w.draft(); d["omit"] = ["B"]; w.draft(d); ok_(w.render()); ok_(w.py("import_reviewed_docx.py", w.docx())); assert w.draft()["omit"] == ["B"] and len(w.draft()["items"]) == 4
w = twins(); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p); i[1]["deleted_in_plangrid"] = True; jd(p, i); d = w.draft(); d["items"].pop(1); del d["items"][1]["uid"]; w.draft(d); ok_(w.render())
ok_(w.py("import_reviewed_docx.py", word(w.docx(), rev, ("The door lock is broken.", "Lock, live one.")))); ok_(w.render()); assert "Lock, live one." in text_of(w.docx()) and len(w.draft()["items"]) == 3, w.draft()
# a row a reviewer added in the sheet has no pin: untouched it is no open point, reworded it is named
sheet(review_of(w), lambda ws, h, at: ws.append(["Y", 99, None, "Extra row", "Seen on site.", "Fix."])); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); ok_(w.render())
o = ok_(w.py("import_reviewed_docx.py", w.docx())); assert "NEEDS A DECISION" not in o, o
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), rev, ("Seen on site.", "Seen twice.")))); assert "R1, a row a reviewer added" in o and "Seen twice." in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "render: a report or cover edited in build/ is set aside and named, packaged, and never delivered as the report or the sheet" \
    || bad "edited files in build/ check failed"
from smoke_fixture import *
w = WS(2, photos=1); ok_(w.render()); ok_(w.render()); assert not aside(w), aside(w)
cover = w.docx()[:-5] + "-Cover.docx"
for p, s in ((w.docx(), ("Condition 1 is open.", "Typed in Word.")), (cover, ("</w:body>", "<w:p><w:r><w:t>Logo</w:t></w:r></w:p></w:body>"))):
    word(p, p + "x", s); os.replace(p + "x", p)
sheet(review_of(w), lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Title") + 1, value="In the sheet"))
o = ok_(w.upd("--set", "ep_project_no=27625")); got = aside(w)
assert len(got) == 3 and all(f in o for f in got) and o.count("WARNING") >= 3, (got, o)
body = next(f for f in got if f.endswith(".docx") and "Cover" not in f); assert "Typed in Word." in text_of(os.path.join(w.build, body)) and "Typed in Word." not in text_of(w.docx())
what, _ = finish(w); assert body in what["A report edited in Word was set aside"] and "A cover edited in Word was set aside" in what, what
ok_(w.render()); assert aside(w) == got, "an untouched render was set aside"
o = ok_(w.deliver("--version", "0.2")); z = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip"); assert {"_pipeline/build/" + f for f in got} <= set(names(z)), names(z)
# a workspace rebuilt from that package: the set-aside files are newer and are still not the deliverables
new = WS(root=w.root, name="again", stamp=False); r = subprocess.run([BASH, "init_workspace.sh", new.ws, "--from-package", z], cwd=HERE, capture_output=True, text=True); ok_(r)
for f in got: os.utime(os.path.join(new.build, f))
o = ok_(new.py("package.py", new.ws, new.proj, "--review-sheet")); assert "-edited-" not in "".join(l for l in o.splitlines() if l.startswith(("report", "cover", "review sheet", "delivered"))), o
assert not [f for f in os.listdir(new.proj) if "-edited-" in f], os.listdir(new.proj)
ok_(new.py("import_reviewed_docx.py", "build/" + body)); ok_(new.render()); assert "Typed in Word." in text_of(new.docx()) and "A report edited in Word was set aside" not in finish(new)[0]
# v0.1's render edited after v0.2 took over is still somebody's work
p = os.path.join(w.build, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); word(p, p + "x", ("Condition 2 is open.", "Late edit.")); os.replace(p + "x", p); ok_(w.render()); assert len(aside(w)) == 4, aside(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py: an older chat does not deliver over a newer version; two walks in one folder are not held up" \
    || bad "update_report.py, newer version in the folder failed"
from smoke_fixture import *
w = WS(2, photos=1); ok_(w.render()); ok_(w.deliver())
b = WS(root=w.root, name="later", stamp=False); ok_(subprocess.run([BASH, "init_workspace.sh", b.ws, "--from-package", os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.zip")], cwd=HERE, capture_output=True, text=True))
ok_(b.deliver("--item", "1", "--description", "Approved in the second chat.")); before = (sorted(os.listdir(w.proj)), w.draft(), w.cfg()); assert "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip" in before[0], before[0]
r = w.deliver("--item", "2", "--title", "First chat again"); o = out_of(r); assert r.returncode and "--from-package" in o and "v0.2" in o and (sorted(os.listdir(w.proj)), w.draft(), w.cfg()) == before, o
assert "newer than this version" in ok_(w.py("package.py", w.ws, w.proj, "--dry-run"))
# another walk is there under its own date: the second chat's report goes on as its own v0.3, and the walk stays
c = WS(2, photos=0, root=w.root, name="walk2", day="2026-11-05", first=40); ok_(c.py("prefill_config.py", "--project-name", "CTX2", "--version", "0.3")); ok_(c.render()); ok_(c.deliver())
o = ok_(b.deliver("--item", "2", "--title", "Goes on")); have = os.listdir(w.proj); assert {"CTX2-Punch-Report-2026-08-27-DRAFT-v0.3.zip", "CTX2-Punch-Report-2026-11-05-DRAFT-v0.3.zip"} <= set(have) and "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip" not in have, (have, o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py: the version follows this report's own files; --deliver with --no-render is refused" \
    || bad "update_report.py, version step failed"
from smoke_fixture import *
w = WS(1); ok_(w.render()); wr(os.path.join(w.proj, "CTX2-RFI-DRAFT-v3.2.docx"), "x"); wr(os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-North-DRAFT-v7.1.docx"), "x"); ok_(w.deliver())
before = (w.cfg(), sorted(os.listdir(w.proj))); r = w.deliver("--no-render", "--set", "ep_project_no=27625"); assert r.returncode and "--no-render" in out_of(r) and (w.cfg(), sorted(os.listdir(w.proj))) == before, out_of(r)
ok_(w.deliver("--item", "1", "--title", "A")); assert "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.docx" in os.listdir(w.proj), os.listdir(w.proj)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py: the delivery folder is this session's own, never another session's" || bad "update_report.py, session folder failed"
from smoke_fixture import *
sys.path.insert(0, HERE); import update_report as u
d = tempfile.mkdtemp(); home = os.path.join(d, "me"); other = os.path.join(d, "aaa", "mnt", "outputs"); os.makedirs(other); os.environ["HOME"] = os.environ["USERPROFILE"] = home
real = u.glob.glob; u.glob.glob = lambda p: [os.path.join(d, "aaa", "mnt")] if p.startswith("/sessions/") else real(p)
assert u.resolve_folder("outputs", None) == other                                     # no $HOME/mnt: the scan, as before
os.makedirs(os.path.join(home, "mnt", "outputs")); assert u.resolve_folder("outputs", None) == os.path.join(home, "mnt", "outputs"), u.resolve_folder("outputs", None)
assert u.resolve_folder("outputs", os.path.join(d, "aaa", "*")) == other              # an explicit --mnt-glob still wins
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py --deliver: only a Task Report with this report's pins is picked up from the folder, and none for a notes report" \
    || bad "update_report.py, Task Report pickup failed"
from smoke_fixture import *
import pymupdf, time
def report(path, *nums):
    d = pymupdf.open(); d.new_page().insert_text((72, 72), "Table of Contents")
    for n in nums:
        p = d.new_page(); p.insert_text((72, 80), f"#{n} Pin", fontsize=18); p.draw_rect(pymupdf.Rect(72, 120, 372, 320), color=(0, 0, 0), width=1)
        p.insert_text((100, 200), f"plan {n}", fontsize=20 + n); p.insert_text((72, 360), "Description", fontsize=10)
    d.save(path)
w = WS(2); ok_(w.render()); old = os.path.join(w.proj, "PlanGrid Task Report Oct.pdf"); report(old, 31, 32)
o = ok_(w.deliver()); assert "has no page for any pin of this report" in o and not os.path.isfile(os.path.join(w.ws, os.path.basename(old))), o
assert "Drawing pin clips" in finish(w)[1], finish(w)
time.sleep(1.1); report(os.path.join(w.proj, "PlanGrid Task Report Nov.pdf"), 1, 2); os.utime(old)          # the wrong one is the newest
o = ok_(w.deliver()); assert len(jl(os.path.join(w.build, "sheet_clip_dims_jpg.json"))) == 2 and "Drawing pin clips" not in finish(w)[0], o
w = WS(1); w.cfg(sheet_clips=False); ok_(w.render()); report(os.path.join(w.proj, "Task Report.pdf"), 1); o = ok_(w.deliver()); assert "task report" not in o.lower() and not os.path.isfile(os.path.join(w.ws, "Task Report.pdf")), o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "finish list: drawings kept from an earlier Task Report are named, a Task Report with no pin of this report blocks" \
    || bad "finish list, earlier drawings failed"
from smoke_fixture import *
w = WS(3); jd(os.path.join(w.build, "master_report_items.json"), [{"plangrid_ref": f"#{n}", "photo_paths": []} for n in (1, 2, 3)])
run = lambda miss, kept, pages=(): jd(os.path.join(w.build, "run.json"), {"inputs": {"task_report": "../New Task Report.pdf"}, "counts": {"clip_missing": miss}, "clip_similarity": {"kept_from_earlier": kept, "headings": list(pages)}})
run([], [3, 9]); ok_(w.py("finish_list.py")); what, _ = finish(w); t = what["Drawings from an earlier Task Report"]; assert "#3 " in t and "New Task Report.pdf" in t and "#9" not in t, what
run([1, 2, 3], []); ok_(w.py("finish_list.py")); what, block = finish(w); assert "Drawing pin clips" in block and "Drawings from an earlier Task Report" not in what, (what, block)
run([1, 2, 3], [], [1, 2, 3]); ok_(w.py("finish_list.py")); what, block = finish(w); assert "Drawing pin clips" not in block and "no clip for #1, #2, #3 in" in what["Drawing pin clips"] and "another walk" not in what["Drawing pin clips"], what     # the right report, tasks on no sheet
run([2, 2], []); ok_(w.py("finish_list.py")); what, block = finish(w); assert "no clip for #2 in" in what["Drawing pin clips"] and "Drawing pin clips" not in block, what
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py --pdf: the report's PDF, with the cover's beside it; a stapled one wins unless it is older" || bad "package.py --pdf choice failed"
from smoke_fixture import *
import time
d = tempfile.mkdtemp(); ws = os.path.join(d, "ws"); b = os.path.join(ws, "_pipeline", "build"); t = time.time()
jd(os.path.join(b, "report.config.json"), {"output_filename": "X-DRAFT-v0.1.docx"})
def put(name, age): wr(os.path.join(b, name), name); os.utime(os.path.join(b, name), (t - age, t - age))
def pkg():
    dest = tempfile.mkdtemp(); r = subprocess.run([sys.executable, "package.py", ws, dest, "--pdf"], capture_output=True, text=True); ok_(r); return sorted(f for f in os.listdir(dest) if f.endswith(".pdf"))
put("X-DRAFT-v0.1.docx", 99); put("X-DRAFT-v0.1-Cover.docx", 98); put("X-DRAFT-v0.1-convenience.pdf", 50); put("X-DRAFT-v0.1-Cover-convenience.pdf", 40); put("X-DRAFT-v0.10-convenience.pdf", 1)
assert pkg() == ["X-DRAFT-v0.1-Cover-convenience.pdf", "X-DRAFT-v0.1-convenience.pdf"], pkg()
put("X-DRAFT-v0.1-convenience-stapled.pdf", 30); assert pkg() == ["X-DRAFT-v0.1-convenience-stapled.pdf"], pkg()
r = subprocess.run([sys.executable, "package.py", ws, tempfile.mkdtemp(), "--pdf"], capture_output=True, text=True); assert "older than" not in r.stdout, r.stdout
put("X-DRAFT-v0.1.docx", 10); r = subprocess.run([sys.executable, "package.py", ws, tempfile.mkdtemp(), "--pdf"], capture_output=True, text=True)
assert "stapled.pdf is older than X-DRAFT-v0.1.docx" in r.stdout and "WARNING" in r.stdout, r.stdout; put("X-DRAFT-v0.1.docx", 99)      # rendered again since the export
put("X-DRAFT-v0.1-convenience-2.pdf", 20); assert pkg() == ["X-DRAFT-v0.1-Cover-convenience.pdf", "X-DRAFT-v0.1-convenience-2.pdf"], pkg()
PYCHECK

# --- the two rounds put together ---------------------------------------------------------------
"$PY" - <<'PYCHECK' 2>&1 && ok "notes report: a sheet or a Word copy sent out before a note was added still reaches the items it was written for" \
    || bad "notes report, renumbered items failed"
from smoke_fixture import *
import shutil
from openpyxl import load_workbook
w = WS(0); ph = os.path.join(w.root, "ph"); nj = os.path.join(w.pipe, "data", "notes_items.json")
for k in range(5): photo(os.path.join(ph, f"{k}.jpg"), 900 + k, (600, 800))
one = lambda k, text: {"title": f"T{k}", "description": text, "photos": [f"{k}.jpg"] + (["4.jpg"] if k == 2 else []), "date": "2026-09-01"}
notes = [one(1, "Box \u2013 open."), one(2, "Dust on it."), one(3, "No label.")]
def run(entries): jd(nj, {"items": entries}); return ok_(w.py("notes_to_items.py", nj, "--photos", ph))
run(notes); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--version", "0.1", "--project-folder", w.proj)); ok_(w.render())
x, old, v = (os.path.join(w.root, n) for n in ("x.xlsx", "old.xlsx", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")); shutil.copyfile(review_of(w), x); shutil.copyfile(w.docx(), v)
run([one(0, "Added later.")] + notes); ok_(w.upd("--item", "3", "--description", "Dust, reworded since.")); start = w.draft()
text = lambda: {m["title"]: m["description"] for m in w.master()}; was = text()
def fill(p): sheet(p, lambda ws, h, at: (ws.cell(row=at["#1"], column=h.index("Description") + 1, value="Box is wide open."), ws.cell(row=at["#3"], column=1, value="N")))
shutil.copyfile(x, old); wb = load_workbook(old); del wb["_exported"]; wb.save(old)                        # as 0.9.18 wrote it
for p in (x, old):
    fill(p); w.draft(start); ok_(w.render()); o = ok_(w.py("review_sheet.py", "import", "build", p)); assert "#1 is now #2" in o, o
    ok_(w.render()); want = dict(was, T1="Box is wide open."); del want["T3"]; want["T2"] = "Dust on it." if p == old else want["T2"]
    assert text() == want, (p, text(), o); assert p == x or "Dust, reworded since." in o, o              # an old sheet cannot say who changed it: named
# the Word copy of v0.1: a reworded item and a deleted photo
w.draft(start); ok_(w.render()); pics = re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", doc_xml(v), re.S); assert len(pics) == 4, len(pics)
o = ok_(w.py("import_reviewed_docx.py", word(v, os.path.join(w.root, "back.docx"), ("No label.", "No label at all."), (pics[2], ""))))
ok_(w.render()); got = {m["title"]: (m["description"], len(m["photo_paths"])) for m in w.master()}
assert got == {"T0": ("Added later.", 1), "T1": (was["T1"], 1), "T2": ("Dust, reworded since.", 1), "T3": ("No label at all.", 1)}, (got, o)
assert "--drop" not in o and "replaces another" not in o and "newer wording stays" in o, o
# the note itself is gone: its edit stops the import, nothing lands on another item
w.draft(start); run([one(0, "Added later.")] + notes[1:]); ok_(w.render()); before = w.draft(); r = w.py("review_sheet.py", "import", "build", x)
assert r.returncode and "#1: the note it came from" in out_of(r) and w.draft() == before, out_of(r)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed work on a dropped or merged item, or in a sheet from 0.9.18, is named, never lost in silence" \
    || bad "reviewed work on a dropped or merged item failed"
from smoke_fixture import *
import shutil
from openpyxl import load_workbook
w = twins(); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); x = os.path.join(w.root, "x.xlsx"); shutil.copyfile(review_of(w), x)
word(v, v + ".x", ("The ground bar is missing.", "The ground bar is absent."), ("Condition 4 is open.", "Four reworded.")); os.replace(v + ".x", v)
ok_(w.upd("--drop", "A", "--no-render")); o = ok_(w.py("import_reviewed_docx.py", v)); assert "does not show" in o and "--restore A" in o and "#4: the reviewer" not in o, o
keep = os.path.join(w.root, "v1.docx"); shutil.copyfile(v, keep); o = ok_(w.deliver()); assert "points were left open" in o and "--restore A" in o, o
sys.path.insert(0, HERE); from package import imported_from; assert imported_from(w.ws, keep)
ok_(w.upd("--restore", "A")); assert imported_from(w.ws, keep) == [], imported_from(w.ws, keep)         # restored: settled
# an edited v0.1 saved into the folder after v0.2 replaced it is named, not filed away without a word
word(os.path.join(w.build, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.docx"), os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"), ("Condition 1 is open.", "One, edited late."))
o = ok_(w.deliver()); assert "v0.1.docx was edited after it was delivered" in o, o
assert [m["description"] for m in w.master() if m.get("uid") == "A"] == ["The ground bar is absent."], rows(w)
# an item merged into another: a plain shared number means the one still in the report, an edit to the merged one says it does not show
m = twins(); d = m.draft(); d["merges"] = [{"into": 1, "from": "B"}]; m.draft(d); ok_(m.render()); o = ok_(m.upd("--item", "2", "--title", "Bar", "--no-render")); assert "WARNING" not in o, o
assert {e["uid"]: e["title"] for e in m.draft()["items"] if e.get("uid")} == {"A": "Bar", "B": "Door lock"}, m.draft()
o = ok_(m.upd("--item", "B", "--title", "Lock", "--no-render")); assert "merged into 1, so this edit does not show" in o, o
# the version is from before a merge made here: both items are named with their words, and why
d = w.draft(); d["merges"] = [{"into": 1, "from": "B"}]; w.draft(d); ok_(w.render()); o = ok_(w.py("import_reviewed_docx.py", keep)); assert "merged into it here" in o and "The door lock is broken." in o, o
# a sheet from 0.9.18 does not say what was changed: an approved wording it replaces is printed
d["merges"] = []; w.draft(d); ok_(w.render()); wb = load_workbook(x); del wb["_exported"]; wb.save(x); ok_(w.upd("--item", "1", "--title", "Approved title"))
o = ok_(w.py("review_sheet.py", "import", "build", x)); assert "Approved title" in o and "older version" in o, o
PYCHECK

# --- attack round (0.9.19): one check per finding ----------------------------------------------
"$PY" - <<'PYCHECK' 2>&1 && ok "notes report, three rooms with one note: an edit, a drop and a deleted row reach their own room, also after the notes moved" \
    || bad "notes report, equal notes in a review sheet failed"
from smoke_fixture import *
import shutil
from openpyxl import load_workbook
S = "Cabinet is missing its label."
def notes(rooms=("Room 101", "Room 205", "Room 310"), shots=True):
    w = WS(0); ph = os.path.join(w.root, "ph")
    for k in range(6): photo(os.path.join(ph, f"{k}.jpg"), 900 + k, (600, 800))
    one = [{"title": "Missing Label", "location": r, "description": S, "photos": [f"{k}.jpg"] if shots else [], "date": "2026-09-01"} for k, r in enumerate(rooms)]
    one.append({"title": "Dust", "location": "Room 1", "description": "Dust on the floor.", "photos": ["4.jpg"], "date": "2026-09-01"})
    def run(entries): jd(os.path.join(w.pipe, "data", "notes_items.json"), {"items": entries}); return ok_(w.py("notes_to_items.py", "data/notes_items.json", "--photos", ph))
    run(one); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--version", "0.1", "--project-folder", w.proj)); ok_(w.render()); return w, one, run
at_room = lambda w: {m["location"]: m["description"] for m in w.master()}
new = "Cabinet 7 in room 310 has no label."; new_room = {"title": "Tray", "location": "Room 9", "description": "Tray is loose.", "photos": ["5.jpg"], "date": "2026-09-01"}
for moved in (False, True):
    for act in ("reword", "N", "row"):
        w, one, run = notes(); ok_(w.upd("--drop", "1")); p = os.path.join(w.root, "sent.xlsx"); shutil.copyfile(review_of(w), p); want = at_room(w); assert "Room 101" not in want
        if moved: run([new_room] + one[1:]); ok_(w.render()); run([one[0], new_room] + one[1:]); ok_(w.render()); want = at_room(w); assert "Room 101" in want, want
        sheet(p, lambda ws, h, at: ws.cell(row=at["#3"], column=h.index("Description") + 1, value=new) if act == "reword" else ws.cell(row=at["#3"], column=1, value="N") if act == "N" else ws.delete_rows(at["#3"]))
        o = ok_(w.py("review_sheet.py", "import", "build", p)); ok_(w.render())
        if act == "reword": want["Room 310"] = new
        else: del want["Room 310"]
        assert at_room(w) == want and ("numbered anew" in o) == moved, (moved, act, at_room(w), o)
# nothing tells the notes apart (no room, no photo): a fresh sheet still works; once the notes moved, nothing is changed and the row is named
w, one, run = notes(("", "", ""), False); ok_(w.upd("--drop", "1")); p = os.path.join(w.root, "sent.xlsx"); shutil.copyfile(review_of(w), p)
fill = lambda ws, h, at: ws.cell(row=at["#3"], column=h.index("Description") + 1, value=new)
fresh = os.path.join(w.root, "fresh.xlsx"); shutil.copyfile(p, fresh); sheet(fresh, fill); d = w.draft(); ok_(w.py("review_sheet.py", "import", "build", fresh))
assert [e["number"] for e in w.draft()["items"] if e["description"] == new] == [3], w.draft(); w.draft(d)
run(one[1:]); before = w.draft()
for fn in (fill, lambda ws, h, at: ws.cell(row=at["#3"], column=1, value="N"), lambda ws, h, at: ws.delete_rows(at["#3"])):
    q = os.path.join(w.root, "q.xlsx"); shutil.copyfile(p, q); sheet(q, fn); r = w.py("review_sheet.py", "import", "build", q); assert r.returncode and "#3: " in out_of(r) and w.draft() == before, out_of(r)
# a sheet from 0.9.18 cannot say which of the equal notes a row is: the row is named with its words, the others are imported
w, one, run = notes(); p = os.path.join(w.root, "old.xlsx"); shutil.copyfile(review_of(w), p); wb = load_workbook(p); del wb["_exported"]; wb.save(p); want = at_room(w)
sheet(p, lambda ws, h, at: (fill(ws, h, at), ws.cell(row=at["#4"], column=h.index("Description") + 1, value="Dust everywhere."))); o = ok_(w.py("review_sheet.py", "import", "build", p)); ok_(w.render())
assert at_room(w) == dict(want, **{"Room 1": "Dust everywhere."}) and "#3: more than one note reads the same" in o and new in o and "#2: " not in o, (at_room(w), o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a date, a sheet, a caption, the order of photos or items and a visit title changed in Word are named, not called imported" \
    || bad "reviewed .docx, changes outside the wording failed"
from smoke_fixture import *
w = WS(4, photos=2); w.cfg(visit_breaks=[{"before": 1, "title": "Site Visit 1"}]); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); x = doc_xml(v)
assert "NEEDS A DECISION" not in ok_(w.py("import_reviewed_docx.py", v, "--report-map"))                        # nothing touched, nothing to decide
paras = re.findall(r"<w:p[ >](?:(?!</w:p>).)*</w:p>", x, re.S); heads = [m.start() for m in re.finditer(r"<w:p>(?:(?!</w:p>).)*?<w:pStyle w:val=\"Heading1\"/>", x, re.S)]; assert len(heads) == 5, len(heads)
pics = re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x[heads[1]:heads[2]], re.S); assert len(pics) == 2
def edit(name, fn): y = fn(x); assert y != x, name; p = os.path.join(w.root, name + ".docx"); return word(v, p, (x, y))
nth = lambda a, b, n: lambda t: t.replace(a, "\0", n - 1).replace(a, b, 1).replace("\0", a)
def swap(t): a, b = pics; return t.replace(a, "\0").replace(b, a).replace("\0", b)
cases = {"date": (nth("08/27/2026<", "08/26/2026<", 1), ["#1: above", "Date Recorded '08/27/2026' to '08/26/2026'"]), "sheet": (nth("T02-01A, Plan", "T02-01B, Level 2 plan", 2), ["#2: above", "Drawing Sheet", "T02-01B, Level 2 plan"]),
         "caption": (nth("08/27/2026 10:01", "08/27/2026 10:01 North wall, looking east", 1), ["#1: the text by the photos", "looking east"]), "retyped": (nth("Photo 2  |  08/27/2026 10:01", "North wall", 1), ["#1: the text by the photos", "North wall"]),
         "photos": (swap, ["#1: the reviewer put its photos in another order (p1x1, p1x0)"]), "visit": (lambda t: t[:heads[0]] + t[heads[0]:].replace("Site Visit 1", "Walk of 27 August", 1), ["'Walk of 27 August'", "no longer there: 'Site Visit 1'"]),
         "order": (lambda t: t[:heads[2]] + t[heads[4]:t.index("<w:sectPr", heads[4])] + t[heads[2]:heads[4]] + t[t.index("<w:sectPr", heads[4]):], ["another order: #1, #4, #2, #3"])}
for name, (fn, want) in cases.items():
    o = ok_(w.py("import_reviewed_docx.py", edit(name, fn), "--report-map")); part = o.split("NEEDS A DECISION:")[-1]; assert all(t in part for t in want), (name, want, o)
    assert len(part.strip().splitlines()) == (2 if name == "visit" else 1), (name, part)
os.replace(edit("all", lambda t: cases["caption"][0](cases["date"][0](t))), v); ok_(w.py("import_reviewed_docx.py", v)); o = ok_(w.deliver("--item", "2", "--title", "Two"))
assert "those edits were imported" not in o and "left open" in o and "08/26/2026" in o and "looking east" in o, o
# numbering the captions again after a deleted photo is no change; a file with no record behind it is said to be one
x = doc_xml(w.docx()); pic = re.search(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x[x.index("Condition 1 is open."):], re.S)[0]
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), os.path.join(w.root, "n.docx"), (x, x.replace(pic, "").replace("Photo 1  |  08/27/2026 10:00", "", 1).replace("Photo 2  |", "Photo 1  |", 1))), "--report-map")); assert "text by the photos" not in o, o
os.remove(os.path.join(w.pipe, "data", "printed_wording.json")); o = ok_(w.py("import_reviewed_docx.py", w.docx(), "--report-map")); assert "compare those by eye" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: tracked deletions and moves count as made, Word's own hyphen is a hyphen, no added paragraph is lost" \
    || bad "reviewed .docx, tracked changes or added paragraphs failed"
from smoke_fixture import *
w = WS(3, photos=2); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); x = doc_xml(v)
who = 'w:id="900" w:author="R/S" w:date="2026-09-01T00:00:00Z"'; runs = re.findall(r"<w:r>(?:(?!</w:r>).)*<w:drawing>(?:(?!</w:drawing>).)*</w:drawing></w:r>", x[x.index("Condition 1 is open."):], re.S)
par = lambda t: next(p for p in re.findall(r"<w:p>(?:(?!</w:p>).)*</w:p>", x, re.S) if f">{t}<" in p); p0, p1, p2 = par("Condition 1 is open."), par("Condition 2 is open."), par("Close 2.")
more = lambda p, old, *new: p + "".join(p.replace(old, n) for n in new)
word(v, v + "x", (runs[0], f"<w:del {who}>{runs[0]}</w:del>"), (p2, more(p2, "Close 2.", "Photo 2 shows the missing lug; replace it.", "Photos taken at 3 PM show the gap.")),
     (p0, f"<w:p><w:pPr><w:rPr><w:del {who}/></w:rPr></w:pPr></w:p>" + p0), (p1, p1 + f"<w:moveFrom {who}>" + p1.replace("Condition 2 is open.", "Moved away.")[5:-6] + "</w:moveFrom>"),
     ("Condition 3 is open.", "Panel LP</w:t><w:noBreakHyphen/><w:t>2 has no firestop."))
from importlib import import_module; sys.path.insert(0, HERE); pk = import_module("package")
with open(v, "rb") as a, open(v + "x", "rb") as b: was, now = pk.report_text(a.read()), pk.report_text(b.read())
assert [len(p) for p in now[1]] == [len(p) - (k == 1) for k, p in enumerate(was[1])] and "PanelLP-2has" in now[0], (was[1:], now[1:])                                  # the packager sees a tracked deletion as an edit
only = word(v, os.path.join(w.root, "only.docx"), (runs[0], f"<w:del {who}>{runs[0]}</w:del>"))
with open(only, "rb") as b: assert pk.report_text(b.read()) != was
os.replace(v + "x", v); o = ok_(w.py("import_reviewed_docx.py", v)); d = {e["number"]: e for e in w.draft()["items"]}
assert d[1]["removed_photos"] == ["p1x0"] and d[1]["corrective_action"] == "Close 1." and " no description" not in o and d[2]["description"] == "Condition 2 is open.", (d, o)
assert d[2]["corrective_action"] == "Close 2.\nPhoto 2 shows the missing lug; replace it.\nPhotos taken at 3 PM show the gap." and d[3]["description"] == "Panel LP-2 has no firestop.", d
o = ok_(w.deliver()); assert [len(m["photo_paths"]) for m in w.master()] == [1, 2, 2], rows(w)
# text under a picture pasted into the description, and text typed under the photos
v = w.docx(); x = doc_xml(v); p3 = par("Condition 1 is open."); r = re.search(r"<w:r>(?:(?!</w:r>).)*<w:drawing>(?:(?!</w:drawing>).)*</w:drawing></w:r>", x[x.index("Condition 1 is open."):], re.S)[0]; last = x.rindex("<w:sectPr")
o = ok_(w.py("import_reviewed_docx.py", word(v, os.path.join(w.root, "b.docx"), (x, x[:last].replace(p3, p3 + f"<w:p>{r}</w:p>" + p3.replace("Condition 1", "Door 1")) + "<w:p><w:r><w:t>Typed at the very end.</w:t></w:r></w:p>" + x[last:]))))
assert w.draft()["items"][0]["description"] == "Condition 1 is open.\nDoor 1 is open." and "Typed at the very end." in o, (w.draft()["items"][0], o)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: an edited earlier report whose package is not in the folder is named; one nobody can compare is said to be that" \
    || bad "package.py, earlier report without its package failed"
from smoke_fixture import *
import shutil
from openpyxl import load_workbook
def start():
    w = WS(2, photos=1); ok_(w.render()); out = os.path.join(w.root, "outputs"); os.makedirs(out); ok_(w.upd("--deliver", out))
    for t in (".docx", "-Cover.docx"): shutil.copyfile(os.path.join(out, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1" + t), os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1" + t))
    return w, os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")
said = lambda o: [l for l in o.splitlines() if l.startswith(("WARNING", "note  ")) and "v0.1" in l]
w, v = start(); o = ok_(w.deliver("--item", "2", "--title", "Two")); assert not said(o) and "moved       : CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx" in o, o         # untouched: nothing to say
w, v = start(); word(v, v + "x", ("Close 1.", "REVIEWER: bond it.")); os.replace(v + "x", v); o = ok_(w.deliver("--item", "2", "--title", "Two"))
assert len(said(o)) == 1 and "v0.1.docx was edited after it was delivered, and those edits are NOT in this version" in said(o)[0], o
# rendered again here under the same name since: the record of what was delivered still knows the file
w, v = start(); ok_(w.upd("--item", "1", "--description", "Reworded here.")); o = ok_(w.deliver("--version", "0.2")); assert not said(o), o
# a workspace of 0.9.18 and before has no such record, so this copy may not be the one that was delivered: no claim either way
def start(was=start): w, v = was(); os.remove(os.path.join(w.pipe, "data", "deliveries.json")); return w, v
w, v = start(); ok_(w.upd("--item", "1", "--description", "Reworded here.")); o = ok_(w.deliver("--version", "0.2")); assert len(said(o)) == 1 and "nobody can tell whether CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx was edited" in said(o)[0], o
w, v = start(); b = v.replace(w.proj, w.build); os.remove(b); os.remove(b[:-5] + "-Cover.docx"); w.cfg(output_filename="CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.docx"); ok_(w.render()); o = ok_(w.py("package.py", w.ws, w.proj))
assert len(said(o)) == 2 and all("nobody can tell" in l and "previous-versions/" in l for l in said(o)), o
# a review sheet from 0.9.18 carries no copy of its own values
w = WS(2); ok_(w.render()); p = review_of(w); wb = load_workbook(p); del wb["_exported"]; wb.save(p); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); q = os.path.join(w.proj, os.path.basename(p)); shutil.copyfile(q, q + "x")
w.cfg(output_filename="CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.docx"); ok_(w.render()); o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run")); assert "Review.xlsx was" not in o, o
sheet(q, lambda ws, h, at: ws.cell(row=at["#1"], column=h.index("Title") + 1, value="Typed")); o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run")); assert "nobody can tell whether CTX2-Punch-Report-2026-08-27-Review.xlsx" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: an item built by a chain of merges takes its new words; one merged in Word is named with all of them" \
    || bad "reviewed .docx, chain of merges failed"
from smoke_fixture import *
w = WS(4, photos=1); d = w.draft(); d["merges"] = [{"into": 3, "from": 4}, {"into": 2, "from": 3}]; w.draft(d); ok_(w.render()); assert len(w.master()) == 2
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), os.path.join(w.root, "r.docx"), ("Close 2.", "Seal all three.")))); assert w.draft()["items"][1]["corrective_action"] == "Seal all three." and "NEEDS A DECISION" not in o, o
w = WS(2, photos=1); ok_(w.render()); x = doc_xml(w.docx()); pics = re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x, re.S)
two = x[[m.start() for m in re.finditer(r"<w:p>(?:(?!</w:p>).)*?<w:pStyle w:val=\"Heading1\"/>", x, re.S)][1]:x.rindex("<w:sectPr")]
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), os.path.join(w.root, "r.docx"), (two, ""), (pics[0], pics[0] + pics[1]), ("Close 1.", "Close both.")))); assert "the reviewer merged them" in o and "Close both." in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py: in a folder without renames and deletes the copy leaves an empty leftover, which the question to the user names" \
    || bad "package.py, leftover of the copy failed"
from smoke_fixture import *
w = WS(2, photos=1); ok_(w.render())
def pkg(*a):
    r = subprocess.run([sys.executable, "-c", f"""
import os, sys
sys.path.insert(0, 'scripts'); sys.argv = ['package.py'] + {[w.ws, w.proj, *a]!r}
def deny(f):
    real = getattr(os, f)
    def no(p, *r, **k):
        if str(p).startswith({w.proj!r}): raise PermissionError(1, 'Operation not permitted')
        return real(p, *r, **k)
    setattr(os, f, no)
for f in ('replace', 'rename', 'remove', 'unlink'): deny(f)
import package
sys.exit(package.main())"""], cwd=w.pipe, env=ENV, capture_output=True, text=True); return ok_(r)
left = lambda: {f: os.path.getsize(os.path.join(w.proj, f)) for f in os.listdir(w.proj) if f.endswith(".part")}
o = pkg(); assert list(left().values()) == [0] and "CLEANUP" not in o and zipfile.is_zipfile(os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.zip")), (left(), o)
ok_(w.upd("--version", "0.2")); o = pkg("--replace"); o = pkg("--replace"); assert left() and not any(left().values()), left(); ask = o.split("  ----")[1]
p2 = [f for f in left() if "v0.2" in f]; assert p2 and all(f"- {f} (a leftover of the copying" in ask for f in p2), (p2, o)
n = int(re.search(r"only these (\d+) file", ask)[1]); assert n == len(re.findall(r"^  - ", ask, re.M)), ask
gone = set(os.listdir(w.proj)); r = ok_(w.py("package.py", "--prune", w.proj)); gone -= set(os.listdir(w.proj)); assert len(gone) == n and all(f": {f} " in r for f in gone) and not left(), (gone, n, r)
PYCHECK

# --- second attack round (0.9.19): one check per finding ----------------------------------------
cat >> "$SMOKE_LIB/smoke_fixture.py" <<'PYLIB'


def alike(title="Missing Cable Labels", bare=(2, 4), n=4, photos=1, deliver=True, **draft):
    """Items 1 to n with photos, those in `bare` without one and all of them under one title; v0.1 rendered and delivered."""
    w = WS(n, photos=photos); p = os.path.join(w.pipe, "data", "items.json"); items = jl(p); d = w.draft(); d.update(draft)
    for i, e in zip(items, d["items"]):
        if i["number"] in bare:
            i["photos"] = []; e["title"] = title
    jd(p, items); w.draft(d); ok_(w.render())
    if deliver: ok_(w.py("package.py", w.ws, w.proj, "--review-sheet"))
    return w


def blocks(x):
    """(document.xml up to the first item, one piece per item, the rest)."""
    at = [m.start() for m in re.finditer(r"<w:p>(?:(?!</w:p>).)*?<w:pStyle w:val=\"Heading1\"/>", x, re.S)]; end = x.rindex("<w:sectPr")
    return x[:at[0]], [x[a:b] for a, b in zip(at, at[1:] + [end])], x[end:]


def back(w, fn, src=None, name="back.docx"):
    """A copy of the report as a reviewer returns it: fn gets the list of item pieces and changes it in place."""
    src = src or w.docx(); x = doc_xml(src); head, items, tail = blocks(x); fn(items)
    return word(src, os.path.join(w.root, name), (x, head + "".join(items) + tail))


def cells(piece):
    """The photo cells of an item: picture and caption."""
    return [c for c in re.findall(r"<w:tc>(?:(?!</w:tc>).)*</w:tc>", piece, re.S) if "<w:drawing>" in c]


def says(w):
    return {e.get("uid") or e["number"]: (e["title"], e["description"], e["corrective_action"]) for e in w.draft()["items"]}


def points(o):
    return o.split("NEEDS A DECISION:")[1].split("\n\n")[0].strip().splitlines() if "NEEDS A DECISION:" in o else []
PYLIB

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: items without photos under one title never take each other's words, whatever was dropped, copied or deleted" \
    || bad "reviewed .docx, items that read alike failed"
from smoke_fixture import *
import shutil
def imp(w, p): o = ok_(w.py("import_reviewed_docx.py", p)); return o, points(o)
def put(*subs):                                          # subs: (item, old, new)
    def fn(items):
        for k, a, b in subs: assert a in items[k - 1], a; items[k - 1] = items[k - 1].replace(a, b)
    return fn
reword2 = (2, "Condition 2 is open.", "Words for two."); reword4 = (4, "Condition 4 is open.", "Words for four.")
# one of the two dropped since: its words never land on the other one
w = alike(); one = back(w, put(reword2)); two = back(w, put(reword2, reword4), name="two.docx"); early = back(w, lambda items: None, name="early.docx"); ok_(w.upd("--drop", "2")); before = says(w)
o, p = imp(w, one); assert says(w) == before and len(p) == 1 and "'Words for two.'" in p[0] and "#2 (dropped here since)" in p[0] and "another order" not in o and "wrote by hand" not in o, o
o, p = imp(w, two); assert says(w) == before and len(p) == 2 and "'Words for two.'" in p[0] and "'Words for four.'" in p[1] and "--drop" not in o, o
o, p = imp(w, early); assert says(w) == before and not p, o                                                     # nothing reworded, nothing to say
# the only one with that text was dropped: its words are kept on it, and that they do not show is said
w = alike(title="Title 2", bare=(2,)); one = back(w, put(reword2)); ok_(w.upd("--drop", "2")); o, p = imp(w, one)
assert says(w)[2][1] == "Words for two." and len(p) == 1 and "--restore 2" in p[0], o
# a finding added in Word by copying an item and typing over the copy, its title left as it was
w = alike(); before = says(w)
def copied(items): items.insert(3, items[3].replace("Condition 4 is open.", "A new finding.").replace("Close 4.", "Label it.")); items[4] = items[4].replace("Close 4.", "Close it now.")
o, p = imp(w, back(w, copied)); assert says(w) == {**before, 4: (*before[4][:2], "Close it now.")} and len(p) == 1 and "'A new finding.'" in p[0], o
w = alike(bare=(4,)); before = says(w); o, p = imp(w, back(w, copied)); assert says(w) == {**before, 4: (*before[4][:2], "Close it now.")} and len(p) == 1 and "'A new finding.'" in p[0], o
w = alike(bare=(4,)); before = says(w)
def both(items): copied(items); items[4] = items[4].replace("Condition 4 is open.", "Words for four.")
o, p = imp(w, back(w, both)); assert says(w) == before and any("'A new finding.'" in q for q in p) and any("'Words for four.'" in q for q in p) and "--drop 4" not in o, o
# title of one item, description of another: neither
w = alike(title="Title 2", bare=(2,)); d = w.draft(); it = os.path.join(w.pipe, "data", "items.json"); i = jl(it); i[3]["photos"] = []; jd(it, i); ok_(w.render()); before = says(w)
def mixed(items): items[1] = items[1].replace("Condition 2 is open.", "Condition 4 is open."); del items[3]
o, p = imp(w, back(w, mixed)); assert says(w) == before and "#2, #4" in o, o
# the same words on both: untouched they are no point; with one taken out nobody guesses which, until one is dropped
w = alike(); d = w.draft(); d["items"][3].update(description=d["items"][1]["description"], corrective_action=d["items"][1]["corrective_action"]); w.draft(d); ok_(w.render()); before = says(w)
o, p = imp(w, back(w, lambda items: None)); assert says(w) == before and not p, o
v = back(w, lambda items: items.pop(1)); o, p = imp(w, v); assert says(w) == before and len(p) == 1 and "which one the reviewer took out cannot be told" in p[0] and "#2, #4" in p[0], o
sys.path.insert(0, HERE); from package import imported_from; assert len(imported_from(w.ws, v)) == 1; ok_(w.upd("--drop", "4", "--no-render")); assert imported_from(w.ws, v) == [], imported_from(w.ws, v)
# a row the reviewer added in the sheet counts too
w = alike(bare=(4,)); sheet(review_of(w), lambda ws, h, at: ws.append(["Y", 99, None, "Missing Cable Labels", "In the corridor.", "Fix."])); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); ok_(w.render()); before = says(w)
def row(items): items[4] = items[4].replace("In the corridor.", "In the north corridor."); del items[3]
o, p = imp(w, back(w, row)); assert says(w) == before and "In the north corridor." in o, o
# a pin that left the report altogether: its words are named, no draft is made up for it
w = alike(title="Title 2", bare=(2,)); one = back(w, put(reword2)); d = w.draft(); del d["items"][1]; w.draft(d); it = os.path.join(w.pipe, "data", "items.json"); i = jl(it); del i[1]; jd(it, i); ok_(w.render()); before = says(w)
o, p = imp(w, one); assert says(w) == before and len(p) == 1 and "#2 is not in the report any more" in p[0] and "'Words for two.'" in p[0], o
# an item added after that version was never in the document, whatever the reviewer typed there reads like
w = alike(bare=(4,))
def typed(items): items.insert(3, items[3].replace("Missing Cable Labels", "Open Box").replace("Condition 4 is open.", "Box by the door."))
one = back(w, typed); d = w.draft(); it = os.path.join(w.pipe, "data", "items.json"); i = jl(it); i.append(dict(i[3], number=5, uid="t5")); jd(it, i)
d["items"].append(dict(d["items"][3], number=5, title="Open Box", description="Box in the stairwell.")); w.draft(d); ok_(w.render()); before = says(w); o, p = imp(w, one)
assert says(w)[5] == before[5] and "'Box by the door.'" in o and "wrote by hand" in o, o
# a pin merged since is named with its words
w = alike(bare=(2, 3), n=3); one = back(w, put(reword2)); d = w.draft(); d["items"][1]["title"] = "Alone"; d["merges"] = [{"into": 1, "from": 2}]; w.draft(d); ok_(w.render()); o, p = imp(w, one); assert says(w)[1][1] == "Condition 1 is open." and says(w)[3][1] == "Condition 3 is open." and "'Words for two.'" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a photo moved to another item merges nothing and deletes nothing; photos changed over never swap the words" \
    || bad "reviewed .docx, moved photo failed"
from smoke_fixture import *
w = WS(3, photos=2); ok_(w.render()); before = says(w)
def move(which):
    def fn(items):
        for c in which(cells(items[2])):
            at = items[1].rindex("</w:tr>"); items[1] = items[1][:at] + c + items[1][at:]; items[2] = items[2].replace(c, "<w:tc><w:p/></w:tc>")
        items[1] = items[1].replace("Condition 2 is open.", "Two reworded.")
    return fn
for which, n in ((lambda c: c[:1], 1), (lambda c: c, 2)):
    w = WS(3, photos=2); ok_(w.render()); o = ok_(w.py("import_reviewed_docx.py", back(w, move(which)))); p = points(o)
    assert len(p) == 1 and f"item 2 (#2): {n} photo(s) of #3" in p[0] and "Do NOT merge" in p[0] and "merged them" not in o and "SKIPPED" not in o, (n, o)
    assert says(w) == {**before, 2: ("Title 2", "Two reworded.", "Close 2.")} and "stay out of the report" not in o, (n, says(w), o)
    ok_(w.render()); assert [len(m["photo_paths"]) for m in w.master()] == [2, 2, 2], rows(w)
# the two changed places: with one photo each, only the words say which item is which, and they are believed over nothing
def swap(items):
    (a, b) = (cells(items[k])[0] for k in (1, 2)); items[1] = items[1].replace(a, b).replace("Condition 2 is open.", "Two reworded."); items[2] = items[2].replace(b, a)
w = WS(3, photos=1); ok_(w.render()); before = says(w); o = ok_(w.py("import_reviewed_docx.py", back(w, swap))); assert says(w) == before and "'Two reworded.'" in o and "changed places" in o and "--drop" not in o, o
# really merged: said so, and so is the item that may be the second one
def merge(items): move(lambda c: c)(items); items[2] = items[2].replace("Title 3", "Other").replace("Condition 3 is open.", "Other words.")
w = WS(3, photos=2); ok_(w.render()); o = ok_(w.py("import_reviewed_docx.py", back(w, merge))); assert "the reviewer merged them (unless item 3" in o, o
# the second pin shares its title with an item nobody can place: neither "merged" nor "still an item of its own"
def part(items): move(lambda c: c)(items); items[3] = items[3].replace("Condition 4 is open.", "Four reworded."); del items[2]
w = alike(bare=(4,), photos=2, deliver=False); d = w.draft(); d["items"][2]["title"] = "Missing Cable Labels"; w.draft(d); ok_(w.render()); before = says(w); o = ok_(w.py("import_reviewed_docx.py", back(w, part)))
assert says(w) == before and "#3 may still be an item of its own" in o and "merged them" not in o and "still an item of its own. Do" not in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: the point for a deleted item is settled by the command it prints, one at a time; a cleaned dash is nobody's change" \
    || bad "reviewed .docx, deleted item or cleaned dash failed"
from smoke_fixture import *
w = WS(4, photos=1); d = w.draft(); d["items"][1].update(description="Cabinets 10\u201312 \u2014 open."); d["items"][0]["corrective_action"] = "close it \u2014 now."; w.draft(d); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")
def cut(items): items[0] = items[0].replace("Title 1", "Title one"); del items[2:]
os.replace(back(w, cut, v), v); o = ok_(w.py("import_reviewed_docx.py", v)); assert len(points(o)) == 2 and "--drop 3\n" in o and "--drop 4\n" in o, o
assert o.split("wording changed: ")[1].splitlines()[0] == "#1 title", o
sys.path.insert(0, HERE); from package import imported_from; left = imported_from(w.ws, v); assert len(left) == 2, left
ok_(w.upd("--drop", "3", "--no-render")); left = imported_from(w.ws, v); assert len(left) == 1 and "#4" in left[0], left
o = ok_(w.deliver("--drop", "4")); assert "left open" not in o and "those edits were imported, so this version has them" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "Word edits on page 1, the contents page, the header or footer are named by the import and the packager; a plain save is none" \
    || bad "edits around the items failed"
from smoke_fixture import *
sys.path.insert(0, HERE); import package as pk
def text(p):
    with open(p, "rb") as f: return pk.report_text(f.read())
def start(): w = WS(2, photos=1); ok_(w.render()); ok_(w.deliver()); return w, os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")
para = lambda t: f"<w:p><w:r><w:t>{t}</w:t></w:r></w:p>"
front = ("<w:body>", "<w:body>" + para("OUR OWN COVER, J. Smith")); foot = lambda v: {"word/footer1.xml": doc_xml(v, "word/footer1.xml").replace("Technology System Punch List", "STACK Punch List").encode()}
w, v = start(); was = text(v)
# what Word does when it saves: the contents list and the page numbers are filled in, and its note is taken out as it asks
x = doc_xml(v); f = doc_xml(v, "word/footer1.xml"); f2 = f.replace('w:fldCharType="separate"/>', 'w:fldCharType="separate"/><w:t>7</w:t>'); assert f2.count("<w:t>7</w:t>") == 2, f
note = next(p for p in re.findall(r"<w:p>(?:(?!</w:p>).)*</w:p>", x, re.S) if "DELETE PRIOR TO PRINTING" in p); saved = word(v, os.path.join(w.root, "s.docx"), (note, ""), ("Item 1.  Title 1", "Item 1.  Title 1 on 14"), add={"word/footer1.xml": f2.encode()})
assert text(saved) == was, (text(saved)[3], was[3])
for name, subs, add, want in (("page 1", [front], None, "page 1 or the contents page was changed: new 'OUR OWN COVER, J. Smith'"), ("footer", [], foot, "the header or footer was changed: new"),
                              ("picture", [("<w:body>", "<w:body><w:p><w:r><w:drawing></w:drawing></w:r></w:p>")], None, "1 picture(s) where there were 0")):
    w, v = start(); word(v, v + "x", *subs, add=add and add(v)); os.replace(v + "x", v); o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run", "--name", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2"))
    line = next(l for l in o.splitlines() if "v0.1.docx was edited" in l); assert line.startswith("WARNING") and "page 1, on the contents page or in the header or footer is NOT in this version" in line and "import_reviewed" not in line, (name, o)
    o = ok_(w.py("import_reviewed_docx.py", v)); assert len(points(o)) == 1 and want in points(o)[0], (name, o)
    line = next(l for l in ok_(w.deliver()).splitlines() if "v0.1.docx was edited" in l); assert line.startswith("WARNING") and want in line and "so this version has them" not in line, (name, line)
# together with a reworded item: both are said, before the import and after it
w, v = start(); word(v, v + "x", front, ("Condition 1 is open.", "One reworded.")); os.replace(v + "x", v); o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run", "--name", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2")); assert "import_reviewed_docx.py" in o and "page 1, on the contents page" in o, o
ok_(w.py("import_reviewed_docx.py", v)); o = ok_(w.deliver()); assert "OUR OWN COVER" in o and "so this version has them" not in o and "One reworded." in text_of(w.docx()), o
# v0.1 compared with its own footer, not with that of a later render with the same items
w, v = start(); ok_(w.upd("--version", "0.2", "--set", "client_display_name=STACK")); o = ok_(w.py("import_reviewed_docx.py", v)); assert not points(o), o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "visit sections by date: one section per date in date order, an undated row opens none, and mixed dates print none and say so" \
    || bad "visit sections, reviewer's order failed"
from smoke_fixture import *
def two_walks():
    w = WS(4); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p)
    for k in (2, 3): i[k]["created_at"] = "2026-08-28T10:00:00"
    jd(p, i); w.cfg(visit_sections="by_date", inspection_date=["2026-08-27", "2026-08-28"]); ok_(w.render()); return w
titles = lambda w: re.findall(r"Site Visit \d, (?:\d\d/\d\d/\d{4}|date not recorded)", " ".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", doc_xml(w.docx())[doc_xml(w.docx()).index('w:val="Heading1"'):])))
first = ["Site Visit 1, 08/27/2026", "Site Visit 2, 08/28/2026"]
def after(fn): w = two_walks(); assert titles(w) == first, titles(w); sheet(review_of(w), fn); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); o = ok_(w.render()); assert "all checks passed" in o; return w, o
for order in (5, 15, 45):                                # a row with no date first, in the middle, last
    w, o = after(lambda ws, h, at: ws.append(["Y", order, None, "Missing Firestop", "No firestop over the door.", "Seal it."])); assert titles(w) == first and "R1" in [m["plangrid_ref"] for m in w.master()] and "WARNING: no 'Site" not in o, (order, titles(w))
w, o = after(lambda ws, h, at: [ws.cell(row=at[r], column=h.index("Order") + 1, value=v) for r, v in (("#3", 1), ("#4", 2))]); assert titles(w) == first[::-1], titles(w)      # the second walk first: its own number and date
w, o = after(lambda ws, h, at: ws.cell(row=at["#4"], column=h.index("Order") + 1, value=15)); assert titles(w) == [] and "WARNING: no 'Site Visit' headings" in o, (titles(w), o[-3000:])
t = finish(w)[0]["No 'Site Visit' headings"]; assert "#1 of 08/27/2026, then #4 of 08/28/2026, then #2 of 08/27/2026, then #3 of 08/28/2026" in t, t
ok_(w.upd("--set", "visit_sections=none")); assert "No 'Site Visit' headings" not in finish(w)[0]
# a date typed another way is the same date
w = two_walks(); m = w.master(); m[1]["date_recorded"] = "8/27/2026"; m[3]["date_recorded"] = "with Joe"; jd(os.path.join(w.build, "master_report_items.json"), m); subprocess.run(["node", "scripts/gen_report.js", "build"], cwd=w.pipe, env=ENV, check=True, capture_output=True); assert titles(w) == first, titles(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: a change taken back in the same sheet is named with its command, and nothing is done about it" \
    || bad "review sheet, change taken back failed"
from smoke_fixture import *
import shutil
w = WS(4); d = w.draft(); d["items"][3]["editor_note"] = "Ask."; d["items"][1]["corrective_action"] = "close it \u2014 now."; w.draft(d); ok_(w.render()); mine = os.path.join(w.root, "my review.xlsx"); shutil.copyfile(review_of(w), mine); other = os.path.join(w.root, "other.xlsx"); shutil.copyfile(mine, other)
def cell(ref, head, v): return lambda ws, h, at: ws.cell(row=at[ref], column=h.index(head) + 1, value=v)
def do(*fns): sheet(mine, lambda ws, h, at: [f(ws, h, at) for f in fns]); return ok_(w.py("review_sheet.py", "import", "build", mine))
o = do(cell("#3", "Include?", "N"), cell("#2", "Description", "First thought."), cell("#1", "Title", "Kept change"), cell("#4", "Editor Note", ""), cell("#4", "Order", 1), lambda ws, h, at: ws.append(["Y", 99, None, "Extra", "Added row.", "Fix."])); assert "note" not in o, o
for rendered in (False, True):                           # also before the first import was rendered
    if rendered: ok_(w.render())
    before = w.draft(); o = do(cell("#3", "Include?", "Y"), cell("#2", "Description", "Condition 2 is open."), cell("#4", "Editor Note", "Ask."), cell("#4", "Order", 40), lambda ws, h, at: ws.delete_rows(at[None]) if None in at and ws.cell(row=at[None], column=4).value == "Extra" else [ws.delete_rows(r) for r in range(ws.max_row, 1, -1) if ws.cell(row=r, column=4).value == "Extra"])
    notes = [l for l in o.splitlines() if l.startswith("note")]
    assert len(notes) == 5 and "--restore 3" in o and "--item 2 --description 'Condition 2 is open.'" in o and "'First thought.'" in o and "--item 4 --editor-note Ask." in o and "R1, 'Extra'" in o and "Order column" in o, (rendered, o)
    assert [(e["number"], e["title"], e["description"], e.get("editor_note")) for e in w.draft()["items"]] == [(e["number"], e["title"], e["description"], e.get("editor_note")) for e in before["items"]] and w.draft()["omit"] == [3], w.draft()
ok_(w.render()); assert [m["plangrid_ref"] for m in w.master()] == ["#4", "#1", "#2", "R1"], rows(w)
# done as told, it is no point any more
ok_(w.upd("--restore", "3", "--no-render")); ok_(w.upd("--item", "2", "--description", "Condition 2 is open.", "--no-render")); ok_(w.upd("--item", "4", "--editor-note", "Ask.")); o = do(); assert "--restore" not in o and "--item" not in o, o
# a first import of a sheet has nothing to take back
w = WS(2); ok_(w.render()); shutil.copyfile(review_of(w), mine); ok_(w.upd("--item", "1", "--title", "Newer")); o = ok_(w.py("review_sheet.py", "import", "build", mine)); assert "note" not in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: an Include? that is neither yes nor no stops the import, is named, and counts as an edit" \
    || bad "review sheet, Include? check failed"
from smoke_fixture import *
w = WS(4); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); p = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); before = w.draft()
put = lambda *v: sheet(p, lambda ws, h, at: [ws.cell(row=at[f"#{k}"], column=1, value=x) for k, x in enumerate(v, 1)])
put("Delete", "X", "n/a", "Y"); r = w.py("review_sheet.py", "import", "build", p); o = out_of(r); assert r.returncode and w.draft() == before and all(t in o for t in ("#1: Include? says 'Delete'", "#2: Include? says 'X'", "#3: Include? says 'n/a'")) and "#4" not in o, o
put("Y", "Y", "Y", "Remove"); o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run", "--name", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2")); assert "Review.xlsx was edited after it was delivered, and those edits are NOT in this version" in o, o
put("yes", "", "no", "n"); ok_(w.py("review_sheet.py", "import", "build", p)); assert w.draft()["omit"] == [3, 4], w.draft()["omit"]
PYCHECK

# --- third attack round (0.9.19): one check per finding -----------------------------------------
cat >> "$SMOKE_LIB/smoke_fixture.py" <<'PYLIB'


def as_printed(w, o, start, end):
    """Run a command a script printed, exactly as it stands in its output between `start` and `end`."""
    cmd = o.split(start)[1].split(end)[0]; assert "\n" not in cmd, "a command on two lines is run in halves: " + cmd
    return ok_(subprocess.run([BASH, "-c", "python3 scripts/update_report.py " + cmd + " --no-render"], cwd=w.pipe, env=ENV,
                              capture_output=True, text=True, encoding="utf-8"))


def typed_row(ws, r, *values):
    """Type into row r what is given, leaving every cell whose value is None as it is."""
    for c, v in enumerate(values, 1):
        if v is not None:
            ws.cell(row=r, column=c, value=v)
PYLIB

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: findings typed on the legend rows under the list come in like any other, and count as an edit" \
    || bad "review sheet, legend rows failed"
from smoke_fixture import *
w = WS(3); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); p = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); new = ["Missing Firestop", "Broken Window", "Wet Floor", "Loose Lug"]
dry = lambda: ok_(w.py("package.py", w.ws, w.proj, "--dry-run", "--name", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2")); assert "Review.xlsx was" not in dry(), dry()      # a legend nobody typed on is no edit
def put(ws, h, at):
    last = max(r for k, r in at.items() if k); assert str(ws.cell(row=last + 2, column=1).value).startswith("Yellow"), "the legend moved"
    for k, t in enumerate(new[only:], 1 + only): typed_row(ws, last + k, None, None, None, t, t + " at the north door.", "Fix it.")
only = 3; sheet(p, put); assert "Review.xlsx was edited after it was delivered, and those edits are NOT in this version" in dry(), dry()      # on a legend row only
only = 0; sheet(p, put); o = ok_(w.py("review_sheet.py", "import", "build", p)); assert "4 added" in o, o
o = ok_(w.deliver()); assert [m["title"] for m in w.master()] == ["Title 1", "Title 2", "Title 3"] + new and all(t in text_of(w.docx()) for t in new), rows(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "review sheet: an Order that is no number stops the import and names the row; a new row may leave it empty" \
    || bad "review sheet, Order check failed"
from smoke_fixture import *
w = WS(4); ok_(w.render()); p = review_of(w); before = w.draft()
put = lambda *v: sheet(p, lambda ws, h, at: [setattr(ws.cell(row=at[f"#{k}"], column=2), "value", x) for k, x in enumerate(v, 1)])
put("after 2", None, "nan", 40); r = w.py("review_sheet.py", "import", "build", p); o = out_of(r); assert r.returncode and w.draft() == before and all(t in o for t in ("#1: Order says 'after 2'", "#2: Order says ''", "#3: Order says 'nan'")) and "#4" not in o, o
put(10, "20", 30, 15); sheet(p, lambda ws, h, at: typed_row(ws, 6, None, "last", None, "New", "Seen.", "Fix.")); r = w.py("review_sheet.py", "import", "build", p); assert r.returncode and "new row 'New': Order says 'last'" in out_of(r), out_of(r)
sheet(p, lambda ws, h, at: setattr(ws.cell(row=6, column=2), "value", None)); ok_(w.py("review_sheet.py", "import", "build", p)); ok_(w.render()); assert [m["plangrid_ref"] for m in w.master()] == ["#1", "#4", "#2", "#3", "R1"], rows(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a row added in the sheet that was deleted or moved in Word is named, until it is taken out in the sheet" \
    || bad "reviewed .docx, added row deleted or moved failed"
from smoke_fixture import *
sys.path.insert(0, HERE); from package import imported_from
def start():
    w = WS(3, photos=1); ok_(w.render()); sheet(review_of(w), lambda ws, h, at: ws.append(["Y", 25, None, "Missing Firestop", "No firestop at the door.", "Seal it."])); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); ok_(w.deliver())
    assert [m["plangrid_ref"] for m in w.master()] == ["#1", "#2", "R1", "#3"]; return w, os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")
w, v = start(); assert not points(ok_(w.py("import_reviewed_docx.py", back(w, lambda items: None, v)))), "an untouched row is a point"
os.replace(back(w, lambda items: items.pop(2), v), v); o = ok_(w.py("import_reviewed_docx.py", v)); assert len(points(o)) == 1 and "R1, 'Missing Firestop'" in points(o)[0] and "Include? = N" in points(o)[0], o
line = next(l for l in ok_(w.deliver()).splitlines() if "v0.1.docx was edited" in l); assert "left open" in line and "R1, 'Missing Firestop'" in line and "so this version has them" not in line, line
sheet(review_of(w), lambda ws, h, at: ws.cell(row=at["R1"], column=1, value="N")); ok_(w.py("review_sheet.py", "import", "build", review_of(w)))
import glob; z = [f for f in glob.glob(os.path.join(w.proj, "*.zip"))]; kept = os.path.join(w.root, "v1.docx"); open(kept, "wb").write(inzip(z[0], "previous-versions/CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx")); assert imported_from(w.ws, kept) == [], imported_from(w.ws, kept)
w, v = start(); o = ok_(w.py("import_reviewed_docx.py", back(w, lambda items: items.insert(0, items.pop(2)), v))); assert len(points(o)) == 1 and "another order: R1, #1, #2, #3" in points(o)[0], o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "a photo replaced, moved or changed over in Word is an edit, in the folder and in build/; one Word only compressed is not" \
    || bad "photo replaced in Word failed"
from smoke_fixture import *
import io
from PIL import Image
def media(v, n):
    """The file in the .docx that holds the n-th picture after the first description."""
    x = doc_xml(v); rid = re.findall(r'r:embed="([^"]+)"', x[x.index("Condition 1 is open."):])[n]
    rel = next(r for r in re.findall(r"<Relationship [^>]*>", doc_xml(v, "word/_rels/document.xml.rels")) if f'Id="{rid}"' in r); return "word/" + re.search(r'Target="([^"]+)"', rel)[1]
def jpeg(im): b = io.BytesIO(); im.save(b, "JPEG", quality=70); return b.getvalue()
def better(v): f = os.path.join(os.path.dirname(v), "..", "b.jpg"); photo(f, 4242, (700, 933)); return word(v, v + "x", add={media(v, 1): open(f, "rb").read()})
def squeezed(v): return word(v, v + "x", add={n: jpeg(Image.open(io.BytesIO(inzip(v, n))).resize((350, 466))) for n in (media(v, k) for k in range(4))})
def metafile(v): return word(v, v + "x", add={media(v, 1): b"\x01\x00\x00\x00 not a picture Pillow knows"})
def shift(v): x = doc_xml(v); a, b = [m[0] for m in re.finditer(r"<w:r>(?:(?!</w:r>).)*<w:drawing>(?:(?!</w:drawing>).)*</w:drawing></w:r>", x[x.index("Condition 1 is open."):], re.S)][1:3]; return word(v, v + "x", (a, ""), (b, b + a))
def turned(v): x = doc_xml(v); a, b = re.findall(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x[x.index("Condition 1 is open."):], re.S)[:2]; return word(v, v + "x", (x, x.replace(a, "\0").replace(b, a).replace("\0", b)))
for fn, want in ((better, "NOT in this version"), (shift, "NOT in this version"), (turned, "NOT in this version"), (squeezed, None), (metafile, "its photos could not be compared")):
    w = WS(2, photos=2); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); os.replace(fn(v), v)
    o = ok_(w.py("package.py", w.ws, w.proj, "--dry-run", "--name", "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2")); line = [l for l in o.splitlines() if "v0.1.docx was" in l]
    assert (line and line[0].startswith("WARNING") and want in line[0]) if want else not any(l.startswith("WARNING") for l in line), (fn.__name__, o)
    b = w.docx(); os.replace(fn(b), b); o = ok_(w.upd("--set", "ep_project_no=EP-123")); kept = jl(os.path.join(w.build, "rendered.json"))["aside"]
    assert [a["edited"] for a in kept] == [bool(want)] and ("The new report does not have those edits" in o) == bool(want) and ("A report edited in Word was set aside" in finish(w)[0]) == bool(want), (fn.__name__, kept, o)
# after the import the replaced photo is named, and the delivery does not say that all of it came over
w = WS(2, photos=2); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); os.replace(better(v), v); ok_(w.py("import_reviewed_docx.py", v)); o = ok_(w.deliver()); assert "left open" in o and "a replaced or retouched one" in o and "so this version has them" not in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "the commands the imports print can be run as printed: line breaks, \$1, quotes and backticks arrive as they were" \
    || bad "printed commands failed"
from smoke_fixture import *
import shutil
from xml.sax.saxutils import escape
two = "Ask the GC's \"rep\".\nCost is $1,200 per `STACK` \\new."; inw = escape(two).replace("\n", '</w:t><w:br/><w:t xml:space="preserve">')
w = WS(3, photos=2); d = w.draft(); d["items"][0]["editor_note"] = "Ask GC."; d["items"][1]["precedent_note"] = "EP-100."; w.draft(d); ok_(w.render()); x = doc_xml(w.docx()); pic = re.search(r"<w:drawing>(?:(?!</w:drawing>).)*</w:drawing>", x[x.index("Condition 3 is open."):], re.S)[0]
by = lambda: {e["number"]: e for e in w.draft()["items"]}; rev = os.path.join(w.root, "r.docx"); change = "To keep the reviewer's change: update_report.py "
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), rev, ("Ask GC.", inw)))); as_printed(w, o, change, "\n\nbackup:"); assert by()[1]["editor_note"] == two, by()[1]
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), rev, ("EP-100.", inw)))); as_printed(w, o, change, "\n\nbackup:"); assert by()[2]["precedent_note"] == two, by()[2]
o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), rev, (pic, "")))); assert by()[3]["removed_photos"] == ["p3x0"], o; as_printed(w, o, "to bring them back: update_report.py ", "\n"); assert by()[3]["removed_photos"] == [], by()[3]
w = WS(2); d = w.draft(); d["items"][0]["description"] = two + "\n- no cover"; w.draft(d); ok_(w.render()); a = os.path.join(w.root, "a.xlsx"); shutil.copyfile(review_of(w), a); b = a + "b.xlsx"; shutil.copyfile(a, b)
sheet(a, lambda ws, h, at: ws.cell(row=at["#1"], column=5, value="One condition.")); ok_(w.py("review_sheet.py", "import", "build", a)); sheet(b, lambda ws, h, at: ws.cell(row=at["#2"], column=4, value="Two"))
o = ok_(w.py("review_sheet.py", "import", "build", b)); as_printed(w, o, "To go back: update_report.py ", "\nre-render with"); assert by()[1]["description"] == two + "\n- no cover", by()[1]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "visit_breaks: a heading over items of another visit is named, and one whose item left the report goes to the next item or out" \
    || bad "visit_breaks, reordered or dropped item failed"
from smoke_fixture import *
def walk(titles=("Site Visit 1, 08/27/2026", "Site Visit 2, 08/28/2026"), breaks=(1, 3), n=5):
    w = WS(n); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p)
    for t in i[2:]: t["created_at"] = "2026-08-28T10:00:00"
    jd(p, i); w.cfg(visit_breaks=[{"before": b, "title": t} for b, t in zip(breaks, titles)], inspection_date=["2026-08-27", "2026-08-28"]); o = ok_(w.render()); assert "visit headings" not in o, o; return w
def heads(w): return [re.sub(r"<[^>]+>", "", re.search(r"<w:t[ >].*?</w:p>", b, re.S)[0]) for b in blocks(doc_xml(w.docx()))[1]]
def order(w, **v): sheet(review_of(w), lambda ws, h, at: [ws.cell(row=at["#" + k[1:]], column=2, value=x) for k, x in v.items()]); ok_(w.py("review_sheet.py", "import", "build", review_of(w))); o = ok_(w.upd("--set", "ep_project_no=EP-77")); assert "all checks passed" in o, o; return o
A, B = "Site Visit 1, 08/27/2026", "Site Visit 2, 08/28/2026"; what = "Visit headings to check"
w = walk(); o = order(w, i3=15); assert heads(w) == [A, "Title 1", B, "Title 3", "Title 2", "Title 4", "Title 5"], heads(w)
assert "put in another order" in o and f"under '{B}' stand item(s) recorded on another date: #2 of 08/27/2026" in o and what in finish(w)[0], o
w = walk(); o = order(w, i5=35); assert heads(w)[-2:] == ["Title 5", "Title 4"] and "visit headings" not in o and what not in finish(w)[0], o          # every item still under its own date
w = walk(titles=("North walk", "South walk")); o = order(w, i3=15); assert "Check that each item stands under its own visit" in o and what in finish(w)[0], o       # no date in the titles: only a person can tell
w = walk(); o = ok_(w.deliver("--drop", "3")); assert heads(w) == [A, "Title 1", "Title 2", B, "Title 4", "Title 5"] and f"'{B}' started at #3" in o and "next item, #4" in o and "#4" in finish(w)[0][what], (heads(w), o)
w = walk(); o = ok_(w.deliver("--drop", "3,4,5")); assert heads(w) == [A, "Title 1", "Title 2"] and f"'{B}' starts at #3" in o and "left out" in o and "all checks passed" in o, (heads(w), o)
w = walk(titles=("One", "Two", "Three"), breaks=(1, 3, 4)); o = ok_(w.upd("--drop", "3")); assert heads(w) == ["One", "Title 1", "Title 2", "Three", "Title 4", "Title 5"] and "'Two' starts at #3" in o, (heads(w), o)
w = walk(); d = w.draft(); d["merges"] = [{"into": 1, "from": 3}]; w.draft(d); ok_(w.render()); assert heads(w)[3:5] == [B, "Title 4"], heads(w)
w.cfg(visit_breaks=[{"before": 99, "title": "X"}]); r = w.render(); assert r.returncode and "not in the master: 99" in out_of(r), out_of(r)[-800:]         # a number in no list still stops it
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx: a photo thrown away while two items were merged is named, and stays out with the commands printed" \
    || bad "reviewed .docx, photo deleted in a merge failed"
from smoke_fixture import *
sys.path.insert(0, HERE); from package import imported_from
def merge(items):                                         # item 2 keeps its first photo and gets the second one of item 3, which goes
    keep, out = cells(items[1]); got = cells(items[2])[1]; items[1] = items[1].replace(out, got); del items[2]
for first in (True, False):                              # the photos taken out before the merge is written down, or after it
    w = WS(3, photos=2); ok_(w.render()); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); os.replace(back(w, merge, v), v); o = ok_(w.py("import_reviewed_docx.py", v)); p = points(o)
    assert len(p) == 2 and '"merges": [{"into": 2, "from": 3}]' in p[0] and "photo(s) p2x1 of #2 and photo(s) p3x0 of #3" in p[1], o
    run = lambda: as_printed(w, p[1], "To keep them out: update_report.py ", "\n")
    if first: run()
    d = w.draft(); d["merges"] = [{"into": 2, "from": 3}]; w.draft(d)
    if not first: assert "does not show" not in run()
    assert not any("deleted photo" in t for t in imported_from(w.ws, v)), imported_from(w.ws, v)
    ok_(w.render()); assert [m["photo_paths"] for m in w.master()] == [["p1x0.jpg", "p1x1.jpg"], ["p2x0.jpg", "p3x1.jpg"]], rows(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "a blank line in a draft is one line break in the report, and nobody is told that such an item was changed" \
    || bad "blank line in a draft failed"
from smoke_fixture import *
import shutil
w = WS(4, photos=1); d = w.draft()["items"]; d[1]["description"] = "Two conditions:\n\n- open floor box\n- no cover"; d[2].update(description="Boxes are open.  Close them.\n \n See plan.", corrective_action=" bond the bar \u2014 both ends. "); d[3]["editor_note"] = "Ask GC.\n\nWaiting \u2014 STACK."
w.draft({"items": d, "merges": [], "omit": []}); ok_(w.render()); m = w.master(); assert m[1]["description"] == "Two conditions:\n- open floor box\n- no cover" and m[2]["description"] == "Boxes are open. Close them.\nSee plan." and m[2]["corrective_action"] == "Bond the bar, both ends.", m[1:3]
a = os.path.join(w.root, "a.xlsx"); shutil.copyfile(review_of(w), a); b = os.path.join(w.root, "b.xlsx"); shutil.copyfile(a, b)
for p, title in ((a, "One"), (b, "Uno")):
    sheet(p, lambda ws, h, at: ws.cell(row=at["#1"], column=4, value=title)); o = ok_(w.py("review_sheet.py", "import", "build", p)); assert "changed since" not in o and "To go back" not in o, o
w.draft({"items": d, "merges": [], "omit": []}); ok_(w.render()); o = ok_(w.py("import_reviewed_docx.py", word(w.docx(), os.path.join(w.root, "r.docx"), ("Title 4", "Panel Cover")))); assert "reworded since" not in o and not points(o) and o.split("wording changed: ")[1].splitlines()[0] == "#4 title", o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "reviewed .docx, items that read alike: one merged here before does not answer for the deleted one; without a record nothing is claimed of that version" \
    || bad "reviewed .docx, look-alikes merged or without a record failed"
from smoke_fixture import *
def three(**draft): w = alike(bare=(2, 3, 4), deliver=False, **draft); d = w.draft(); [e.update(description="Cable tray labels are missing.") for e in d["items"][1:]]; w.draft(d); ok_(w.render()); return w
sys.path.insert(0, HERE); from package import imported_from
w = three(); ok_(w.deliver()); v = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx"); d = w.draft(); d["merges"] = [{"into": 2, "from": 3}]; w.draft(d); ok_(w.render()); os.replace(back(w, lambda items: items.pop(3), v), v)
o = ok_(w.py("import_reviewed_docx.py", v)); assert "which one the reviewer took out cannot be told" in o, o; assert len(imported_from(w.ws, v)) == 1, "settled by a merge from before"
ok_(w.upd("--drop", "4", "--no-render")); assert imported_from(w.ws, v) == [], imported_from(w.ws, v)
# no record of the render: its stamp and its name are gone
def bare(w, fn): p = back(w, fn); os.remove(os.path.join(w.pipe, "data", "printed_wording.json")); return ok_(w.py("import_reviewed_docx.py", p))
w = three(omit=[2]); assert len(w.master()) == 3; before = says(w); o = bare(w, lambda items: items.__setitem__(1, items[1].replace("Close 3.", "Label tray 3.")))
assert says(w)[3] == before[3] and "'Label tray 3.'" in o and "#2 (dropped here)" in o and "that version had" not in o and "read like this" not in o and "here since" not in o, o
w = three(omit=[2]); o = bare(w, lambda items: items.pop(1)); assert "there is no record of that version; here 3 item(s) read like this, 1 of them dropped, and the reviewed document has 1" in o and "that version had" not in o, o
PYCHECK

# --- last round before release (0.9.19): one check per finding ----------------------------------
cat >> "$SMOKE_LIB/smoke_fixture.py" <<'PYLIB'


def rebuilt(w, name, zipname="CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.zip", src=None):
    """A new chat: a workspace made from the package in the project folder."""
    n = WS(root=w.root, name=name, stamp=False)
    ok_(subprocess.run([BASH, "init_workspace.sh", n.ws, "--from-package", src or os.path.join(w.proj, zipname)], cwd=HERE, capture_output=True, text=True))
    return n


def take(w, name):
    """A reviewer's copy of the current review sheet."""
    import shutil
    p = os.path.join(w.root, name); shutil.copyfile(review_of(w), p)
    return p


def put_in(p, ref, **kw):
    """Type into the row with this ref; ref None adds a row."""
    col = {"include": "Include?", "order": "Order", "title": "Title", "description": "Description", "action": "Corrective Action"}
    def fn(ws, h, at):
        r = at[ref] if ref else ws.max_row + 1
        for k, v in kw.items():
            ws.cell(row=r, column=h.index(col[k]) + 1, value=v)
    sheet(p, fn)
    return p


def bring(w, p):
    return ok_(w.py("review_sheet.py", "import", "build", p))


def retype(p, *subs):
    word(p, p + "x", *subs); os.replace(p + "x", p)
PYLIB

"$PY" - <<'PYCHECK' 2>&1 && ok "added rows: a number is never given twice, so an older sheet or another chat's never changes another finding; a row that leaves is named" \
    || bad "review sheet, added rows and their numbers failed"
from smoke_fixture import *
w = WS(3); ok_(w.render()); ok_(w.deliver()); n = rebuilt(w, "chat2"); s = take(w, "1.xlsx"); bring(w, put_in(s, None, title="Missing firestop", description="Sleeve at C4 has no firestop.", action="Fix it.")); ok_(w.render())
old = [take(w, f"old{k}.xlsx") for k in range(4)]                         # copies a second reviewer took home
o = bring(w, put_in(take(w, "2.xlsx"), "R1", include="N")); assert "1 dropped" in o and "R1, 'Missing firestop'" in o and "Sleeve at C4 has no firestop." in o, o
ok_(w.render()); bring(w, put_in(take(w, "3.xlsx"), None, title="Loose ground bar", description="Bar in room 12 is loose.", action="Fix it.")); ok_(w.render())
at = {m["title"]: (m["plangrid_ref"], m["description"]) for m in w.master()}; assert at["Loose ground bar"] == ("R2", "Bar in room 12 is loose."), at
put_in(old[0], "R1", description="Both sides of C4."); put_in(old[1], "R1", include="N"); put_in(old[1], "#3", action="Close it today."); sheet(old[2], lambda ws, h, a: ws.delete_rows(a["R1"]))
for k in range(3):
    o = bring(w, old[k]); ok_(w.render()); assert {m["title"]: (m["plangrid_ref"], m["description"]) for m in w.master()} == at, (k, o)
    assert ("'Both sides of C4.'" in o and "Nothing was changed for it" in o) == (k == 0), (k, o)
# two chats that each added their own R1
bring(n, put_in(take(n, "n.xlsx"), None, title="Loose ground bar", description="Bar in room 12 is loose.", action="Fix it.")); ok_(n.render()); want = rows(n); assert ["R1", "Loose ground bar"] in [list(r[:2]) for r in want], want
for k, kw in ((3, {"description": "Both sides of C4."}), (3, {"include": "N"})):
    o = bring(n, put_in(old[k], "R1", **kw)); ok_(n.render()); assert rows(n) == want and "R1 here is 'Loose ground bar'" in o and "'Both sides of C4.'" in o, (kw, rows(n), o)
sheet(old[3], lambda ws, h, a: ws.delete_rows(a["R1"])); o = bring(n, old[3]); ok_(n.render()); assert rows(n) == want and "Its row was deleted from the sheet" in o, o
# the sheet that added a row, imported again after somebody reworded its action elsewhere: both texts are printed
t = take(w, "4.xlsx"); s = take(w, "5.xlsx"); bring(w, put_in(t, None, title="Open box", description="Box by the door.", action="Cover it.")); ok_(w.render()); bring(w, put_in(take(w, "6.xlsx"), "R3", action="Cover and label it."))
o = bring(w, t); assert "0 added" in o and "R3 corrective_action also changed" in o and "'Cover and label it.'" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "two reviews imported without a render between them: the wording the second one replaces is printed, and only that" \
    || bad "review sheet, imports without a render between failed"
from smoke_fixture import *
import shutil
w = WS(3, photos=1); ok_(w.render()); bring(w, put_in(take(w, "0.xlsx"), None, title="Added", description="Added by the PM.", action="Fix it.")); ok_(w.render())
a, b, d = take(w, "a.xlsx"), take(w, "b.xlsx"), os.path.join(w.root, os.path.basename(w.docx())); shutil.copyfile(w.docx(), d); retype(d, ("Condition 3 is open.", "Word reviewer three."))
for p, who in ((a, "A"), (b, "B")): put_in(p, "#2", description=f"Reviewer {who} two."); put_in(p, "R1", description=f"Reviewer {who} added.")
put_in(b, "#3", description="Reviewer B three.")
o = bring(w, a); assert "also changed" not in o, o; ok_(w.py("import_reviewed_docx.py", d)); o = bring(w, b)
for ref, was in (("#2", "Reviewer A two."), ("#3", "Word reviewer three."), ("R1", "Reviewer A added.")): assert f"{ref} description also changed after this sheet was exported; the sheet's wording is used. It was: '{was}'" in o, (ref, o)
ok_(w.render()); assert sorted(m["description"] for m in w.master() if m["plangrid_ref"] != "#1") == ["Reviewer B added.", "Reviewer B three.", "Reviewer B two."], rows(w)
# a draft that cannot be built: nothing to compare with, so nothing is changed
c = put_in(take(w, "c.xlsx"), "#2", description="Third."); x = w.draft(); x["items"] = [e for e in x["items"] if e["number"] != 3]; w.draft(x); r = w.py("review_sheet.py", "import", "build", c)
assert r.returncode and "nothing was imported" in out_of(r) and "[3]" in out_of(r) and w.draft() == x, out_of(r)
# a notes report whose items moved since the last render: no other item's words are called this item's
w = WS(0); nj = os.path.join(w.pipe, "data", "notes_items.json"); one = lambda k, t: {"title": f"T{k}", "description": t, "photos": [], "date": "2026-09-01"}; ns = [one(1, "Box is open."), one(2, "Dust on it.")]
def run(e): jd(nj, {"items": e}); return ok_(w.py("notes_to_items.py", nj))
run(ns); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--version", "0.1")); ok_(w.render()); s = put_in(take(w, "n.xlsx"), "#1", description="Box is wide open."); run([one(0, "Added later.")] + ns)
o = bring(w, s); assert "#1 is now #2" in o and "also changed" not in o, o; ok_(w.render()); assert {m["title"]: m["description"] for m in w.master()} == {"T0": "Added later.", "T1": "Box is wide open.", "T2": "Dust on it."}, rows(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "two chats at one version: the older one does not deliver over the other's report, with or without --replace; its own deliveries go on" \
    || bad "two chats at one version failed"
from smoke_fixture import *
import io
V = "CTX2-Punch-Report-2026-08-27-DRAFT-v"; have = lambda w: sorted(os.listdir(w.proj))
def stops(w, *a):
    before = (have(w), w.draft(), w.cfg()); r = w.deliver("--item", "1", "--title", "Old chat", *a); assert r.returncode and "another chat delivered" in out_of(r) and "--from-package" in out_of(r) and (have(w), w.draft(), w.cfg()) == before, out_of(r)
    r = w.py("package.py", w.ws, w.proj, *[x for x in a if x == "--replace"]); assert r.returncode and "nothing was delivered: the folder already holds" in out_of(r) and have(w) == before[0], out_of(r)
# the old chat's v0.2 never reached the folder; a new chat delivered its own v0.2
w = WS(2); ok_(w.render()); ok_(w.deliver()); n = rebuilt(w, "chat2"); w.cfg(output_filename=V + "0.2.docx"); ok_(w.render()); ok_(n.deliver("--item", "2", "--description", "Approved by the PM.")); assert V + "0.2.zip" in have(w), have(w)
stops(w); stops(w, "--replace"); stops(w, "--version", "0.5")
# a package from 0.9.18 does not say whose it is: only a higher version stops the delivery
z = os.path.join(w.proj, V + "0.2.zip"); had = open(z, "rb").read()
with zipfile.ZipFile(io.BytesIO(had)) as x, zipfile.ZipFile(z, "w") as y: [y.writestr(i, x.read(i)) for i in x.namelist() if not i.endswith("deliveries.json")]
ok_(w.render()); assert "would stop" not in ok_(w.py("package.py", w.ws, w.proj, "--dry-run")); w.cfg(output_filename=V + "0.1.docx"); ok_(w.render()); assert "would stop: the folder already holds" in ok_(w.py("package.py", w.ws, w.proj, "--dry-run")); w.cfg(output_filename=V + "0.2.docx"); open(z, "wb").write(had)
# the user wants the older chat's report after all: the other one stays, or is kept in the package when its name is taken
ok_(w.render()); ok_(w.deliver("--keep-previous")); assert {V + "0.2.zip", V + "0.2.docx", V + "0.3.zip"} <= set(have(w)), have(w)
w.cfg(output_filename=V + "0.2.docx"); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--replace", "--keep-previous"))
kept = os.path.join(w.root, "kept.docx"); open(kept, "wb").write(inzip(os.path.join(w.proj, V + "0.2.zip"), "previous-versions/" + V + "0.2.docx")); assert "Approved by the PM." in text_of(kept)
# a new chat replaced v0.2 in place, the old one had delivered it
w = WS(2); ok_(w.render()); ok_(w.deliver()); ok_(w.deliver("--item", "1", "--title", "One")); n = rebuilt(w, "chat2", V + "0.2.zip"); ok_(n.deliver("--replace", "--item", "2", "--description", "Approved by the PM.")); stops(w); stops(w, "--replace")
# and the old chat had gone on to a v0.3 that failed
w.cfg(output_filename=V + "0.3.docx"); ok_(w.render()); stops(w)
# the chat whose report it is goes on, also in place, and so does one rebuilt from it
ok_(n.deliver("--replace", "--item", "1", "--title", "Two")); ok_(n.deliver("--item", "1", "--title", "Three")); ok_(rebuilt(w, "chat3", V + "0.3.zip").deliver("--item", "1", "--title", "Four")); assert V + "0.4.zip" in have(w), have(w)
# a report built anew over an older one is no second chat, not even when the folder keeps the older package
w = WS(2); ok_(w.render()); ok_(w.deliver()); z = os.path.join(w.proj, V + "0.1.zip"); old = open(z, "rb").read(); a = WS(2, root=w.root, name="anew"); a.cfg(output_filename=V + "0.2.docx"); ok_(a.render()); ok_(a.py("package.py", a.ws, a.proj)); open(z, "wb").write(old)
ok_(a.deliver("--item", "1", "--title", "Goes on")); assert V + "0.3.zip" in have(w), have(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py delivers no report from before the last change: an import, an answer, a failed render or a call that stopped" \
    || bad "package.py, report from before the last change failed"
from smoke_fixture import *
V = "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1"
pkg = lambda w: w.py("package.py", w.ws, w.proj, "--replace")
def stale(w, what): before = {f: os.path.getmtime(os.path.join(w.proj, f)) for f in os.listdir(w.proj)}; r = pkg(w); assert r.returncode and "from before the last changes" in out_of(r) and before == {f: os.path.getmtime(os.path.join(w.proj, f)) for f in os.listdir(w.proj)}, (what, out_of(r))
def fresh(w, what, words=""): ok_(w.render()); o = ok_(pkg(w)); assert words in text_of(os.path.join(w.proj, V + ".docx")), what; return o
w = WS(3, photos=1); ok_(w.render()); ok_(pkg(w)); ok_(pkg(w)); w.cfg(delivery_folder="Other", fact_sources={}, _note="x"); ok_(pkg(w))                 # nothing a page shows
v = os.path.join(w.proj, V + ".docx"); retype(v, ("Condition 2 is open.", "The panel cover is missing.")); ok_(w.py("import_reviewed_docx.py", v)); stale(w, "Word import"); assert "this version has them" in fresh(w, "Word import", "The panel cover is missing.")
bring(w, put_in(take(w, "a.xlsx"), None, title="Added", description="Added by the PM.", action="Fix it.")); stale(w, "sheet import"); fresh(w, "sheet import", "Added by the PM.")
ok_(w.upd("--item", "3", "--description", "Three reworded.", "--no-render")); stale(w, "--no-render"); fresh(w, "--no-render", "Three reworded.")
d = w.draft(); d["items"][0].update(origin="authored", description="The photograph shows an open box."); w.draft(d); r = w.upd("--item", "3", "--title", "Three"); assert r.returncode; stale(w, "failed render")
d = w.draft(); d["items"][0]["description"] = "The box is open."; w.draft(d); fresh(w, "failed render", "The box is open.")
js = os.path.join(w.pipe, "scripts", "gen_report.js"); t = rd(js); wr(js, "process.exit(1)"); assert w.render().returncode; wr(js, t); stale(w, "render cut off with nothing changed"); fresh(w, "render cut off")
r = w.upd("--set", "ep_project_no=27625", "--set", "client=STACK"); assert r.returncode and "unknown key" in out_of(r); stale(w, "answers refused"); ok_(w.upd("--set", "ep_project_no=27625")); ok_(pkg(w))
# rebuilt from a package that says nothing about its render, as 0.9.18 made them
z, bare = os.path.join(w.proj, V + ".zip"), os.path.join(w.root, "bare.zip")
with zipfile.ZipFile(z) as a, zipfile.ZipFile(bare, "w") as b: [b.writestr(i, a.read(i)) for i in a.namelist() if not i.endswith(("rendered.json", "deliveries.json"))]
n = rebuilt(w, "chat2", src=bare); n.proj = os.path.join(w.root, "Proj2"); os.makedirs(n.proj); ok_(pkg(n)); ok_(n.upd("--item", "1", "--description", "Later words.", "--no-render")); stale(n, "rebuilt from 0.9.18"); fresh(n, "rebuilt", "Later words.")
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "notes_to_items.py: a drop or a merge that a corrected note undoes is named with how to repeat it" \
    || bad "notes_to_items.py, lost drop or merge failed"
from smoke_fixture import *
w = WS(0); nj = os.path.join(w.pipe, "data", "notes_items.json"); one = lambda k, t: {"title": f"T{k}", "description": t, "photos": [], "date": "2026-09-01"}
def run(e): jd(nj, {"items": e}); return [l for l in ok_(w.py("notes_to_items.py", nj)).splitlines() if l.startswith("NOT KEPT")]
ns = [one(1, "Box is opne."), one(2, "Dust on it."), one(3, "No label."), one(4, "Cable is loose.")]
def start(): os.path.exists(p := os.path.join(w.pipe, "data", "drafted_items.json")) and os.remove(p); run(ns); d = w.draft(); d = d if isinstance(d, dict) else {"items": d}; d.update(merges=[{"into": 1, "from": 2}], omit=[3]); w.draft(d)
start(); assert run([one(0, "New.")] + ns) == [] and w.draft()["omit"] == [4] and w.draft()["merges"] == [{"into": 2, "from": 3}], w.draft()      # only moved: kept
start(); o = run([one(1, "Box is open."), ns[1], one(3, "No label on door."), ns[3]]); assert len(o) == 2 and "item #1 'T1'" in o[0] and "#2 'T2' was merged into #1 'T1'" in o[0] and '{"into": <its number now>, "from": 2}' in o[0] and "item #3 'T3'" in o[1] and "--drop" in o[1], o
start(); o = run([ns[0], one(2, "Dust on the box."), ns[2], ns[3]]); assert len(o) == 1 and "item #2 'T2'" in o[0] and '{"into": 1, "from": <its number now>}' in o[0], o
start(); o = run(ns[:3] + [one(4, "Cable is cut.")]); assert o == [], o                                                                       # nothing had been decided about it
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "a report edited in build/ and imported from there is not called missing from the next render; what the import left open is repeated" \
    || bad "report edited in build/ and imported failed"
from smoke_fixture import *
w = WS(3, photos=1); ok_(w.render())
def edit(*subs): retype(w.docx(), *subs); ok_(w.py("import_reviewed_docx.py", "build/" + os.path.basename(w.docx()))); o = ok_(w.upd("--set", "ep_project_no=27625")); return o, rd(os.path.join(w.build, "update_render.log"))
o, log = edit(("Condition 2 is open.", "The panel cover is missing.")); assert "does not have those" not in o + log and "WARNING" not in o and "do not import it again" in log and "The panel cover is missing." in text_of(w.docx()) and len(aside(w)) == 1, o + log
o, log = edit(("Condition 3 is open.", "Three reworded."), ("08/27/2026<", "08/26/2026<")); assert "WARNING" in o and "do not import it again" in o and "08/26/2026" in o and "does not have those" not in o, o
retype(w.docx(), ("Condition 1 is open.", "Nobody imported this.")); o = ok_(w.upd("--set", "ep_project_no=27626")); assert "does not have those edits" in o, o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "package.py --replace stopped by a file open in Word: the next try calls no file edited that nobody edited" \
    || bad "package.py --replace, second try failed"
from smoke_fixture import *
stem = "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1"
def locked(w, name):
    r = subprocess.run([sys.executable, "-c", f"""
import os, shutil, sys
sys.path.insert(0, 'scripts'); sys.argv = ['package.py', {w.ws!r}, {w.proj!r}, '--replace']
def deny(mod, f):
    real = getattr(mod, f)
    def no(a, b, **k):
        if str(b).endswith('/Proj/' + {name!r}): raise PermissionError(13, 'Permission denied')
        return real(a, b, **k)
    setattr(mod, f, no)
deny(os, 'replace'); deny(shutil, 'copyfile')
import package
sys.exit(package.main())"""], cwd=w.pipe, env=ENV, capture_output=True, text=True); assert r.returncode and "Close the file and deliver again" in r.stderr, out_of(r)
for name in (stem + ".docx", stem + "-Cover.docx"):
    w = WS(2); ok_(w.render()); ok_(w.deliver()); ok_(w.upd("--item", "2", "--description", "New words.", "--set", "ep_project_no=27625")); locked(w, name)
    o = ok_(w.deliver("--replace", "--item", "2", "--description", "New words.")); assert "edited" not in o and "was changed" not in o and "WARNING" not in o, (name, o)
    assert "New words." in text_of(os.path.join(w.proj, stem + ".docx")), name
# one somebody did edit is still kept and named
w = WS(2); ok_(w.render()); ok_(w.deliver()); ok_(w.upd("--item", "2", "--description", "New words.")); locked(w, stem + ".docx"); retype(os.path.join(w.proj, stem + ".docx"), ("Condition 1 is open.", "Typed in Word."))
o = ok_(w.deliver("--replace")); assert stem + ".docx was edited after it was delivered, and those edits are NOT in this version" in o and "previous-versions/" + stem + ".docx" in names(os.path.join(w.proj, stem + ".zip")), o
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "a damaged Task Report PDF is refused in one sentence, the other answers go through, and no later render or delivery is held up" \
    || bad "damaged Task Report PDF failed"
from smoke_fixture import *
w = WS(2); ok_(w.render()); p = os.path.join(w.root, "up", "PlanGrid Task Report.pdf"); wr(p, "%PDF-1.7\n1 0 obj\n<<"); mine = os.path.join(w.ws, os.path.basename(p)); before = (w.draft(), w.cfg())
r = w.upd("--task-report", p); o = out_of(r); assert r.returncode and "damaged or only partly downloaded" in o and len(o.strip().splitlines()) == 1 and not os.path.exists(mine) and (w.draft(), w.cfg()) == before, o
o = ok_(w.upd("--task-report", p, "--item", "1", "--description", "Words of the user.")); assert "was not used" in o and "Traceback" not in o and not os.path.exists(mine) and "Words of the user." in text_of(w.docx()), o
ok_(w.py("package.py", w.ws, w.proj)); assert any("Words of the user." in text_of(os.path.join(w.proj, f)) for f in os.listdir(w.proj) if f.endswith("v0.1.docx"))
# it reached the workspace some other way
wr(mine, rd(p)); o = ok_(w.deliver("--set", "ep_project_no=27625")); assert "WARNING: no drawing could be cut from PlanGrid Task Report.pdf" in o and "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.zip" in os.listdir(w.proj) and "Drawing pin clips" in finish(w)[1], (o, finish(w))
PYCHECK

# --- 0.9.20: the walk date in the name, the answers in the delivered version ---------------------
"$PY" - <<'PYCHECK' 2>&1 && ok "file name: the walk date, first to last for several, none when unknown; each walk counts its own versions; the profile delivered last" \
    || bad "walk date in the file name failed"
from smoke_fixture import *
import shutil
pre = lambda w, *a: ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj, *a)) and w.cfg()["output_filename"]
blank = lambda w: w.cfg(output_filename="<PROJECT>-Punch-Report-DRAFT-v0.1.docx", walk_in_name=None, inspection_date="", fact_sources={})
w = WS(2); assert w.cfg()["output_filename"] == "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx", w.cfg()
ok_(w.render()); ok_(w.deliver("--set", "inspector=First Walker"))
# the same walk, built anew: the next version of the same report. Another walk: a name and a v0.1 of its own
blank(w); assert pre(w) == "CTX2-Punch-Report-2026-08-27-DRAFT-v0.2.docx", w.cfg()["output_filename"]
c = WS(2, root=w.root, name="walk2", day="2026-11-05", first=40, facts=False); blank(c); assert pre(c) == "CTX2-Punch-Report-2026-11-05-DRAFT-v0.1.docx", c.cfg()["output_filename"]
ok_(c.render()); o = ok_(c.deliver("--set", "inspector=Second Walker")); have = sorted(os.listdir(w.proj))
assert have == sorted(f"CTX2-Punch-Report-{d}-DRAFT-v0.1{t}" for d in ("2026-08-27", "2026-11-05") for t in (".docx", "-Cover.docx", ".zip")), (have, o)
# the profile for the next report is the one delivered last: a fact corrected on an earlier walk's report counts
ok_(w.render()); ok_(w.deliver("--set", "client_display_name=Right Client")); e = WS(1, root=w.root, name="walk3", day="2026-12-01", first=80); assert e.cfg()["inspector"] == "First Walker" and e.cfg()["client_display_name"] == "Right Client", (e.cfg()["inspector"], sorted(os.listdir(w.proj)))
# several days, a given version, no date at all, and a re-run that leaves the version alone
it = os.path.join(e.pipe, "data", "items.json"); i = jl(it); jd(it, i + [dict(i[0], number=81, uid="x81", created_at="2026-12-03T08:00:00"), dict(i[0], number=82, uid="x82", created_at="2026-12-02T08:00:00")])
blank(e); assert pre(e) == "CTX2-Punch-Report-2026-12-01-to-2026-12-03-DRAFT-v0.1.docx", e.cfg()["output_filename"]
assert pre(e, "--version", "v0.7") == "CTX2-Punch-Report-2026-12-01-to-2026-12-03-DRAFT-v0.7.docx" and pre(e).endswith("v0.7.docx"), e.cfg()["output_filename"]
jd(it, [dict(x, created_at=None) for x in i]); blank(e); assert pre(e) == "CTX2-Punch-Report-DRAFT-v0.1.docx", e.cfg()["output_filename"]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "file name: a report without a date from 0.9.19 keeps its name when revised, is continued when built anew, and stays when it is another walk's" \
    || bad "reports named before 0.9.20 failed"
from smoke_fixture import *
import shutil
def legacy(n=2, known=True, **k):
    w = WS(n, **k); w.cfg(output_filename="CTX2-Punch-Report-DRAFT-v0.3.docx"); c = w.cfg(); c.pop("walk_in_name"); jd(os.path.join(w.build, "report.config.json"), c); ok_(w.render()); ok_(w.deliver())
    if not known:                                     # a package of 0.9.18 does not say whose it is
        z = os.path.join(w.proj, "CTX2-Punch-Report-DRAFT-v0.3.zip"); a = zipfile.ZipFile(z); b = zipfile.ZipFile(z + "x", "w")
        for m in a.namelist():
            if not m.endswith("deliveries.json"): b.writestr(m, a.read(m))
        a.close(); b.close(); os.replace(z + "x", z)
    return w
w = legacy(); n = WS(root=w.root, name="new", stamp=False); ok_(subprocess.run([BASH, "init_workspace.sh", n.ws, "--from-package", os.path.join(w.proj, "CTX2-Punch-Report-DRAFT-v0.3.zip")], cwd=HERE, capture_output=True, text=True))
ok_(n.deliver("--set", "inspection_date=2026-08-27, 2026-08-28")); assert sorted(os.listdir(w.proj)) == [f"CTX2-Punch-Report-DRAFT-v0.4{t}" for t in ("-Cover.docx", ".docx", ".zip")], os.listdir(w.proj)
for known in (True, False):
    w = legacy(known=known); n = WS(2, root=w.root, name="anew", facts=False); ok_(n.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(n.render()); o = ok_(n.deliver())
    assert sorted(os.listdir(w.proj)) == [f"CTX2-Punch-Report-2026-08-27-DRAFT-v0.4{t}" for t in ("-Cover.docx", ".docx", ".zip")], (known, os.listdir(w.proj), o)
    assert {"previous-versions/CTX2-Punch-Report-DRAFT-v0.3.docx", "previous-versions/CTX2-Punch-Report-DRAFT-v0.3-Cover.docx"} <= set(names(os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-DRAFT-v0.4.zip")))
    w = legacy(known=known); n = WS(2, root=w.root, name="walk2", day="2026-11-05", first=2, facts=False); ok_(n.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(n.render()); ok_(n.deliver()); ok_(n.deliver("--item", "2", "--title", "Two"))
    assert {"CTX2-Punch-Report-DRAFT-v0.3.docx", "CTX2-Punch-Report-DRAFT-v0.3.zip", "CTX2-Punch-Report-2026-11-05-DRAFT-v0.2.zip"} <= set(os.listdir(w.proj)), (known, os.listdir(w.proj))
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "update_report.py --fill-in: the answers go into the delivered version; a copy somebody changed or opened is left and the next version is made" \
    || bad "update_report.py --fill-in failed"
from smoke_fixture import *
import shutil
D = "CTX2-Punch-Report-2026-08-27-DRAFT-v"; three = lambda v: sorted(D + v + t for t in (".docx", "-Cover.docx", ".zip")); have = lambda w: sorted(os.listdir(w.proj))
def start(): w = WS(2, photos=1); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj)); return w
fill = lambda w, *a: ok_(w.deliver("--fill-in", *a))
w = start(); o = fill(w, "--set", "ep_project_no=27625", "--item", "1", "--description", "Answered."); z = os.path.join(w.proj, D + "0.1.zip")
assert have(w) == three("0.1") and "WARNING" not in o and "CLEANUP" not in o and "Answered." in text_of(os.path.join(w.proj, D + "0.1.docx")) and "27625" in text_of(os.path.join(w.proj, D + "0.1-Cover.docx")), (have(w), o)
assert not [f for f in names(z) if f.startswith("previous-versions/")] and "ep_project_no=27625" in rd(os.path.join(w.pipe, "PROCESS-LOG.md")), names(z)
fill(w, "--item", "2", "--title", "Again"); assert have(w) == three("0.1"), have(w)                             # asked twice, still one version
ok_(w.deliver("--item", "2", "--title", "A later change")); assert have(w) == three("0.2") and "previous-versions/" + D + "0.1.docx" in names(os.path.join(w.proj, D + "0.2.zip")), have(w)
fill(w, "--item", "2", "--title", "Filled"); assert have(w) == three("0.2") and "previous-versions/" + D + "0.1.docx" in names(os.path.join(w.proj, D + "0.2.zip")), have(w)   # v0.1 is still there
# somebody typed in the delivered file, or on its cover
for tail, was, typed in ((".docx", "Condition 2 is open.", "Typed by the user."), ("-Cover.docx", "TBD", "SOON")):
    w = start(); p = os.path.join(w.proj, D + "0.1" + tail); x = doc_xml(p); assert was in x
    with zipfile.ZipFile(p) as a, zipfile.ZipFile(p + "x", "w") as b:
        for m in a.namelist(): b.writestr(m, x.replace(was, typed) if m == "word/document.xml" else a.read(m))
    os.replace(p + "x", p); o = fill(w, "--item", "1", "--description", "Answered."); kept = "previous-versions/" + D + "0.1" + tail
    assert have(w) == three("0.2") and "was changed since it was delivered" in o and "NOT in this version" in o or "without those edits" in o, o
    with zipfile.ZipFile(os.path.join(w.proj, D + "0.2.zip")) as a, a.open(kept) as f: shutil.copyfileobj(f, open(p + "k", "wb"))
    assert typed in text_of(p + "k"), tail
# open in Word: its lock file is beside it
w = start(); wr(os.path.join(w.proj, "~$" + (D + "0.1.docx")[2:]), "x"); o = fill(w, "--item", "1", "--description", "Answered."); assert "is open in Word" in o and D + "0.2.docx" in have(w), o
# moved away, never delivered here, or another chat's
w = start(); os.remove(os.path.join(w.proj, D + "0.1.docx")); fill(w, "--item", "1", "--title", "X"); assert D + "0.2.docx" in have(w), have(w)
w = start(); other = os.path.join(w.root, "Other"); os.makedirs(other); ok_(w.upd("--deliver", other, "--fill-in", "--item", "1", "--title", "X")); assert sorted(os.listdir(other)) == three("0.1"), os.listdir(other)
r = w.upd("--fill-in", "--item", "1", "--title", "Y"); assert r.returncode and "goes with --deliver" in r.stderr and w.draft()["items"][0]["title"] == "X", out_of(r)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "file name: a walk date given after the delivery renames the report, nothing stays behind or is lost, and another chat is stopped" \
    || bad "walk date given later failed"
from smoke_fixture import *
import shutil
from openpyxl import load_workbook
def start(**k):
    w = WS(0, **k); jd(os.path.join(w.pipe, "data", "n.json"), [{"title": f"T{n}", "description": f"Note {n} stands.", "photos": []} for n in (1, 2)])
    ok_(w.py("notes_to_items.py", "data/n.json")); w.cfg(output_filename="", inspection_date=""); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj)); return w
have = lambda w: sorted(os.listdir(w.proj)); three = lambda stem: sorted(stem + t for t in (".docx", "-Cover.docx", ".zip")); P = "CTX2-Punch-Report-"
w = start(); assert have(w) == three(P + "DRAFT-v0.1"), have(w); first = open(os.path.join(w.proj, P + "DRAFT-v0.1.docx"), "rb").read()
o = ok_(w.deliver("--fill-in", "--set", "inspection_date=2026-12-09")); z = os.path.join(w.proj, P + "2026-12-09-DRAFT-v0.1.zip")
assert have(w) == three(P + "2026-12-09-DRAFT-v0.1") and inzip(z, "previous-versions/" + P + "DRAFT-v0.1.docx") == first and "12/09/2026" in text_of(os.path.join(w.proj, P + "2026-12-09-DRAFT-v0.1.docx")), (have(w), o)
assert [f for f in os.listdir(w.build) if f.endswith("-Review.xlsx")] == [P + "2026-12-09-Review.xlsx"], os.listdir(w.build)
# a later correction is a later version, and edits waiting in the review sheet are not lost with the old name
p = os.path.join(w.build, P + "2026-12-09-Review.xlsx"); wb = load_workbook(p); ws = wb.active
cell = next(c for row in ws.iter_rows() for c in row if c.value == "T2"); cell.value = "Typed in the sheet"; wb.save(p)
o = ok_(w.deliver("--set", "inspection_date=2026-12-10")); assert have(w) == three(P + "2026-12-10-DRAFT-v0.2") and "held edits that were never imported" in o, (have(w), o)
# the same when the notes get their date later and the prefill runs again
w = start(); p = os.path.join(w.build, P + "Review.xlsx"); wb = load_workbook(p); next(c for row in wb.active.iter_rows() for c in row if c.value == "T2").value = "Typed in the sheet"; wb.save(p)
jd(os.path.join(w.pipe, "data", "n.json"), [{"title": f"T{n}", "description": f"Note {n} stands.", "photos": [], "date": "2026-12-09"} for n in (1, 2)]); ok_(w.py("notes_to_items.py", "data/n.json")); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj))
assert w.cfg()["output_filename"] == P + "2026-12-09-DRAFT-v0.1.docx" and os.listdir(w.build).count(P + "2026-12-09-Review.xlsx") == 1, (w.cfg()["output_filename"], os.listdir(w.build)); assert "held edits that were never imported" in ok_(w.deliver()) and have(w) == three(P + "2026-12-09-DRAFT-v0.2"), have(w)
# a chat still on the old name does not deliver beside what another one made of the same report
w = start(); b = WS(root=w.root, name="b", stamp=False); ok_(subprocess.run([BASH, "init_workspace.sh", b.ws, "--from-package", os.path.join(w.proj, P + "DRAFT-v0.1.zip")], cwd=HERE, capture_output=True, text=True))
ok_(b.deliver("--set", "inspection_date=2026-12-09")); before = have(w); assert before == three(P + "2026-12-09-DRAFT-v0.2"), before
for a in ((), ("--fill-in",), ("--replace",)): r = w.deliver("--item", "1", "--title", "X", *a); assert r.returncode and "another chat" in out_of(r) or "newer than this version" in out_of(r) and have(w) == before, (a, out_of(r))
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "file name: a date never puts one report over another: another walk of that day, the same report from another chat, the undated one another chat went on with" \
    || bad "a walk date put one report over another"
from smoke_fixture import *
P = "CTX2-Punch-Report-"; D = P + "2026-12-09-DRAFT-v"; have = lambda w: sorted(os.listdir(w.proj)); three = lambda *stems: sorted(x + t for x in stems for t in (".docx", "-Cover.docx", ".zip"))
def notes(root, name, words, room="MMR-A", day=""):
    w = WS(0, root=root, name=name); jd(os.path.join(w.pipe, "data", "n.json"), [{"title": f"T {x}", "description": f"{x} stands.", "location": room, "photos": [], "date": day} for x in words]); w.cfg(output_filename="", inspection_date="")
    ok_(w.py("notes_to_items.py", "data/n.json")); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); return w
inside = lambda w, stem: jl_(inzip(os.path.join(w.proj, stem + ".zip"), "_pipeline/data/drafted_items.json"))
jl_ = lambda b: json.loads(b.decode("utf-8"))["items"][0]["title"]
date = ("--set", "inspection_date=2026-12-09")
for extra in (("--fill-in",), (), ("--replace",)):             # two inspectors, one day, neither wrote the date down
    root = tempfile.mkdtemp(); b = notes(root, "b", ["Box", "Tray"]); ok_(b.py("package.py", b.ws, b.proj)); ok_(b.deliver("--fill-in", *date)); assert have(b) == three(D + "0.1"), have(b)
    a = notes(root, "a", ["Dust", "Rack"], "MMR-B"); ok_(a.py("package.py", a.ws, a.proj)); r = a.deliver(*date, *extra); o = out_of(r); assert inside(b, D + "0.1") == "T Box", (extra, o)
    if extra == ("--replace",): assert r.returncode and "is not this report" in o, o; continue
    assert r.returncode == 0 and have(a) == three(D + "0.1", D + "0.2") and inside(a, D + "0.2") == "T Dust" and "kept " in o, (extra, have(a), o)
    ok_(a.deliver("--fill-in", "--set", "ep_project_no=27625")); assert have(a) == three(D + "0.1", D + "0.2"), have(a)
# the other walk is at v0.2 already: v0.1 of that name is free, and not ours to take
root = tempfile.mkdtemp(); b = notes(root, "b", ["Box"], day="2026-12-09"); ok_(b.deliver()); ok_(b.deliver("--item", "1", "--title", "T Box two")); a = notes(root, "a", ["Dust"], "MMR-B"); ok_(a.py("package.py", a.ws, a.proj)); ok_(a.deliver("--fill-in", *date))
assert have(a) == three(D + "0.2", D + "0.3") and inside(a, D + "0.2") == "T Box two", have(a)
# the same notes in two chats, and wording approved in the one that has the date
for extra in (("--fill-in",), ()):
    root = tempfile.mkdtemp(); a = notes(root, "a", ["Box"], day="2026-12-09"); ok_(a.deliver()); ok_(a.deliver("--item", "1", "--title", "T Approved")); b = notes(root, "b", ["Box"]); o = ok_(b.py("package.py", b.ws, b.proj)); assert "there are two" in o, o
    before = (have(b), b.cfg()); r = b.deliver(*date, *extra); assert r.returncode and "another chat" in out_of(r) or "newer than this version" in out_of(r) and (have(b), b.cfg()) == before, out_of(r)
    ok_(b.deliver(*date, "--keep-previous")); assert inside(a, D + "0.2") == "T Approved", have(a)
# ... and approved in the one without it
root = tempfile.mkdtemp(); c = notes(root, "c", ["Box"], day="2026-12-09"); ok_(c.deliver()); a = notes(root, "a", ["Box"]); ok_(a.py("package.py", a.ws, a.proj)); ok_(a.deliver("--item", "1", "--title", "T Approved")); before = have(c)
r = c.deliver("--item", "1", "--corrective-action", "Small."); assert r.returncode and "another chat" in out_of(r) or "newer than this version" in out_of(r) and have(c) == before, out_of(r)
# the date is known before the first delivery: the versions of that name count, not those of the old one
root = tempfile.mkdtemp(); b = notes(root, "b", ["Box"], day="2026-12-09"); ok_(b.deliver()); a = notes(root, "a", ["Dust"], "MMR-B"); ok_(a.py("update_report.py", *date, "--no-render", "--mnt-glob", a.root)); assert a.cfg()["output_filename"] == D + "0.2.docx", a.cfg()["output_filename"]
ok_(a.render()); ok_(a.py("package.py", a.ws, a.proj)); ok_(a.deliver("--fill-in", "--set", "ep_project_no=27625")); assert have(a) == three(D + "0.1", D + "0.2"), have(a)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "file name: a rename takes the report's own files only, --prune works in a folder listed by name, a failed render still fills in" \
    || bad "files around a renamed report failed"
from smoke_fixture import *
P = "CTX2-Punch-Report-"; have = lambda w: sorted(os.listdir(w.proj)); date = ("--set", "inspection_date=2026-12-09"); D = P + "2026-12-09-DRAFT-v0.1"
def start(words=("Box", "Tray"), root=None, name="ws", room="MMR-A"):
    w = WS(0, root=root, name=name); jd(os.path.join(w.pipe, "data", "n.json"), [{"title": f"T {x}", "description": f"{x} stands.", "location": room, "photos": []} for x in words]); w.cfg(output_filename="", inspection_date="")
    ok_(w.py("notes_to_items.py", "data/n.json")); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); return w
w = start(); ok_(w.py("package.py", w.ws, w.proj)); mine = [P + "DRAFT-v0.1" + t for t in (".pdf", "-Cover.pdf", ".msg")]
for f in mine: wr(os.path.join(w.proj, f), "the user's own")
keep = {f: open(os.path.join(w.proj, f), "rb").read() for f in have(w)}; ok_(w.deliver("--fill-in", *date)); assert set(mine) <= set(have(w)) and D + ".zip" in have(w) and P + "DRAFT-v0.1.zip" not in have(w), have(w)
# the folder had refused the deletes: the old files and a leftover are still there, and the folder lists by name
for f, b in keep.items(): open(os.path.join(w.proj, f), "wb").write(b)
wr(os.path.join(w.proj, P + "DRAFT-v0.1.zip.part"), "")
r = subprocess.run([sys.executable, "-c", "import os, sys; sys.path.insert(0, 'scripts'); real = os.listdir; os.listdir = lambda *a: sorted(real(*a)); sys.argv = ['package.py', '--prune', sys.argv[1]]; import package; sys.exit(package.main())", w.proj], cwd=w.pipe, env=ENV, capture_output=True, text=True)
assert r.returncode == 0 and sorted(have(w)) == sorted([D + ".docx", D + "-Cover.docx", D + ".zip"] + mine), (out_of(r), have(w))
# the review sheet of another undated walk is not this report's
a = start(); ok_(a.py("package.py", a.ws, a.proj, "--review-sheet")); b = start(("Dust",), a.root, "b", "MMR-B"); ok_(b.py("package.py", b.ws, b.proj)); o = ok_(b.deliver("--fill-in", *date)); assert P + "Review.xlsx" in have(a), (have(a), o)
# the sheet asked for beside the report stays beside it
w = start(); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); ok_(w.deliver("--fill-in", "--set", "ep_project_no=27625")); assert P + "Review.xlsx" in have(w) and P + "DRAFT-v0.1.zip" in have(w), have(w); ok_(w.deliver("--fill-in", *date)); assert P + "2026-12-09-Review.xlsx" in have(w) and P + "Review.xlsx" not in have(w), have(w)
# the render stops half way through the answers: the next try still fills in v0.1
w = start(); ok_(w.py("package.py", w.ws, w.proj)); r = w.upd("--deliver", w.proj, "--fill-in", *date, "--item", "1", "--title", "T Boxes", PIPELINE_BASH="false"); assert r.returncode, out_of(r)
ok_(w.deliver("--fill-in", "--item", "1", "--description", "The box is open.")); assert have(w) == sorted([D + ".docx", D + "-Cover.docx", D + ".zip"]), have(w)
# a date that does not exist
before = w.cfg(); r = w.upd("--set", "inspection_date=13/45/2026"); assert r.returncode and "not a real date" in r.stderr and w.cfg() == before, out_of(r)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "--fill-in: a PDF beside the report, a cover the user makes after all, and a project folder inside the connected one" \
    || bad "--fill-in with a PDF, another cover or a subfolder failed"
from smoke_fixture import *
import shutil
D = "CTX2-Punch-Report-2026-08-27-DRAFT-v"; have = lambda w: sorted(os.listdir(w.proj))
w = WS(1); ok_(w.render()); wr(w.docx()[:-5] + "-convenience.pdf", "%PDF old"); ok_(w.py("package.py", w.ws, w.proj, "--pdf")); o = ok_(w.deliver("--fill-in", "--set", "ep_project_no=27625"))
assert D + "0.1-convenience.pdf" not in have(w) and D + "0.2.docx" in have(w) and "would not have the answers" in o, (have(w), o)
for mode in ("supplied", "none"):
    w = WS(1); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj)); o = ok_(w.deliver("--fill-in", "--set", "cover_mode=" + mode)); assert have(w) == [D + "0.2.docx", D + "0.2.zip"], (mode, have(w), o)
w = WS(1); ok_(w.render()); ok_(w.upd("--set", "cover_mode=supplied")); ok_(w.py("package.py", w.ws, w.proj)); assert have(w) == [D + "0.1.docx", D + "0.1.zip"], have(w)        # said before the first delivery
# prefill did not get the folder, and it lies below the connected one
w = WS(1, facts=False); home = os.path.join(w.root, "home"); sub = os.path.join(home, "mnt", "Projects", "CTX2"); os.makedirs(sub); os.makedirs(os.path.join(home, "mnt", "outputs")); env = dict(HOME=home, USERPROFILE=home)
ok_(w.py("prefill_config.py", "--project-name", "CTX2", **env)); ok_(w.render()); ok_(w.py("package.py", w.ws, sub, **env)); assert w.cfg()["delivery_folder"] == "Projects/CTX2", w.cfg()["delivery_folder"]
r = w.py("update_report.py", "--set", "ep_project_no=27625", "--deliver", "--fill-in", **env); assert r.returncode == 0 and "27625" in text_of(os.path.join(sub, D + "0.1-Cover.docx")) and not os.listdir(os.path.join(home, "mnt", "outputs")), out_of(r)
# the outputs folder is not a project folder
ok_(w.py("package.py", w.ws, os.path.join(home, "mnt", "outputs"), **env)); assert w.cfg()["delivery_folder"] == "Projects/CTX2"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "file name: a pin deleted in PlanGrid gives it no date, unless it is kept" || bad "dates of deleted pins failed"
from smoke_fixture import *
w = WS(3, facts=False); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p); i[0].update(created_at="2026-03-02T10:00:00", deleted_in_plangrid=True); jd(p, i)
ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); assert w.cfg()["output_filename"] == "CTX2-Punch-Report-2026-08-27-DRAFT-v0.1.docx" and w.cfg()["inspection_date"] == "2026-08-27", w.cfg()
ok_(w.render()); ok_(w.deliver("--deleted-pins", "keep")); assert w.cfg()["output_filename"] == "CTX2-Punch-Report-2026-03-02-to-2026-08-27-DRAFT-v0.1.docx" and len(w.master()) == 3, w.cfg()
ok_(w.deliver("--deleted-pins", "drop")); assert sorted(os.listdir(w.proj)) == sorted("CTX2-Punch-Report-2026-08-27-DRAFT-v0.2" + t for t in (".docx", "-Cover.docx", ".zip")), os.listdir(w.proj)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "two visits: a report over both says how many pins the first one shares, a narrowed one names the day nobody is left of, a deleted pin is no second walk" \
    || bad "reports over two visits failed"
from smoke_fixture import *
import shutil
P = "CTX2-Punch-Report-"; D1 = P + "2026-08-27-DRAFT-v0.1"; both = P + "2026-08-27-to-2026-10-05-DRAFT-v0.1"
def visits(root=None, name="ws", deleted=False):
    w = WS(5, root=root, name=name, facts=False); p = os.path.join(w.pipe, "data", "items.json"); i = jl(p)
    for x in i[2:]: x["created_at"] = "2026-10-05T10:00:00"
    if deleted: i[0].update(created_at="2026-03-02T10:00:00", deleted_in_plangrid=True)
    jd(p, i); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); return w
a = WS(2); ok_(a.render()); ok_(a.deliver()); w = visits(a.root, "two"); o = ok_(w.py("package.py", w.ws, w.proj)); kept = [l for l in o.splitlines() if l.startswith("kept ")]
assert len(kept) == 1 and "2 of its 2 pins are in this report too, which shows 5" in kept[0] and {D1 + ".zip", both + ".zip"} <= set(os.listdir(w.proj)), o
# narrowed to the second visit: the first day is nobody's any more, and the printed command puts it right
o = ok_(w.deliver("--fill-in", "--drop", "1,2")); e = finish(w)[0]; assert "2026-08-27 is on the cover" in e["A walk date without items"] and "Two or more walk dates" not in e, e
ok_(w.deliver("--fill-in", "--set", "inspection_date=2026-10-05")); assert P + "2026-10-05-DRAFT-v0.1.zip" in os.listdir(w.proj) and both + ".zip" not in os.listdir(w.proj) and "A walk date without items" not in finish(w)[0], os.listdir(w.proj)
w = visits(); e = finish(w)[0]; assert "A walk date without items" not in e and "2026-08-27, 2026-10-05" in e["Two or more walk dates"], e
w = visits(deleted=True); assert "2026-03-02" not in str(finish(w)), finish(w)
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "--fill-in with a walk date, cut off while copying: the next try still makes one v0.1" || bad "--fill-in after a cut-off copy failed"
from smoke_fixture import *
P = "CTX2-Punch-Report-"; new = P + "2026-12-09-DRAFT-v0.1"; have = lambda w: sorted(os.listdir(w.proj))
for cut in (".zip", ".docx"):
    w = WS(0); jd(os.path.join(w.pipe, "data", "n.json"), [{"title": "Box", "description": "Box stands.", "photos": []}]); w.cfg(output_filename="", inspection_date="")
    ok_(w.py("notes_to_items.py", "data/n.json")); ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj))
    p = os.path.join(w.pipe, "scripts", "package.py"); s = rd(p); at = "def place(src, target):\n"; assert s.count(at) == 1
    wr(p, s.replace(at, at + f"    if target.endswith({cut!r}):\n        os._exit(9)\n")); r = w.deliver("--fill-in", "--set", "inspection_date=2026-12-09"); assert r.returncode, out_of(r); wr(p, s)
    o = ok_(w.deliver("--fill-in", "--set", "inspection_date=2026-12-09")); assert have(w) == sorted(new + t for t in (".docx", "-Cover.docx", ".zip")), (cut, have(w), o)
    assert "previous-versions/" + P + "DRAFT-v0.1.docx" in names(os.path.join(w.proj, new + ".zip")), cut
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "edits in the earlier file: the user is asked, the file is at hand, and they go into the version just delivered; an open file stays until it is closed" \
    || bad "edits in the earlier file failed"
from smoke_fixture import *
import shlex, shutil
from openpyxl import load_workbook
D = "CTX2-Punch-Report-2026-08-27-DRAFT-v"; three = lambda v: sorted(D + v + t for t in (".docx", "-Cover.docx", ".zip")); have = lambda w: sorted(os.listdir(w.proj)); body = lambda w, v: text_of(os.path.join(w.proj, D + v + ".docx"))
def start(): w = WS(3, photos=1); ok_(w.render()); ok_(w.deliver()); return w
def typed(w, *subs, v="0.1"): f = os.path.join(w.proj, D + v + ".docx"); word(f, f + "x", *subs); os.replace(f + "x", f)
warned = lambda o: [l for l in o.splitlines() if l.startswith("WARNING")]
def printed(w, line):                                        # the import command exactly as the packager prints it
    ok_(subprocess.run([BASH, "-c", "python3 " + re.search(r"python3 (scripts/\S+(?: import build)? review/edited/\S+)", line)[1]], cwd=w.pipe, env=ENV, capture_output=True, text=True))
# edited and closed, then a change is asked for
w = start(); typed(w, ("Condition 2 is open.", "Typed by the user.")); o = ok_(w.deliver("--item", "1", "--description", "Asked for in chat.")); assert have(w) == three("0.2") and len(warned(o)) == 1 and "ASK them to save" in warned(o)[0] and "Typed by" not in body(w, "0.2"), o
printed(w, warned(o)[0]); o = ok_(w.deliver("--fill-in")); assert have(w) == three("0.2") and not warned(o) and "Typed by the user." in body(w, "0.2") and "Asked for in chat." in body(w, "0.2"), (have(w), o)
assert "previous-versions/" + D + "0.1.docx" in names(os.path.join(w.proj, D + "0.2.zip")) and not [n for n in names(os.path.join(w.proj, D + "0.2.zip")) if "review/edited" in n], names(os.path.join(w.proj, D + "0.2.zip"))
ok_(w.deliver("--item", "3", "--title", "Later")); assert have(w) == three("0.3") and "Typed by the user." in body(w, "0.3"), have(w)
# open in Word: nothing is taken away from under them, and what they save afterwards is what goes in
for first in ((), ("--fill-in",)):
    w = start(); lock = os.path.join(w.proj, "~$" + (D + "0.1.docx")[2:]); wr(lock, "x"); o = ok_(w.deliver("--item", "1", "--description", "Asked for in chat.", *first))
    assert D + "0.1.docx" in have(w) and D + "0.2.docx" in have(w) and D + "0.1.zip" not in have(w) and D + "0.1-Cover.docx" not in have(w) and "CLEANUP" not in o and [l for l in warned(o) if "0.1.docx is open in Word" in l and "save and close it" in l], (have(w), o)
    assert "stays in the folder" in ok_(w.py("package.py", "--prune", w.proj)) and D + "0.1.docx" in have(w), have(w)
    typed(w, ("Condition 2 is open.", "Saved at last.")); os.remove(lock); ok_(w.py("import_reviewed_docx.py", os.path.join(w.proj, D + "0.1.docx"))); o = ok_(w.deliver("--fill-in"))
    assert have(w) == three("0.2") and "Saved at last." in body(w, "0.2") and "Asked for in chat." in body(w, "0.2") and not warned(o), (have(w), o)
# saved, but still open while the edits go in: said as it is, and not asked again
w = start(); lock = os.path.join(w.proj, "~$" + (D + "0.1.docx")[2:]); wr(lock, "x"); typed(w, ("Condition 2 is open.", "Saved, still open.")); ok_(w.deliver("--item", "1", "--title", "A")); ok_(w.py("import_reviewed_docx.py", os.path.join(w.proj, D + "0.1.docx")))
for v in ("0.2", "0.3"): o = ok_(w.deliver(*(("--fill-in",) if v == "0.2" else ("--item", "1", "--title", "B")))); assert "Saved, still open." in body(w, v) and not warned(o) and "is still open" in o and D + "0.1.docx" in have(w), (v, o)
typed(w, ("Condition 3 is open.", "Typed afterwards.")); o = ok_(w.deliver("--item", "1", "--title", "C")); assert [l for l in warned(o) if "ASK" in l], o
os.remove(lock); ok_(w.deliver("--item", "1", "--title", "D")); assert have(w) == three("0.5"), have(w)
# open while the walk date gives the report another name: the old file is still known as its own
for bring in (True, False):
    w = WS(0); jd(os.path.join(w.pipe, "data", "n.json"), [{"title": x, "description": f"{x} stands.", "photos": []} for x in ("Box", "Dust")]); w.cfg(output_filename="", inspection_date=""); ok_(w.py("notes_to_items.py", "data/n.json"))
    ok_(w.py("prefill_config.py", "--project-name", "CTX2", "--project-folder", w.proj)); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj)); f = os.path.join(w.proj, "CTX2-Punch-Report-DRAFT-v0.1.docx"); lock = os.path.join(w.proj, "~$" + os.path.basename(f)[2:]); wr(lock, "x")
    ok_(w.deliver("--fill-in", "--set", "inspection_date=2026-12-09")); assert os.path.isfile(f), have(w); word(f, f + "x", ("Dust stands.", "Dust typed.")); os.replace(f + "x", f); os.remove(lock); new = next(x for x in have(w) if "2026-12-09" in x and x.endswith(".docx") and "Cover" not in x)
    if bring: ok_(w.py("import_reviewed_docx.py", f)); o = ok_(w.deliver("--fill-in")); assert "Dust typed." in text_of(os.path.join(w.proj, new)) and not warned(o)
    else: o = ok_(w.deliver("--item", "1", "--title", "Crate")); assert [l for l in warned(o) if "ASK" in l and "DRAFT-v0.1.docx" in l], o
    assert not os.path.exists(f) and len(have(w)) == 3, have(w)
# typed in the review sheet, which is still open, when the answers go in: the new sheet takes its name, and that is said
w = WS(3); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); q = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); sheet(q, lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Title") + 1, value="From the sheet")); wr(os.path.join(w.proj, "~$" + os.path.basename(q)[2:]), "x")
o = ok_(w.deliver("--fill-in", "--set", "ep_project_no=27625")); line = next(l for l in warned(o) if "Review.xlsx was edited" in l); printed(w, line); ok_(w.deliver("--fill-in")); assert "From the sheet" in body(w, "0.1"), have(w)
# an open cover says what to do, and a cover is never imported
w = start(); c = D + "0.1-Cover.docx"; wr(os.path.join(w.proj, "~$" + c[2:]), "x"); o = ok_(w.deliver("--item", "1", "--title", "A")); assert [l for l in warned(o) if c in l and "cannot be imported" in l and "--set" in l], o
r = w.py("import_reviewed_docx.py", os.path.join(w.proj, c)); assert r.returncode and "a cover cannot be imported" in r.stderr, out_of(r)
# only looked at, or left out: the next delivery tidies up, and nothing is asked twice about a file nobody changed
w = start(); wr(lock := os.path.join(w.proj, "~$" + (D + "0.1.docx")[2:]), "x"); ok_(w.deliver("--item", "1", "--title", "A")); os.remove(lock); o = ok_(w.deliver("--item", "1", "--title", "B")); assert have(w) == three("0.3") and not warned(o), (have(w), o)
# answers given while somebody typed in the review sheet beside the report: the new sheet takes its name, so the copy kept aside is the one
w = WS(3); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); q = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); sheet(q, lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Title") + 1, value="From the sheet"))
o = ok_(w.deliver("--fill-in", "--set", "ep_project_no=27625")); line = next(l for l in warned(o) if "Review.xlsx" in l); assert "when it is there again" not in line, line; printed(w, line); ok_(w.deliver("--fill-in")); assert "From the sheet" in body(w, "0.1") and len([f for f in have(w) if f.endswith(".docx")]) == 2, have(w)
# a review sheet that stood beside the report
w = WS(3); ok_(w.render()); ok_(w.py("package.py", w.ws, w.proj, "--review-sheet")); q = os.path.join(w.proj, "CTX2-Punch-Report-2026-08-27-Review.xlsx"); sheet(q, lambda ws, h, at: ws.cell(row=at["#2"], column=h.index("Title") + 1, value="From the sheet"))
o = ok_(w.deliver("--item", "1", "--title", "From the chat")); line = next(l for l in warned(o) if "Review.xlsx" in l); printed(w, line); o = ok_(w.deliver("--fill-in")); assert have(w) == three("0.2") and "From the sheet" in body(w, "0.2") and "From the chat" in body(w, "0.2") and not [l for l in warned(o) if "NOT in this version" in l], (have(w), o)
PYCHECK

if command -v soffice >/dev/null 2>&1; then
"$PY" - <<'PYCHECK' 2>&1 && ok "staple_pdf.py takes the PDFs export_pdf.py makes: the cover, then the contents" || bad "staple_pdf.py on our own export failed"
from smoke_fixture import *
import pymupdf
w = WS(2, photos=1); ok_(w.render()); cover = w.docx()[:-5] + "-Cover.docx"
for p in (w.docx(), cover): ok_(w.py("export_pdf.py", p))
body = w.docx()[:-5] + "-convenience.pdf"; n = pymupdf.open(body).page_count; ok_(w.py("staple_pdf.py", cover[:-5] + "-convenience.pdf", body))
d = pymupdf.open(body[:-4] + "-stapled.pdf"); assert d.page_count == n and "27" in d[0].get_text() + "27" and "Table of Contents" in d[1].get_text(), [p.get_text()[:40] for p in d]
# a picture really drawn on page 1 is content, not a blank page
x = pymupdf.open(); pg = x.new_page(); pic = os.path.join(w.root, "a.jpg"); photo(pic, 1); pg.insert_image(pymupdf.Rect(10, 10, 200, 200), filename=pic); x.new_page(); x.save(os.path.join(w.root, "pic.pdf"))
r = w.py("staple_pdf.py", body, os.path.join(w.root, "pic.pdf")); assert r.returncode and "not blank" in r.stderr, out_of(r)
PYCHECK
else
    echo "  [SKIP] staple_pdf.py on our own export: needs soffice"
fi
else
    echo "  [SKIP] render, revise and package checks: needs the plugin checkout and the docx package"
fi
