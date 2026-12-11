#!/usr/bin/env bash
# Fetch the plangrid MCP's result packets into the workspace.
#
#   bash scripts/pull_mcp.sh '<packet url>[#<sha256>]' ['<packet url>[#<sha256>]' ...]
#
# Each get_tasks / list_sheets / pull_tasks / get_photos summary carries a
# `packet` {url, bytes, sha256, fetch}. Pass the url, and the sha256 after a
# '#', for each packet you need; the file name is the last path segment
# (tasks.json, sheets.json, photos.json) and lands in --dest (default
# ../plangrid_mcp, beside _pipeline/). The sha check proves the file on disk
# is the server's file: no model ever types this JSON. Exits nonzero on a
# failed fetch (404 = packet expired, call the tool again), a sha mismatch,
# or invalid JSON. Always prints one line per file. A file that fails any of
# these leaves an earlier good copy in place, and a server that stops answering
# is given up on after 75 s, before the shell tool kills the command.
set -u
dest="../plangrid_mcp"
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --dest) dest="$2"; shift 2 ;;
        -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
        *) args+=("$1"); shift ;;
    esac
done
if [ ${#args[@]} -eq 0 ]; then
    echo "usage: bash scripts/pull_mcp.sh '<packet url>[#<sha256>]' ..." >&2
    exit 2
fi
PY=""
for c in python3 python; do
    if "$c" -c "import sys" >/dev/null 2>&1; then PY="$c"; break; fi
done
[ -n "$PY" ] || { echo "pull_mcp.sh: no working python3/python on PATH" >&2; exit 2; }
mkdir -p "$dest"
# curl's stderr goes to a PRIVATE temp file. /tmp is shared between sandbox
# sessions (mounted nobody:nogroup, sticky), so a fixed /tmp/pull_mcp.err left
# by another session is unwritable here and bash aborts the whole command on
# the failed redirect: curl never runs and the script reports "FETCH FAILED
# (HTTP none; )", which reads like an egress block. Field result 2026-09-14.
err="$(mktemp "${TMPDIR:-/tmp}/pull_mcp.XXXXXX" 2>/dev/null || echo "$dest/.pull_mcp.$$.err")"
trap 'rm -f "$err"' EXIT
rc=0
# The packet just fetched is no good: remove it, never the one fetched earlier.
drop_part() {
    [ -f "$out" ] && echo "   the $name fetched earlier is still in place, unchanged"
    rm -f "$out.part"; rc=1
}
for spec in "${args[@]}"; do
    url="${spec%%#*}"
    sha=""
    [ "$spec" != "$url" ] && sha="${spec#*#}"
    name="${url##*/}"
    case "$name" in
        *.json) ;;
        *) echo "$name: not a packet url (expected .../files/<job>/<name>.json)"; rc=1; continue ;;
    esac
    out="$dest/$name"
    if code=$(curl -sS --connect-timeout 15 --max-time 75 -o "$out.part" -w '%{http_code}' "$url" 2>"$err"); then
        got_all=1
    else
        got_all=""
    fi
    if [ "$code" != "200" ] || [ -z "$got_all" ]; then
        echo "$name: FETCH FAILED (HTTP ${code:-none}; $(head -c 120 "$err" 2>/dev/null))"
        [ "$code" = "404" ] && echo "   the packet expired or the url is wrong: call the MCP tool again for a fresh one"
        drop_part; continue
    fi
    if [ -n "$sha" ]; then
        got=$("$PY" -c "import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$out.part")
        if [ "$got" != "$sha" ]; then
            echo "$name: SHA256 MISMATCH (expected $sha, got $got); not used"
            drop_part; continue
        fi
        shanote="sha ok"
    else
        shanote="sha not checked"
    fi
    summary=$("$PY" - "$out.part" <<'PYEOF'
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p, encoding="utf-8"))
except Exception as e:
    print(f"INVALID JSON: {e}"); sys.exit(1)
kind = os.path.basename(p).split(".")[0]
if kind in ("tasks", "sheets") and isinstance(d, dict) and kind not in d:   # an error message sent with status 200
    print(f"NOT A PACKET: no \"{kind}\" in it, it starts {json.dumps(d)[:120]}"); sys.exit(1)
if isinstance(d, dict) and "tasks" in d:
    tasks = d["tasks"]
    cov = d.get("coverage") or {}
    photos = sum(len(t.get("photos") or []) for t in tasks)
    served = sum(1 for t in tasks for ph in (t.get("photos") or []) if ph.get("download_url"))
    notes = []
    proj = cov.get("project")
    if isinstance(proj, dict) and (proj.get("address") or proj.get("custom_id")):
        notes.append("project metadata ok")
    dups = cov.get("duplicate_numbers")
    if dups:
        notes.append(f"DUPLICATE TASK NUMBERS: {sorted(dups)}")
    if cov.get("resync_required"):
        notes.append("resync_required=true")
    extra = f" [{'; '.join(notes)}]" if notes else ""
    print(f"{len(tasks)} tasks, {photos} photos ({served} with download_url){extra}")
elif isinstance(d, dict) and "sheets" in d:
    sheets = d["sheets"]
    titled = sum(1 for s in sheets if s.get("description"))
    print(f"{len(sheets)} sheets, {titled} titled")
elif isinstance(d, dict) and "photos" in d:
    print(f"{len(d['photos'])} photos")
else:
    print("json ok")
PYEOF
) || { echo "$name: $summary"; drop_part; continue; }
    mv -f "$out.part" "$out"
    echo "$name: $summary, $(wc -c < "$out" | tr -d ' ') bytes, $shanote -> $out"
done
exit $rc
