# Data-side regression checks: pull, photos, clips, master, workspace. Every one
# reproduces a way an item, a photo or a reviewer's wording was lost up to 0.9.18.
# A developer check, not part of smoke_test.sh (users wait for that one on every run):
#     cd skills/punch-report/scripts && bash ../../../tests/regression_data.sh
if ! command -v ok >/dev/null 2>&1; then
    set -u; export PYTHONUTF8=1; STANDALONE=1; fail=0
    PY=""; for cand in python3 python; do "$cand" -c 'import sys' >/dev/null 2>&1 && { PY="$cand"; break; }; done
    ok()  { printf '  [PASS] %s\n' "$1"; }
    bad() { printf '  [FAIL] %s\n' "$1"; fail=$((fail+1)); }
    export SMOKE_BASH="$(cygpath -w "$BASH" 2>/dev/null || echo "$BASH")"
fi

# Shared by the checks below: run a script, write JSON, serve bytes on 127.0.0.1.
SMOKE_LIB="$(mktemp -d)"; cat > "$SMOKE_LIB/smokelib.py" <<'PYLIB'
import http.server, io, json, os, socketserver, subprocess, sys, tempfile, threading
from PIL import Image
sys.path.insert(0, os.getcwd())
tmp = tempfile.mkdtemp
def py(*a, **k): return subprocess.run([sys.executable, *a], capture_output=True, text=True, encoding="utf-8", **k)
def sh(*a, **k): return subprocess.run([os.environ.get("SMOKE_BASH") or "bash", *a], capture_output=True, text=True, encoding="utf-8", **k)
def put(p, o):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as f: json.dump(o, f)
def get(p):
    with open(p, encoding="utf-8") as f: return json.load(f)
def jpg(w=300, h=400, noise=False, color=(10, 120, 30)):
    b = io.BytesIO(); (Image.effect_noise((w, h), 60).convert("RGB") if noise else Image.new("RGB", (w, h), color)).save(b, "JPEG", quality=90)
    return b.getvalue()
def serve(routes):
    """routes: path -> (status, body, Content-Length to claim or None)"""
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            code, body, n = routes.get(self.path, (404, b"", None))
            self.send_response(code); self.send_header("Content-Length", str(n or len(body))); self.end_headers(); self.wfile.write(body)
        def log_message(self, *a): pass
    srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), H); srv.daemon_threads = True
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{srv.server_address[1]}"
def task(n, uid, desc="Missing box", **k):
    return dict({"number": n, "uid": uid, "title": "", "description": desc, "status": "open", "created_at": "2026-10-01"}, **k)
def pull(d, tasks, photos=(), details=None):
    put(os.path.join(d, "tasks.json"), tasks); put(os.path.join(d, "sheets.json"), []); os.makedirs(os.path.join(d, "photos"), exist_ok=True)
    for n in photos: open(os.path.join(d, "photos", n), "wb").write(jpg())
    for u, ph in (details or {}).items(): put(os.path.join(d, "task_details", u + ".json"), {"task_uid": u, "photos": ph})
def master(items, drafted):
    d = tmp(); put(os.path.join(d, "items.json"), items); put(os.path.join(d, "drafted.json"), drafted)
    r = py("build_master.py", "--items", os.path.join(d, "items.json"), "--drafted", os.path.join(d, "drafted.json"), "-o", os.path.join(d, "build", "m.json"))
    return r, (get(os.path.join(d, "build", "m.json")) if r.returncode == 0 else None)
def item(n, photos=(), **k):
    return dict({"number": n, "uid": f"t{n}", "sheet_name": None, "sheet_description": None, "room": "", "status": "open", "created_at": "2026-10-01",
                 "photos": [{"uid": u, "title": "x", "captured": None, "path": f"/p/{u}__x.jpg"} for u in photos]}, **k)
draft = lambda n, desc="Box missing.", **k: dict({"number": n, "title": f"T{n}", "description": desc}, **k)
# --- a Task Report PDF laid out as PlanGrid prints one
def report(path, pages):
    """pages: {"head": "#1 General"|None, "sheet": str|None, "desc": str, "photos": [(color, caption)], "extra": str}"""
    import pymupdf as f
    doc = f.open(); p = doc.new_page(); p.insert_text((31, 300), "Contents\n" + "\n".join(f"{q['head']}.............. 2" for q in pages if q.get("head")), fontsize=9)
    for q in pages:
        p = doc.new_page(); p.insert_text((31, 34), "STACK - POR03C - 27073", fontsize=9); top = 78
        if q.get("head"):
            top = 420; p.insert_text((31, 98), q["head"], fontsize=12); p.insert_text((35, 134), "Status\nOpen", fontsize=9)
            p.insert_text((219, 134), "Created\nOct 22, 2026 9:05 AM\nj.o@eplusadvisors.com", fontsize=9)
            if q.get("sheet"): p.insert_text((402, 134), "Sheet\n" + q["sheet"], fontsize=9)
            p.insert_text((35, 239), "Description\n" + q.get("desc", "Labels missing."), fontsize=9); p.insert_text((31, 410), "Photos", fontsize=10)
        if q.get("extra"): p.insert_text((35, 120 if not q.get("head") else 180), q["extra"], fontsize=9); top = max(top, 150)
        for k, (color, cap) in enumerate(q.get("photos", ())):
            pm = f.Pixmap(f.csRGB, f.IRect(0, 0, 350, 620), False); pm.set_rect(pm.irect, color); x = 37 + 254 * k
            p.insert_image(f.Rect(x, top, x + 242, top + 176), pixmap=pm)
            for j, t in enumerate((cap, "j o", "Oct 22, 2026 9:09 AM")): p.insert_text((x, top + 186 + 11 * j), t, fontsize=7)
    doc.save(path)
def pdf_route(pages):
    """The whole PDF route -> {(number, description): [colour name of each photo]}, items, stdout of the first step"""
    d = tmp(); pdf, m = os.path.join(d, "PlanGrid Task Report - X.pdf"), os.path.join(d, "mcp"); report(pdf, pages)
    first = py("task_report_to_pull.py", pdf, "--out", m); assert first.returncode == 0, first.stdout + first.stderr
    for a in (("extract_pdf_photos.py", pdf, "--pull", m), ("adapt_mcp_pull.py", "--pull", m, "--dest", os.path.join(d, "pull")),
              ("consolidate.py", os.path.join(d, "pull"), "-o", os.path.join(d, "items.json"))):
        r = py(*a); assert r.returncode == 0, r.stdout + r.stderr
    items = get(os.path.join(d, "items.json")); seen = {}
    for i in items:
        for p in i["photos"]:
            im = Image.open(p["path"]).convert("RGB"); px = im.getpixel((im.width // 2, im.height // 2))
            seen.setdefault((i["number"], i["description"]), []).append(("red", "green", "blue")[px.index(max(px))])
    return seen, items, first.stdout
RED, GREEN, BLUE = (200, 30, 30), (30, 200, 30), (30, 30, 200)
PYLIB
_OLD_PYTHONPATH="${PYTHONPATH:-}"; _SEP=":"; command -v cygpath >/dev/null 2>&1 && _SEP=";"
export PYTHONPATH="$(cygpath -w "$SMOKE_LIB" 2>/dev/null || echo "$SMOKE_LIB")${_OLD_PYTHONPATH:+$_SEP$_OLD_PYTHONPATH}"

"$PY" - <<'PYCHECK' 2>&1 && ok "fetch_photos.py: a second get_tasks pull replaces expired links and adds new tasks" \
    || bad "fetch_photos.py kept an earlier pull's photo list"
from smokelib import *
base = serve({"/new": (200, jpg(), None), "/b": (200, jpg(), None)}); m = os.path.join(tmp(), "mcp")
row = lambda n, u, p: {"number": n, "uid": f"t{n}", "photos_count": 1, "photos": [{"uid": u, "title": "x", "download_url": base + p}]}
put(os.path.join(m, "tasks.json"), {"tasks": [row(1, "pa", "/expired"), row(9, "pz", "/b")]}); py("fetch_photos.py", "--pull", m)
os.remove(os.path.join(m, "photos", "pz__x.jpg"))
put(os.path.join(m, "tasks.json"), {"tasks": [row(1, "pa", "/new"), row(2, "pb", "/b")]}); r = py("fetch_photos.py", "--pull", m)
assert sorted(os.listdir(os.path.join(m, "photos"))) == ["pa__x.jpg", "pb__x.jpg"], r.stdout   # #9 left the scope, so it is not fetched again
# a map written by hand for rows with no inline photos still works
m = os.path.join(tmp(), "mcp"); put(os.path.join(m, "tasks.json"), [{"number": 4, "uid": "t4"}])
put(os.path.join(m, "mcp_photo_urls.json"), {"4": [{"uid": "ph", "title": "y", "url": base + "/b"}]}); r = py("fetch_photos.py", "--pull", m)
assert os.listdir(os.path.join(m, "photos")) == ["ph__y.jpg"], r.stdout + r.stderr
# ... and for a row with an empty photo list whose own count says there is one; it reaches the pull
d = tmp(); m = os.path.join(d, "mcp"); put(os.path.join(m, "tasks.json"), {"tasks": [dict(task(n, f"t{n}"), photos_count=1, photos=[]) for n in (4, 5)]})
put(os.path.join(m, "mcp_photo_urls.json"), {"4": [{"uid": "ph", "title": "y", "url": base + "/b"}]}); r = py("fetch_photos.py", "--pull", m)
a = py("adapt_mcp_pull.py", "--pull", m, "--dest", os.path.join(d, "pull")); assert os.listdir(os.path.join(d, "pull", "photos")) == ["ph__y.jpg"], r.stdout + r.stderr + a.stdout
assert "PHOTOS UNKNOWN: [5]" in a.stdout, a.stdout
put(os.path.join(m, "tasks.json"), {"tasks": []}); r = py("fetch_photos.py", "--pull", m); assert r.returncode != 0 and "holds 0 tasks" in r.stderr, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "fetch_photos.py: no half photo is kept (cut short, left by a killed run, HTML page), PARTIAL when out of time" \
    || bad "fetch_photos.py kept a damaged download or ran past its budget"
from smokelib import *
good = jpg(noise=True)
base = serve({"/cut": (200, good[:len(good) // 2], len(good)), "/html": (200, b"<html>sign in</html>", None), "/ok": (200, good, None)}); m = os.path.join(tmp(), "mcp")
row = lambda n, p: {"number": n, "uid": f"t{n}", "photos_count": 1, "photos": [{"uid": f"p{n}", "title": "x", "download_url": base + p}]}
put(os.path.join(m, "tasks.json"), {"tasks": [row(1, "/cut"), row(2, "/html"), row(3, "/ok")]})
os.makedirs(os.path.join(m, "photos")); open(os.path.join(m, "photos", "p3__x.jpg"), "wb").write(good[:20000])   # what 0.9.18 left when the shell killed it
r = py("fetch_photos.py", "--pull", m)
assert os.listdir(os.path.join(m, "photos")) == ["p3__x.jpg"] and open(os.path.join(m, "photos", "p3__x.jpg"), "rb").read() == good, r.stdout
assert "cut short" in r.stdout and "did not send an image" in r.stdout and "FALLBACK NEEDED" in r.stdout, r.stdout
m2 = os.path.join(tmp(), "mcp"); put(os.path.join(m2, "tasks.json"), {"tasks": [row(3, "/ok"), row(4, "/ok")]})
r = py("fetch_photos.py", "--pull", m2, "--budget", "-1")
assert r.returncode == 0 and "PARTIAL, 2 of 2" in r.stdout and "Record 'live'" not in r.stdout, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "fetch_photos.py: HTTP 403 is an expired link, not the network; a pull with no photos is not an error" \
    || bad "fetch_photos.py misreports a 403 or a photo-less pull"
from smokelib import *
base = serve({"/old": (403, b"<Error/>", None)}); m = os.path.join(tmp(), "mcp")
put(os.path.join(m, "tasks.json"), {"tasks": [{"number": 1, "uid": "t1", "photos_count": 1, "photos": [{"uid": "p", "title": "x", "download_url": base + "/old"}]}]})
r = py("fetch_photos.py", "--pull", m); assert "Call get_tasks again" in r.stdout and "egress" not in r.stdout, r.stdout
m = os.path.join(tmp(), "mcp"); put(os.path.join(m, "tasks.json"), {"tasks": [{"number": 1, "uid": "t1", "photos_count": 0, "photos": []}]})
r = py("fetch_photos.py", "--pull", m); assert r.returncode == 0 and "nothing to fetch" in r.stdout, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "photo titles with a slash: live fetch, Task Report crop and adapt all keep the photo" \
    || bad "a photo title with a slash loses the photo"
from smokelib import *
base = serve({"/a": (200, jpg(), None)}); d = tmp(); m = os.path.join(d, "mcp")
put(os.path.join(m, "tasks.json"), {"tasks": [dict(task(1, "t1"), photos_count=1, sheet={"uid": "s1", "name": "T1"}, created_by="pin@x",
    photos=[{"uid": "pa", "title": "Rack 3/4", "download_url": base + "/a", "created_by": "cam@x"}])]})
py("fetch_photos.py", "--pull", m); py("adapt_mcp_pull.py", "--pull", m, "--dest", os.path.join(d, "pull")); r = py("consolidate.py", os.path.join(d, "pull"), "-o", os.path.join(d, "i.json"))
i = get(os.path.join(d, "i.json"))[0]; assert [p["title"] for p in i["photos"]] == ["Rack 3/4"], r.stdout + r.stderr
assert i["sheet_name"] == "T1" and i["photos"][0]["photographer"] == "cam@x", i      # nested sheet uid; the photo's own author
seen, _, _ = pdf_route([{"head": "#1 General", "sheet": "T1", "photos": [(RED, "Rack 3/4")]}]); assert list(seen.values()) == [["red"]], seen
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "normalize_photos.py: one 700x933 canvas for a landscape set, an unreadable photo is named and left out" \
    || bad "normalize_photos.py squeezes landscape sets or stops on one bad photo"
from smokelib import *
d = tmp(); items = []
for n, data in enumerate((jpg(800, 600), jpg(800, 600), jpg(600, 800), jpg(noise=True)[:9000]), 1):
    p = os.path.join(d, f"p{n}__x.jpg"); open(p, "wb").write(data); items.append({"number": n, "photos": [{"uid": f"p{n}", "title": "x", "path": p}]})
src = os.path.join(d, "data", "items.json"); put(src, items)
a = ("--items", src, "--dest", os.path.join(d, "t"), "--dims-out", os.path.join(d, "data", "dims.json"))
r = py("normalize_photos.py", *a); assert r.returncode == 0 and "PHOTOS UNREADABLE : 1" in r.stdout and "#4 p4__x.jpg" in r.stdout, r.stdout + r.stderr
assert {Image.open(os.path.join(d, "t", n)).size for n in os.listdir(os.path.join(d, "t"))} == {(700, 933)}, "not the shape gen_report.js draws"
got = get(src); assert [len(i["photos"]) for i in got] == [1, 1, 1, 0] and got[3]["photos_unreadable"] == ["p4__x.jpg"], got
items[0]["photos"][0]["path"] = os.path.join(d, "gone.jpg"); put(src, items); r = py("normalize_photos.py", *a)
assert r.returncode != 0 and len(get(src)[0]["photos"]) == 1, "a path from another session must not strip the photos"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "consolidate.py: brackets in the folder name, .jpeg/.png photos, scope numbers the pull lacks, empty scope refused" \
    || bad "consolidate.py loses a delta, a photo or a scope number quietly"
from smokelib import *
d = os.path.join(tmp(), "CTX2 [Phase 1]"); out = os.path.join(tmp(), "data", "items.json"); ph = lambda *u: [{"uid": x, "title": "x"} for x in u]
pull(d, [task(1, "a")], ["p1__x.jpg", "p2__x.jpeg", "p3__x.PNG"], {"a": ph("p1", "p2", "p3")}); pull(os.path.join(d, "delta_2026-08-14_to_2026-08-24"), [task(2, "b")])
r = py("consolidate.py", d, "-o", out); got = {i["number"]: len(i["photos"]) for i in get(out)}; assert got == {1: 3, 2: 0}, (got, r.stdout + r.stderr)
r = py("consolidate.py", d, "-o", out, "--only", "#1 - 4"); assert "NOT IN THE PULL, asked for by --only : [3, 4]" in r.stdout, r.stdout + r.stderr
assert get(os.path.join(os.path.dirname(out), "triage.json"))["not_in_pull"] == [3, 4]
before = open(out, "rb").read(); r = py("consolidate.py", d, "-o", out, "--only", "40-50")
assert r.returncode != 0 and "numbers 1 to 2" in r.stderr and open(out, "rb").read() == before, r.stdout + r.stderr
r = py("consolidate.py", d, "-o", out, "--only", "all"); assert r.returncode != 0 and "Traceback" not in r.stderr, r.stderr
raw = tmp(); pull(raw, {"coverage": {}, "tasks": []}); r = py("consolidate.py", raw, "-o", out); assert "adapt_mcp_pull.py" in r.stderr, r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "two PlanGrid tasks with one number: both kept, each with its own text (uid), never one text twice" \
    || bad "a task that shares its number with another is lost or overwritten"
from smokelib import *
d = tmp(); pull(d, [task(7, "a", "Missing ground bar."), task(7, "b", "Broken door lock.")]); r = py("consolidate.py", d, "-o", os.path.join(d, "i.json"))
assert "SHARED NUMBERS   : [7]" in r.stdout, r.stdout
dd = tmp(); pull(dd, [task(7, "a", deleted=True), task(7, "b"), task(8, "c"), task(8, "d")]); r = py("consolidate.py", dd, "-o", os.path.join(dd, "i.json"), "--keep-deleted"); t = get(os.path.join(dd, "triage.json"))
assert t["shared_numbers"] == [7, 8] and "SHARED NUMBERS   : [7, 8]" in r.stdout and "of these, [7] count a task PlanGrid deleted" in r.stdout, (t, r.stdout)     # #7 is in the report once
r, m = master(get(os.path.join(d, "i.json")), {"items": [draft(7)]}); assert r.returncode != 0 and "uid b" in r.stderr, "one text was printed for both: " + str(m)
r, m = master(get(os.path.join(d, "i.json")), {"items": [draft(7, "Ground bar missing.", uid="a"), draft(7, "Door lock broken.", uid="b")]})
assert r.returncode == 0 and [x["description"] for x in m] == ["Ground bar missing.", "Door lock broken."], r.stderr
r, m = master([item(7, uid="dead", deleted_in_plangrid=True), item(7, uid="live"), item(8)], {"items": [draft(7), draft(8)]})
assert m and [x["plangrid_ref"] for x in m] == ["#7", "#8"], ("a live pin was dropped with the deleted pin that shares its number", r.stderr, m)
seen, items, out = pdf_route([{"head": "#7 Bar", "sheet": "T1", "desc": "Bar missing.", "photos": [(RED, "one")]}, {"head": "#7 Lock", "sheet": "T1", "desc": "Lock broken.", "photos": [(GREEN, "two")]}])
assert seen == {(7, "Bar missing."): ["red"], (7, "Lock broken."): ["green"]}, seen
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "two tasks with one number: uid in every row, one dropped or merged by its uid, a number alone never picks one" \
    || bad "a drop or a merge on a shared number loses the other task"
from smokelib import *
two = lambda: [item(2, ["p2"]), item(7, ["pa"], uid="a", description="Bar"), item(7, ["pb"], uid="b", description="Lock")]
text = [draft(2), draft(7, "Bar missing.", uid="a"), draft(7, "Lock broken.", uid="b")]
row = lambda m: [(x["plangrid_ref"], x["uid"], x["description"], x["photo_paths"]) for x in m]
BAR, LOCK = ("#7", "a", "Bar missing.", ["pa.jpg"]), ("#7", "b", "Lock broken.", ["pb.jpg"])
r, m = master(two(), {"items": text}); assert m and row(m)[1:] == [BAR, LOCK], (r.stderr, m)
r, m = master(two(), {"items": text, "omit": ["b"]}); assert m and row(m)[1:] == [BAR], (r.stderr, m)
for n in (7, "7", "#7"): r, m = master(two(), {"items": text, "omit": [n]}); assert m and [x["plangrid_ref"] for x in m] == ["#2"], (n, r.stderr, m)
r, m = master(two(), {"items": text[:2], "omit": ["a"]}); assert r.returncode != 0 and "uid b" in r.stderr, "the dropped task's text went to the other one: " + str(m)
for mg in ({"into": 2, "from": 7}, {"into": 7, "from": 2}):
    r, m = master(two(), {"items": text, "merges": [mg]}); assert r.returncode != 0 and "uid a: 'Bar'" in r.stderr and "uid b: 'Lock'" in r.stderr, (mg, r.stderr, m)
r, m = master(two(), {"items": text, "merges": [{"into": 2, "from": "a"}]}); assert m and m[0]["photo_paths"] == ["p2.jpg", "pa.jpg"] and row(m)[1:] == [LOCK], (r.stderr, m)
r, m = master(two(), {"items": text, "merges": [{"into": "b", "from": "a"}]}); assert m and len(m) == 2 and sorted(m[1]["photo_paths"]) == ["pa.jpg", "pb.jpg"] and m[1]["uid"] == "b", (r.stderr, m)
dead = [item(2, ["p2"]), item(7, ["pa"], uid="a", deleted_in_plangrid=True), item(7, ["pb"], uid="b")]
r, m = master(dead, {"items": text, "merges": [{"into": 2, "from": 7}]}); assert m and m[0]["photo_paths"] == ["p2.jpg", "pb.jpg"], ("only one of them is live", r.stderr, m)
r, m = master([item(1), item(2)], {"items": [draft(1), draft(2)], "merges": [{"into": 1, "from": 2}, {"into": 2, "from": 1}]}); assert r.returncode != 0 and "circle" in r.stderr, m
# the order of the two does not depend on the order a pull lists them in
d = tmp(); put(os.path.join(d, "sheets.json"), [])
for rows in ([task(7, "a"), task(7, "b")], [task(7, "b"), task(7, "a")]):
    put(os.path.join(d, "tasks.json"), rows); py("consolidate.py", d, "-o", os.path.join(d, "i.json")); assert [i["uid"] for i in get(os.path.join(d, "i.json"))] == ["a", "b"]
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "a photo the reviewer took out stays out; a pull photo named <uid>.jpg is found; notes re-run keeps both" \
    || bad "a removed photo comes back, or a plain <uid>.jpg photo is lost"
from smokelib import *
r, m = master([item(1, ["a", "b", "c"]), item(2, ["d", "e"])], {"items": [draft(1, removed_photos=["a", "b.jpg", "e__x.jpg"]), draft(2, removed_photos=["d"])], "merges": [{"into": 1, "from": 2}]})
assert m and m[0]["photo_paths"] == ["c.jpg"] and m[0]["photo_titles"] == ["x"], (r.stderr, m)
d = tmp(); pull(d, [task(1, "t")], ["p1.jpg"], {"t": [{"uid": "p1", "title": "x"}]}); py("consolidate.py", d, "-o", os.path.join(d, "i.json"))
py("normalize_photos.py", "--items", os.path.join(d, "i.json"), "--dest", os.path.join(d, "t"), "--dims-out", os.path.join(d, "dims.json"))
r, m = master(get(os.path.join(d, "i.json")), {"items": [draft(1)]}); assert m[0]["photo_paths"] == os.listdir(os.path.join(d, "t")) == ["p1.jpg"], m
d = tmp(); pipe = os.path.join(d, "_pipeline"); put(os.path.join(pipe, "build", "report.config.json"), {}); src = os.path.join(pipe, "data", "n.json"); out = os.path.join(pipe, "data", "drafted_items.json")
for n in "xyz": open(os.path.join(d, n + ".jpg"), "wb").write(jpg())
A, B = {"title": "A", "description": "Aa.", "photos": ["x.jpg", "y.jpg"]}, {"title": "B", "description": "Bb."}
go = lambda *e: (put(src, {"items": list(e)}), py("notes_to_items.py", src, "--photos", d, "--pipeline", pipe))[1]
go(A, B); x = get(out); x["items"][0].update(uid="note-1", removed_photos=["note-1-2.jpg"], origin="user_reviewed"); x["omit"] = ["note-2"]; put(out, x)
r = go({"title": "N", "description": "New."}, dict(A, photos=["z.jpg", "x.jpg", "y.jpg"]), B); x = get(out); assert r.returncode == 0, r.stderr
assert x["items"][1]["uid"] == "note-2" and x["items"][1]["removed_photos"] == ["note-2-3"] and x["omit"] == ["note-3"], x      # y.jpg is the third photo of item 2 now
r, m = master(get(os.path.join(pipe, "data", "items.json")), x); assert [i["title"] for i in m] == ["N", "A"] and m[1]["photo_titles"] == ["z", "x"], m
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "Task Report only: a pin with no sheet or no title keeps its own photos; unplaced text is named; a wrong PDF writes nothing" \
    || bad "Task Report only route gives a pin's photos to another pin, or loses the pin"
from smokelib import *
seen, items, out = pdf_route([{"head": "#1 General", "sheet": "T1", "desc": "One.", "photos": [(RED, "r")], "extra": "Room\nIDF-2"},
    {"head": "#2 General", "sheet": None, "desc": "Two.", "photos": [(GREEN, "g")]}, {"photos": [(BLUE, "b")], "extra": "#1 is the matching pin, see there."},
    {"head": "#3", "sheet": "T1", "desc": "Three.", "photos": [(RED, "r3")]}])
assert seen == {(1, "One."): ["red"], (2, "Two."): ["green", "blue"], (3, "Three."): ["red"]}, seen
assert items[0]["room"] == "IDF-2" and "TEXT NOT READ" in out and "#2 page 4: '#1 is the matching pin" in out, out
import pymupdf
d = tmp(); m = os.path.join(d, "mcp"); put(os.path.join(m, "tasks.json"), {"tasks": ["good"]}); w = os.path.join(d, "w.pdf"); x = pymupdf.open(); x.new_page(); x.save(w)
r = py("task_report_to_pull.py", w, "--out", m); assert r.returncode != 0 and get(os.path.join(m, "tasks.json")) == {"tasks": ["good"]}, "a wrong PDF replaced a good pull"
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "extract_sheet_clips.py: two pins on one spot do not stop the run, a second Task Report adds to the first, no stale clip file" \
    || bad "extract_sheet_clips.py stops on coincident pins, or loses or leaves clips across Task Reports"
from smokelib import *
import pymupdf as f
d = tmp(); clips = os.path.join(d, "build", "clips"); dims = os.path.join(d, "build", "dims.json"); items = os.path.join(d, "items.json"); put(items, [{"number": n} for n in (1, 2, 3)])
def cut(name, specs):
    doc = f.open()
    for n, color in specs:
        p = doc.new_page(); p.insert_text((31, 98), f"#{n} General", fontsize=14)
        if color: r = f.Rect(60, 150, 238, 272); pm = f.Pixmap(f.csRGB, f.IRect(0, 0, 178, 122), False); pm.set_rect(pm.irect, color); p.insert_image(r, pixmap=pm); p.draw_rect(r, color=(0, 0, 0), width=1)
    doc.save(os.path.join(d, name)); return py("extract_sheet_clips.py", os.path.join(d, name), clips, "--items-from", items, "--dims-out", dims)
r = cut("a.pdf", [(1, RED), (2, RED), (3, BLUE)]); assert r.returncode == 0 and "pins on the same spot  : [(1, 2)]" in r.stdout and len(get(dims)) == 3, r.stdout + r.stderr
r = cut("b.pdf", [(1, GREEN), (2, None)]); assert sorted(get(dims)) == ["item_1.jpg", "item_3.jpg"] == sorted(os.listdir(clips)), (r.stdout, os.listdir(clips))
assert "kept, earlier report   : [3]" in r.stdout and "missing                : [2]" in r.stdout, r.stdout
sim = get(os.path.join(d, "build", "sheet_clip_similarity.json")); assert sim["kept_from_earlier"] == [3] and sim["task_report"] == "b.pdf" and sim["headings"] == [1, 2], sim     # the finish list names them
put(items, [{"number": 1, "deleted_in_plangrid": True}, {"number": 1}]); r = cut("e.pdf", [(1, RED)]); assert list(get(dims)) == ["item_1.jpg"], "the live pin lost its drawing to a deleted one: " + r.stdout
put(os.path.join(d, "items2.json"), [item(1, uid="a", deleted_in_plangrid=True), item(1, uid="b")]); put(os.path.join(d, "dr.json"), [draft(1, uid="a"), draft(1, uid="b")])
put(os.path.join(d, "build", "dims2", "sheet_clip_dims_jpg.json"), get(dims)); mk = lambda: py("build_master.py", "--items", os.path.join(d, "items2.json"), "--drafted", os.path.join(d, "dr.json"), "-o", os.path.join(d, "build", "dims2", "m.json"))
mk(); assert list(get(os.path.join(d, "build", "dims2", "sheet_clip_dims_jpg.json"))) == ["item_1.jpg"]      # the deleted one is left out
put(os.path.join(d, "build", "dims2", "report.config.json"), {"deleted_pins": "keep"}); r = mk(); assert "item_1.jpg" not in get(os.path.join(d, "build", "dims2", "sheet_clip_dims_jpg.json")), "a deleted pin shows the live pin's drawing: " + r.stdout
r = mk(); assert "no pin clip" in r.stdout and "item_1.jpg" not in get(os.path.join(d, "build", "dims2", "sheet_clip_dims_jpg.json")), r.stdout      # the same on every later render
put(os.path.join(d, "build", "dims2", "report.config.json"), {"deleted_pins": "drop"}); r = mk(); assert get(os.path.join(d, "build", "dims2", "sheet_clip_dims_jpg.json")) == get(dims), "the live pin's drawing did not come back: " + r.stdout
put(items, [{"number": 1}, {"number": 1}]); cut("f.pdf", [(2, RED)]); assert get(dims) == {}, "two tasks kept one earlier drawing"
r = cut("c.pdf", [(1, RED)]); assert r.returncode == 0 and get(dims) == {} and "duplicate task headings" in r.stdout, r.stdout + r.stderr
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "build_master.py: a spaced hyphen between numbers is left as written, sanitize is stable, duplicate drafts refused, no item lost in a merge" \
    || bad "build_master.py changes a range, or loses text, photos or items quietly"
from smokelib import *
import build_master as bm
same = ("Rack 3 - 48 port panel", "Cabinets 10 - 12", "Room 101 - 3 open boxes", "Panel LP-2 - 20A breaker", "Rows 1 - 2 - 3", "10-12")
for s in same: assert bm.sanitize(s) == s, (s, bm.sanitize(s))      # a range and a pause read the same, so neither is touched
for s, want in (("Rows 10–12", "Rows 10-12"), ("Rows 10—12", "Rows 10-12"), ("Rows 10 – 12", "Rows 10 - 12"), ("Rows 10  —  12", "Rows 10 - 12"), ("Rows 10  -  12", "Rows 10 - 12"), ("IDF 2 - rack 4", "IDF 2, rack 4"),
                ("Open box—no cover", "Open box, no cover"), ("Rack A - 12 ports", "Rack A, 12 ports"), ("x  -  y", "x, y"), ("10 - - 12", "10, 12")): assert bm.sanitize(s) == want, (s, bm.sanitize(s))
for s in same + ("x - - y", "a – – b", "Panel A , , B", "1 – – 2", "3 -  – 4 - 5"): assert bm.sanitize(bm.sanitize(s)) == bm.sanitize(s), s
r, m = master([item(1)], {"items": [draft(1, "Rack 3 - 48 port panel lacks labels.", origin="user_reviewed")]}); assert m and m[0]["description"] == "Rack 3 - 48 port panel lacks labels.", r.stderr
r, m = master([item(1)], {"items": [draft(1, "Reviewed.", origin="user_reviewed"), draft(1, "Older.")]}); assert r.returncode != 0 and "two different entries for [1]" in r.stderr, m
r, m = master([item(1, ["a"]), item(2, ["b"])], {"items": [draft(1)], "merges": [{"into": "1", "from": "#2", "drop_photos": [""]}]}); assert m and m[0]["photo_paths"] == ["a.jpg", "b.jpg"], (r.stderr, m)
r, m = master([item(1, ["a"]), item(2, ["b"]), item(3, ["c"])], {"items": [draft(3)], "merges": [{"into": 3, "from": 2}, {"into": 2, "from": 1}]}); assert sorted(m[0]["photo_paths"]) == ["a.jpg", "b.jpg", "c.jpg"], m
r, m = master([item(1, ["a"]), item(2, ["b"], deleted_in_plangrid=True), item(3, ["c"])], {"items": [draft(3)], "merges": [{"into": 2, "from": 1}, {"into": 3, "from": 2}]}); assert m and len(m[0]["photo_paths"]) == 3, r.stderr
r, m = master([item(1), item(2, deleted_in_plangrid=True)], {"items": [draft(1), draft(2)], "merges": [{"into": 2, "from": 1}]}); assert r.returncode != 0 and "Merge the other way" in r.stderr, m
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "notes_to_items.py: a re-run keeps reviewed wording, dropped items and merges; .heic does not stop it; impossible date refused" \
    || bad "notes_to_items.py re-run loses the review, or one bad photo stops it"
from smokelib import *
d = tmp(); pipe = os.path.join(d, "_pipeline"); put(os.path.join(pipe, "build", "report.config.json"), {}); src = os.path.join(pipe, "data", "n.json"); out = os.path.join(pipe, "data", "drafted_items.json")
open(os.path.join(d, "a.jpg"), "wb").write(jpg()); open(os.path.join(d, "b.heic"), "wb").write(b"\0\0\0\x18ftypheic" + b"\0" * 400)
note = lambda t, desc, **k: dict({"title": t, "description": desc}, **k)
def go(*entries): put(src, {"items": list(entries)}); return py("notes_to_items.py", src, "--photos", d, "--pipeline", pipe)
A, B, C = note("Labels", "Labels missing.", photos=["a.jpg", "b.heic"]), note("Debris", "Debris in cabinet."), note("Dust", "Dust in cabinet.")
r = go(A, B, C); assert r.returncode == 0 and "PHOTOS UNREADABLE : 1" in r.stdout, r.stdout + r.stderr
x = get(out); x["items"][0].update(description="Reviewer wording.", origin="user_reviewed"); x["items"][1]["photo_mode"] = "none"; x["omit"] = [3]; x["merges"] = [{"into": 1, "from": 2}]; put(out, x)
r = go(note("Tray", "Tray not bonded."), A, B, C); x = get(out); assert r.returncode == 0, r.stderr
assert [(i["number"], i["title"]) for i in x["items"]] == [(1, "Tray"), (2, "Labels"), (3, "Debris"), (4, "Dust")] and x["items"][1]["description"] == "Reviewer wording.", x
assert x["items"][2]["photo_mode"] == "none" and x.get("omit") == [4] and x.get("merges") == [{"into": 2, "from": 3}], x     # they follow the item, not the number
rs = os.path.join(pipe, "data", "review_sheet.json"); put(rs, {"order": ["#4", "R1", "#1", "#2", "#3"], "added": [{"plangrid_ref": "R1"}]})
go(A, note("New", "New one."), B, C); assert get(rs) == {"order": ["#4", "R1", "#1", "#3"], "added": [{"plangrid_ref": "R1"}]}, get(rs)     # Dust stays first, the note that is gone leaves
r = go(B); assert "NOT KEPT" in r.stdout and "Reviewer wording." in r.stdout, r.stdout
r = go(note("A", "B.", date="2026-13-45")); assert r.returncode != 0 and "real date" in r.stderr, r.stdout
PYCHECK

if "$PY" -c "import pillow_heif" >/dev/null 2>&1; then
"$PY" - <<'PYCHECK' 2>&1 && ok "iPhone photos: .heic in every orientation comes out upright, as a .jpg to look at and in the report; a damaged or cut-off one is named" \
    || bad "iPhone .heic photos failed"
from smokelib import *
import pillow_heif
from PIL import ImageChops, ImageDraw, ImageStat
pillow_heif.register_heif_opener()
d = tmp(); pipe = os.path.join(d, "_pipeline"); ph = os.path.join(d, "site_photos"); os.makedirs(ph); put(os.path.join(pipe, "build", "report.config.json"), {})
scene = Image.new("RGB", (800, 600), (150, 155, 150)); ImageDraw.Draw(scene).rectangle((0, 0, 200, 150), fill=(200, 0, 0))
for o, name in ((1, "IMG_1.HEIC"), (6, "IMG_2.heic"), (3, "IMG_3.heif"), (8, "IMG_4.heic")):
    e = Image.Exif(); e[0x0112] = o; e.get_ifd(0x8769)[0x9003] = "2026:12:09 10:11:12"
    {1: scene, 6: scene.transpose(Image.ROTATE_90), 3: scene.transpose(Image.ROTATE_180), 8: scene.transpose(Image.ROTATE_270)}[o].save(os.path.join(ph, name), exif=e.tobytes())
open(os.path.join(ph, "IMG_5.heic"), "wb").write(b"\0\0\0\x18ftypheic" + b"\0" * 400); open(os.path.join(ph, "IMG_4.JPG"), "wb").write(b"the phone's own")
r = py("heic_to_jpg.py", ph); assert r.returncode == 2 and "3 converted, 1 already have a .jpg, 1 NOT readable" in r.stdout and "IMG_5.heic" in r.stdout, r.stdout + r.stderr
assert open(os.path.join(ph, "IMG_4.JPG"), "rb").read() == b"the phone's own" and not [f for f in os.listdir(ph) if f.endswith(".part")], os.listdir(ph)
off = lambda a, b: max(ImageStat.Stat(ImageChops.difference(a.convert("RGB").resize((80, 60)), b.resize((80, 60)))).mean)
for k in (1, 2, 3):
    im = Image.open(os.path.join(ph, f"IMG_{k}.jpg")); assert im.size == (800, 600) and off(im, scene) < 6 and 0x0112 not in im.getexif() and im.getexif().get_ifd(0x8769)[0x9003] == "2026:12:09 10:11:12", (k, im.size, off(im, scene))
# a file that is cut short, or has its picture data wiped, is named and never half a photo; the others go on
big = scene.resize((1600, 1200)); big.save(os.path.join(d, "full.heic")); tiled = open(os.path.join(d, "full.heic"), "rb").read(); bad = os.path.join(d, "bad"); os.makedirs(bad)
at = tiled.index(b"mdat") + 4
for name, data in (("cut.heic", tiled[:len(tiled) // 2]), ("late.heic", tiled[:-9]), ("wiped.heic", tiled[:at] + b"\xff" * 600 + tiled[at + 600:]), ("good.heic", tiled)): open(os.path.join(bad, name), "wb").write(data)
r = py("heic_to_jpg.py", bad); assert r.returncode == 2 and "1 converted, 3 NOT readable" in r.stdout and r.stdout.count("only partly copied") == 2, r.stdout + r.stderr
os.remove(os.path.join(bad, "good.jpg")); more = os.path.join(d, "more"); os.makedirs(more)      # a phone's own data behind the picture is no fault
for k, tail in enumerate((b"\0", b"\0" * 7, b"\0" * 5000, b"SEFHxxxxxxxxxxxxSEFT")): open(os.path.join(more, f"t{k}.heic"), "wb").write(tiled + tail)
r = py("heic_to_jpg.py", more); assert r.returncode == 0 and "4 converted" in r.stdout, r.stdout + r.stderr
put(os.path.join(d, "i.json"), [{"number": 1, "photos": [{"uid": n, "title": n, "path": os.path.join(bad, n + ".heic")} for n in ("cut", "late", "wiped", "good")]}])
r = py("normalize_photos.py", "--items", os.path.join(d, "i.json"), "--dest", os.path.join(d, "th"), "--dims-out", os.path.join(d, "dims.json")); assert r.returncode == 0 and os.listdir(os.path.join(d, "th")) == ["good.jpg"] and "PHOTOS UNREADABLE : 3" in r.stdout, r.stdout + r.stderr
# two photos with one name get two
two = os.path.join(d, "two"); os.makedirs(two); scene.save(os.path.join(two, "IMG_9.heic")); Image.new("RGB", (800, 600), (0, 90, 0)).save(os.path.join(two, "IMG_9.heif"))
for _ in (1, 2): r = py("heic_to_jpg.py", two); assert r.returncode == 0 and {"IMG_9_heic.jpg", "IMG_9_heif.jpg"} <= set(os.listdir(two)) and len(os.listdir(two)) == 4, os.listdir(two)
assert "kept the .jpg already there for: IMG_9.heic, IMG_9.heif" in r.stdout, r.stdout
# the .heic names work in the notes as well
n = os.path.join(pipe, "data", "n.json"); put(n, {"items": [{"title": "Tray", "description": "Loose.", "photos": ["IMG_1.HEIC", "IMG_2.heic", "IMG_3.jpg", "IMG_4.heic", "IMG_5.heic"]}]})
r = py("notes_to_items.py", n, "--photos", ph, "--pipeline", pipe); assert r.returncode == 0 and "PHOTOS UNREADABLE : 1" in r.stdout, r.stdout + r.stderr
it = get(os.path.join(pipe, "data", "items.json"))[0]; assert [p["title"] for p in it["photos"]] == ["IMG_1", "IMG_2", "IMG_3", "IMG_4"] and len(it["photos_unreadable"]) == 1 and all(p["path"].endswith(".jpg") for p in it["photos"]), it
for p in it["photos"]: t = Image.open(os.path.join(pipe, "build", "thumbs_uniform", p["uid"] + ".jpg")); assert off(t.crop((0, 204, 700, 729)), scene) < 8, p
PYCHECK
else
    echo "  [SKIP] iPhone .heic photos: needs pillow-heif (scripts/install_deps.sh)"
fi

"$PY" - <<'PYCHECK' 2>&1 && ok "notes_to_items.py: one note in several rooms keeps each room's approved wording; what cannot be told is named and kept aside" \
    || bad "notes_to_items.py gives one room's approved wording to another"
from smokelib import *
pipe = os.path.join(tmp(), "_pipeline"); ph = os.path.dirname(pipe); put(os.path.join(pipe, "build", "report.config.json"), {}); src = os.path.join(pipe, "data", "n.json"); out = os.path.join(pipe, "data", "drafted_items.json")
for k in "abcd": open(os.path.join(ph, k + ".jpg"), "wb").write(jpg())
N = lambda room, *p: {"title": "Label", "description": "Cabinet is missing its label.", "location": room, "photos": [x + ".jpg" for x in p]}
def go(then, now, *omit):
    """The wording each entry of `now` has after `then` was reviewed ("approved 1", "approved 2", ...)."""
    for f in os.listdir(os.path.dirname(src)) if os.path.isdir(os.path.dirname(src)) else []: os.remove(os.path.join(os.path.dirname(src), f))
    put(src, {"items": then}); r = py("notes_to_items.py", src, "--photos", ph, "--pipeline", pipe); assert r.returncode == 0, r.stderr
    x = get(out); x["omit"] = list(omit)
    for i in x["items"]: i.update(description=f"approved {i['number']}", origin="user_reviewed")
    put(out, x); put(src, {"items": now}); r = py("notes_to_items.py", src, "--photos", ph, "--pipeline", pipe); assert r.returncode == 0, r.stderr
    return [i["description"].replace("Cabinet is missing its label.", "-") for i in get(out)["items"]], r.stdout
A, B, C = N("Room 101", "a"), N("Room 205", "b"), N("Room 310", "c")
got, o = go([A, B, C], [B, C]); assert got == ["approved 2", "approved 3"] and "NOT KEPT" in o and "approved 1" in o, (got, o)
assert get(os.path.join(os.path.dirname(src), "notes_runs.json")) == [{"1": None, "2": 1, "3": 2}]
assert go([A, B, C], [C, N("", "d"), B, A])[0] == ["approved 3", "-", "approved 2", "approved 1"]                # moved about, one added
assert go([A, B, C], [N("Room 101", "a", "d"), N("Room 206", "b"), C])[0] == ["approved 1", "approved 2", "approved 3"]     # a photo added, a room corrected
got, o = go([A, B], [N("Room 101", "b"), N("Room 205", "a")]); assert got == ["-", "-"] and o.count("NOT KEPT") == 2, (got, o)    # the room says one thing, the photo another
got, o = go([A], [C]); assert got == ["-"] and "NOT KEPT" in o, (got, o)                                         # another room and another photo
got, o = go([A], [N("Room 102", "a")]); assert got == ["approved 1"] and "NOT KEPT" not in o, (got, o)
same = [N(""), N(""), N("")]; assert go(same, [N("Room 1", "d")] + same)[0] == ["-", "approved 1", "approved 2", "approved 3"]     # nothing tells them apart, none is missing
got, o = go(same, same[1:], 1); assert got == ["-", "-"] and o.count("NOT KEPT") == 3 and "it was dropped from the report" in o, (got, o)
kept = [f for f in os.listdir(os.path.dirname(src)) if f.startswith("drafted_items.json.") and f.endswith(".bak.json")]; assert len(kept) == 1 and get(os.path.join(os.path.dirname(src), kept[0]))["items"][2]["description"] == "approved 3", kept
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "blank_template.py keeps a drafted report's data; locate_inputs.py counts versions from punch reports only" \
    || bad "blank_template.py overwrites a draft, or locate_inputs.py reads another document's version"
from smokelib import *
d = tmp(); data = os.path.join(d, "data"); put(os.path.join(data, "items.json"), [{"number": 5}]); put(os.path.join(data, "drafted_items.json"), {"items": [draft(5, "Real work.")]})
r = py("blank_template.py", "--data", data); assert r.returncode == 0 and "KEPT" in r.stdout, r.stdout
assert get(os.path.join(data, "drafted_items.before-blank-1.json"))["items"][0]["description"] == "Real work." and get(os.path.join(data, "items.before-blank-1.json")) == [{"number": 5}]
r = py("blank_template.py", "--data", data); assert not os.path.exists(os.path.join(data, "items.before-blank-2.json")), "a blank draft needs no copy"
put(os.path.join(data, "review_sheet.json"), {"order": ["#2", "R1"], "added": [{"plangrid_ref": "R1"}], "imported": ["md5"]}); r = py("blank_template.py", "--data", data)
assert get(os.path.join(data, "review_sheet.before-blank-2.json"))["order"] == ["#2", "R1"] and get(os.path.join(data, "review_sheet.json")) == {"imported": ["md5"]}, "the blank report carries the reviewer's rows"
assert "review_sheet.before-blank-2.json" in r.stdout and not os.path.exists(os.path.join(data, "items.before-blank-2.json")), r.stdout
p = os.path.join(d, "mnt", "CTX2"); os.makedirs(p); os.makedirs(os.path.join(d, "mnt", "outputs")); open(os.path.join(p, "CTX2-RFI-DRAFT-v3.2.docx"), "wb").close()
v = lambda: json.loads(py("locate_inputs.py", "ctx2", "--mnt", os.path.join(d, "mnt"), "--json").stdout)["reports"]
assert v() == {}, v()
for n in ("DRAFT-v0.4.docx", "2026-12-09-DRAFT-v0.1.zip", "2026-12-09-DRAFT-v0.2.docx"): open(os.path.join(p, "CTX2-Punch-Report-" + n), "wb").close()
assert v() == {"CTX2-Punch-Report": "0.4", "CTX2-Punch-Report-2026-12-09": "0.2"}, v()
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "read_comments.py: a range that starts between paragraphs has its text, paragraphs do not run together" \
    || bad "read_comments.py loses the text a comment points at"
from smokelib import *
import zipfile
W = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'; T = lambda t: f"<w:r><w:t>{t}</w:t></w:r>"
doc = (f'<w:document {W}><w:body><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>{T("Item 1")}</w:p><w:commentRangeStart w:id="0"/><w:p>{T("First.")}</w:p>'
       f'<w:p>{T("Second.")}<w:commentRangeEnd w:id="0"/><w:r><w:commentReference w:id="0"/></w:r></w:p></w:body></w:document>')
p = os.path.join(tmp(), "r.docx")
with zipfile.ZipFile(p, "w") as z: z.writestr("word/document.xml", doc); z.writestr("word/comments.xml", f'<w:comments {W}><w:comment w:id="0" w:author="R"><w:p>{T("fix")}</w:p></w:comment></w:comments>')
c = json.loads(py("read_comments.py", p, "--json").stdout)[0]; assert (c["anchor_text"], c["heading"]) == ("First. Second.", "Item 1"), c
PYCHECK

"$PY" - <<'PYCHECK' 2>&1 && ok "pull_mcp.sh: a failed second fetch leaves the first packet in place; both fetchers give up before the shell does" \
    || bad "pull_mcp.sh deletes a good packet on a failed fetch, or curl has no time limit"
from smokelib import *
import re
body = json.dumps({"coverage": {"duplicate_numbers": [7]}, "tasks": [{"number": 1}]}).encode(); base = serve({"/f/a/tasks.json": (200, body, None), "/f/c/tasks.json": (200, body[:20], len(body))}); m = os.path.join(tmp(), "mcp")
r = sh("pull_mcp.sh", "--dest", m, base + "/f/a/tasks.json"); assert r.returncode == 0 and "DUPLICATE TASK NUMBERS: [7]" in r.stdout, r.stdout + r.stderr
for path in ("/f/b/tasks.json", "/f/c/tasks.json"):     # expired, then cut short
    r = sh("pull_mcp.sh", "--dest", m, base + path); assert r.returncode != 0 and "FETCH FAILED" in r.stdout and os.listdir(m) == ["tasks.json"], (r.stdout, os.listdir(m))
    assert open(os.path.join(m, "tasks.json"), "rb").read() == body
bad = {"/f/html/tasks.json": b"<html>sign in</html>", "/f/err/tasks.json": b'{"error": "unauthorized"}', "/f/sha/tasks.json": b'{"tasks": []}'}; b2 = serve({k: (200, v, None) for k, v in bad.items()})
for path in bad:     # status 200 with the wrong content
    r = sh("pull_mcp.sh", "--dest", m, b2 + path + ("#" + "0" * 64 if "sha" in path else "")); assert r.returncode != 0 and "still in place" in r.stdout, (path, r.stdout + r.stderr)
    assert os.listdir(m) == ["tasks.json"] and open(os.path.join(m, "tasks.json"), "rb").read() == body, (path, os.listdir(m))
for s in ("pull_mcp.sh", "fetch_task_report.sh"):
    lim = re.search(r"curl -sS.*--max-time (\d+)", open(s, encoding="utf-8").read()); assert lim and int(lim.group(1)) < 177, s
PYCHECK

if [ -d ../template/_pipeline ]; then
"$PY" - <<'PYCHECK' 2>&1 && ok "init_workspace.sh --from-package: an older package opens, and its files win over blank template ones" \
    || bad "init_workspace.sh --from-package refuses an older package or ignores its files"
from smokelib import *
import zipfile
d = tempfile.mkdtemp(); ws = os.path.join(d, "ws"); r = sh("init_workspace.sh", ws); assert r.returncode == 0, r.stdout + r.stderr
cfg = os.path.join("_pipeline", "build", "report.config.json"); pkg = os.path.join(d, "p.zip")
with zipfile.ZipFile(pkg, "w") as z:
    for dp, _, fn in os.walk(ws):
        for n in fn:
            rel = os.path.relpath(os.path.join(dp, n), ws).replace(os.sep, "/")
            if "/scripts/" not in rel and rel not in ("client-profile.json", "README.md", "_pipeline/handoff/HANDOFF.md", cfg.replace(os.sep, "/")): z.write(os.path.join(dp, n), rel)
    z.writestr(cfg.replace(os.sep, "/"), json.dumps({"client_display_name": "STACK"}))
open(os.path.join(ws, "_pipeline", "CLAUDE.md"), "a", encoding="utf-8").write("\nMY EDIT\n")
r = sh("init_workspace.sh", ws, "--from-package", pkg); assert get(os.path.join(ws, cfg)) == {"client_display_name": "STACK"}, "the package's config lost to the blank template"
assert "MY EDIT" in open(os.path.join(ws, "_pipeline", "CLAUDE.md"), encoding="utf-8").read(), "a filled-in file was overwritten"
r = sh("init_workspace.sh", os.path.join(d, "ws2"), "--from-package", pkg); assert r.returncode == 0 and "[FILLED] client-profile.json" in r.stdout, r.stdout + r.stderr
PYCHECK
fi
rm -rf "$SMOKE_LIB"; if [ -n "$_OLD_PYTHONPATH" ]; then export PYTHONPATH="$_OLD_PYTHONPATH"; else unset PYTHONPATH; fi
if [ -n "${STANDALONE:-}" ]; then echo; echo "$fail check(s) failed"; [ "$fail" -eq 0 ]; fi
