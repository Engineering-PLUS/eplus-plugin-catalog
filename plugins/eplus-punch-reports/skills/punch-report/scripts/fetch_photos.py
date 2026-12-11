#!/usr/bin/env python3
"""
fetch_photos.py -- download the original site photos for an MCP pull.

The plangrid MCP's get_task tool returns each photo as a signed URL. This
script downloads every URL listed in <pull>/mcp_photo_urls.json into
<pull>/photos/<uid>__<title>.jpg, which is the name consolidate.py indexes on.

Run this FIRST, every run, before falling back to the Task Report PDF. The
originals are full resolution; the copies embedded in the Task Report PDF are
about 350 x 620 px and get upscaled in the rendered document. Whether a host
is reachable is a property of the seat on the day, not of the project, so do
not skip this step because a previous run, a memory note, or a prior package's
CLAUDE.md says the host was blocked.

    python3 scripts/fetch_photos.py --pull ../plangrid_mcp

Prints one summary line per outcome and exits 0 whether or not a photo failed;
exits 1 only when there is no photo metadata to work from. A large pull stops
itself after --budget seconds, before the shell tool would kill it, and the last
line says PARTIAL: run the same command again and it carries on. If any photo
failed, the last line says so and names the fallback:

    python3 scripts/extract_pdf_photos.py "../<Task Report>.pdf" --pull ../plangrid_mcp

Photo metadata comes from either place, in this order:
  1. the `photos` list inline on each task row in <pull>/tasks.json (the shape
     get_tasks returns since MCP 0.7); this script writes mcp_photo_urls.json
     from it, fresh every run, so a second get_tasks call (a new scope, or new
     links for expired ones) is always what gets downloaded
  2. <pull>/mcp_photo_urls.json, {"<task number>": [{"uid","title","created_at",
     "url" | "download_url" | "source_url"}, ...]} written from get_task
     results, for the tasks whose row carries no photos inline
Per photo, download_url (the MCP host's own copy) is preferred over url over
source_url (PlanGrid's S3 link).
"""
import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

# The first bytes of every format a photo host serves. An HTML sign-in or error
# page sent with status 200 has none of them.
IMAGE_MAGIC = (b"\xff\xd8\xff", b"\x89PNG", b"GIF8", b"RIFF", b"BM", b"II*\0", b"MM\0*")

EGRESS_HINT = ("blocked by the network allowlist (egress). File it with "
               "request_egress_allow per the error-reporting skill, then use the PDF route.")


def photo_name(uid, title):
    """<uid>__<title>.jpg, the name consolidate.py indexes on (by the uid). A
    title is free text in PlanGrid ("Rack 3/4"), so the characters no file name
    can hold become "_"."""
    safe = re.sub(r'[\\/:*?"<>|\x00-\x1f]', "_", str(title or uid))[:80]
    return f"{uid}__{safe}.jpg"


def pick_url(p):
    """Prefer the MCP host's copy (download_url: fetched server-side at original
    resolution, reachable on every seat), then the legacy `url`, then PlanGrid's
    own signed link (source_url: needs the photo bucket on the allowlist)."""
    for k in ("download_url", "url", "source_url"):
        if p.get(k):
            return p[k]
    return None


def task_rows(tasks_path):
    """The task rows of a tasks.json, whichever of its two shapes it has."""
    if not os.path.isfile(tasks_path):
        return []
    with open(tasks_path, encoding="utf-8") as f:
        data = json.load(f)
    return (data.get("tasks") if isinstance(data, dict) else data) or []


def lacks_photos(t):
    """True for a row that does not say what its photos are: no list, or an empty
    one while its own photos_count says there are some."""
    photos = t.get("photos")
    return not isinstance(photos, list) or (not photos and str(t.get("photos_count") or 0) != "0")


def photos_from_tasks(tasks_path):
    """{"<number>": [photo, ...]} from a get_tasks / pull_tasks result saved as
    tasks.json (either {"coverage", "tasks": [...]} or a bare list) whose rows
    carry `photos` inline. Empty dict if there is nothing inline."""
    out = {}
    for t in task_rows(tasks_path):
        photos = t.get("photos")
        if isinstance(photos, list) and photos and t.get("number") is not None:
            key = str(t["number"])
            bucket = out.setdefault(key, [])
            seen_uids = {item.get("uid") for item in bucket}
            for p in photos:
                if isinstance(p, dict) and p.get("uid") and p["uid"] not in seen_uids:
                    bucket.append({
                        "uid": p.get("uid"), "title": p.get("title"),
                        "created_at": p.get("created_at"),
                        "url": pick_url(p), "download_url": p.get("download_url"),
                        "source_url": p.get("source_url") or p.get("url"),
                    })
                    seen_uids.add(p["uid"])
    return out


def photo_metadata(pull):
    """{"<number>": [photo, ...]} for the pull as it is NOW: the photos inline in
    tasks.json win, mcp_photo_urls.json fills in tasks that carry none inline, and
    its entries for tasks no longer in tasks.json (an earlier, wider pull) are left
    out. Reading the file first kept expired links and missed new tasks forever."""
    tasks_path = os.path.join(pull, "tasks.json")
    meta_path = os.path.join(pull, "mcp_photo_urls.json")
    saved = {}
    if os.path.isfile(meta_path):
        with open(meta_path, encoding="utf-8") as f:
            saved = json.load(f) or {}
    rows = task_rows(tasks_path)
    if not rows:
        return saved
    inline, out = photos_from_tasks(tasks_path), {}
    for t in rows:
        n = str(t.get("number"))
        here, kept = inline.get(n), saved.get(n)
        if here and (not kept or any(pick_url(p) for p in here)):
            out[n] = here
        elif kept and (here or lacks_photos(t)):
            out[n] = kept
    return out


def fetch(url, dest, timeout, deadline=None):
    """Download to <dest>.part and rename only a whole image into place, so a
    download cut short (a dropped connection, the shell killing this script)
    never leaves half a photo that the next run would take for a finished one."""
    part = dest + ".part"
    req = urllib.request.Request(url, headers={"User-Agent": "eplus-punch-pipeline/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r, open(part, "wb") as f:
            while True:
                chunk = r.read(1 << 16)
                if not chunk:
                    break
                f.write(chunk)
                if deadline and time.monotonic() > deadline:
                    raise TimeoutError("ran out of time")
            size, declared = f.tell(), r.headers.get("Content-Length")
        if size == 0:
            raise IOError("empty response")
        if declared and declared.isdigit() and size < int(declared):
            raise IOError(f"cut short ({size} of {declared} bytes)")
        with open(part, "rb") as f:
            head = f.read(12)
        if not (head.startswith(IMAGE_MAGIC) or head[4:8] == b"ftyp"):
            raise IOError("the server did not send an image")
        os.replace(part, dest)
    finally:
        if os.path.exists(part):
            os.remove(part)


def is_whole(path):
    """A photo already on disk counts as done unless it is empty or a JPEG cut off
    before its end, which is what an interrupted download of 0.9.18 or earlier left."""
    size = os.path.getsize(path)
    if size == 0:
        return False
    with open(path, "rb") as f:
        if f.read(3) != b"\xff\xd8\xff":
            return True
        f.seek(max(0, size - 4096))
        if b"\xff\xd9" in f.read():
            return True
    try:   # no end marker near the end: cut off, or a phone that appends its own data
        from PIL import Image
        with Image.open(path) as im:
            im.load()
        return True
    except (ImportError, OSError, SyntaxError, ValueError):
        return False


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--pull", default="../plangrid_mcp",
                    help="folder holding mcp_photo_urls.json; photos/ is created inside it")
    ap.add_argument("--timeout", type=float, default=30.0)
    ap.add_argument("--budget", type=float, default=140.0,
                    help="stop after this many seconds and say PARTIAL (default 140; the shell tool stops a call at 177)")
    ap.add_argument("--force", action="store_true", help="re-download files that already exist")
    args = ap.parse_args()

    pull = os.path.abspath(args.pull)
    meta_path = os.path.join(pull, "mcp_photo_urls.json")
    tasks_path = os.path.join(pull, "tasks.json")
    if os.path.isfile(tasks_path) and not task_rows(tasks_path):
        print("ERROR: the pull holds 0 tasks; check the project and the filter of the get_tasks call, then fetch "
              "its packet again", file=sys.stderr)
        return 1
    meta = photo_metadata(pull)
    if photos_from_tasks(tasks_path):
        # MCP 0.7+ (get_tasks) returns each task's photos inline; materialise the
        # per-number map here, from today's tasks.json, so the other scripts read
        # the same photos this run fetches.
        with open(meta_path, "w", encoding="utf-8") as f:
            json.dump(meta, f, indent=1)
        print(f"photo metadata   : taken from the photos inline in tasks.json -> {os.path.basename(meta_path)}")
    if not meta:
        rows = task_rows(tasks_path)
        if rows and all(isinstance(t.get("photos"), list) and str(t.get("photos_count") or 0) == "0" for t in rows):
            print(f"photos listed     : 0 (none of the {len(rows)} tasks has a photo); nothing to fetch")
            return 0
    if not meta:
        print(f"ERROR: no photo metadata: neither {meta_path} nor inline photos in tasks.json "
              "(fetch the get_tasks packet with scripts/pull_mcp.sh, or write mcp_photo_urls.json from get_task results)",
              file=sys.stderr)
        return 1
    dest = os.path.join(pull, "photos")
    os.makedirs(dest, exist_ok=True)

    total = sum(len(photos) for photos in meta.values())
    ok = skipped = left = 0
    started = time.monotonic()
    failed = []
    hosts_failed = set()
    for num, photos in meta.items():
        for p in photos:
            url = pick_url(p)
            uid = p.get("uid")
            if not url or not uid:
                failed.append((num, uid, "no url in metadata"))
                continue
            out = os.path.join(dest, photo_name(uid, p.get("title")))
            if os.path.exists(out) and not args.force:
                if is_whole(out):
                    skipped += 1
                    continue
                os.remove(out)
            if time.monotonic() - started > args.budget:
                left += 1
                continue
            try:
                # 15 s of grace lets the photo in progress finish
                fetch(url, out, args.timeout, started + args.budget + 15)
                ok += 1
            except Exception as e:  # noqa: BLE001 - any failure is a per-photo failure
                if time.monotonic() - started > args.budget:
                    left += 1
                    continue
                reason = str(e).splitlines()[0][:120] if str(e) else type(e).__name__
                failed.append((num, uid, reason))
                hosts_failed.add(url.split("/")[2] if "//" in url else url)

    print(f"photos listed     : {total}")
    print(f"downloaded        : {ok} -> {dest}")
    if skipped:
        print(f"already present   : {skipped}")
    if left:
        print(f"not reached       : {left}")
    if failed:
        print(f"failed            : {len(failed)}")
        for num, uid, reason in failed[:20]:
            print(f"   item {num} {uid}: {reason}")
        if any("CONNECT" in r or "Tunnel" in r for _, _, r in failed):
            print(f"hosts {sorted(hosts_failed)} look {EGRESS_HINT}")
        if any("HTTP Error 40" in r for _, _, r in failed):
            # 403 from the photo host itself is an expired or refused link, not the
            # network: a blocked host fails before any HTTP status comes back
            print("note              : HTTP 403 or 404 means the photo links expired. Call get_tasks again, fetch "
                  "its packet with scripts/pull_mcp.sh, and run this command again before using the PDF.")
    if left and (ok or not failed):   # a run that got nothing through is a failure, not a part
        print(f"route             : PARTIAL, {left} of {total} photos still to fetch. Run the same command again; "
              "it carries on from here.")
    elif failed:
        print("route             : FALLBACK NEEDED. Run scripts/extract_pdf_photos.py against the "
              "Task Report PDF for the missing photos, and record 'pdf' as the photo route in "
              "PROCESS-LOG.md.")
    else:
        print("route             : live (original resolution). Record 'live' as the photo route.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
