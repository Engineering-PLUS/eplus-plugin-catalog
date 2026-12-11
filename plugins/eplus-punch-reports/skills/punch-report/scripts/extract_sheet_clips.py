#!/usr/bin/env python3
"""
extract_sheet_clips.py, pull the per-item annotated drawing clip (sheet + pin
stamp) out of a PlanGrid Task Report PDF.

This is a rewrite of an earlier script, which was hardcoded to one job in four
ways that all broke on the next project:
  - absolute input/output paths baked into the source
  - the heading string literal '#N <filler title>' (the next report used
    '#N General' and other real titles)
  - FIRST_CONTENT_PAGE = 3 hardcoded
  - the clip image size hardcoded to 2100x1500 (this report is 2000x1500) and
    a set of pixel offsets from the 'Sheet' label tuned to US Letter geometry
    (this report is A4, so the offsets landed in the wrong place entirely)

THE THREE TRAPS, and how this version handles them:

1. Table of Contents. The opening pages repeat every item heading with dot
   leaders and a page number, so a naive search for '#N' matches the ToC entry
   and every clip resolves to the wrong page. Handled by auto-detecting where
   the ToC ends (last page carrying dot-leader lines) rather than hardcoding.

2. The reported image bbox is LARGER than the visible region. PlanGrid draws
   the clip through a clip path that pymupdf does not expose via
   get_image_info(), so the reported bbox overruns the visible box, and on A4
   it overruns the page edge entirely (x1=658 on a 595pt page). The earlier fix
   was tuned pixel offsets from the 'Sheet' text label, which do not transfer
   between page sizes. This version instead locates the CLIP BOX BORDER, which
   PlanGrid draws as a real vector rectangle, and crops to that. No tuning, and
   it self-corrects across page sizes and layout changes.

3. Overflow. An item near a page bottom pushes its clip to the following page
   with no repeated heading. Detected and handled by falling back to the next
   page.

4. Duplicate clips. Two pins must never be given the same clip box. It happened
   once: two items carried byte-identical clips and one was therefore showing the
   wrong drawing. Every emitted clip is sha1-hashed; two pins cut from the same box
   get no clip and the script exits non-zero. Two identical clips cut from two
   different boxes, each under its own heading, are two pins dropped on one spot:
   both are kept, and reported.

5. Adjacent pins. The MCP task rows carry no pin coordinates, but PlanGrid
   centres every clip on its pin, so two clips that look the same are two pins
   at (nearly) the same spot on the same sheet. Each clip gets a 64-bit
   difference hash; pairs within a small Hamming distance are written to
   build/sheet_clip_similarity.json as "near_identical". That file, with the
   shared-photo check in consolidate.py, is the only evidence a draft may cite
   for "these two items might be the same condition". Similar-looking site
   photos are not evidence (field result 2026-09-09: two distinct blank-wall
   pins were flagged as a possible duplicate photo and the reviewer had to
   disprove it).

6. More than one Task Report. An export covers its own window, so a multi-visit
   report gets its clips from two or three PDFs, one run each. An item this PDF
   does not mention keeps the clip an earlier run cut (listed as
   "kept_from_earlier", because that PDF may have been the wrong one); an item
   it does mention gets this PDF's clip or none, and a clip file no longer in
   use is deleted.

Usage:
    bash scripts/install_deps.sh
    python3 extract_sheet_clips.py "<Task Report>.pdf" build/sheet_clips_jpg \
        --items-from data/items.json --dims-out build/sheet_clip_dims_jpg.json
"""
import argparse
import hashlib
import json
import os
import re
import sys
from collections import Counter

try:
    import pymupdf
except ImportError:
    sys.exit("pymupdf required:  bash scripts/install_deps.sh")

LEADER_RE = re.compile(r"\.{6,}\s*\d+")
TASK_HEADING_RE = re.compile(r"^#(\d{1,5})$")


def first_content_page(doc):
    """Last page carrying ToC dot-leader lines, plus one."""
    last_toc = -1
    for p in range(min(12, doc.page_count)):
        if len(LEADER_RE.findall(doc[p].get_text())) >= 3:
            last_toc = p
    return last_toc + 1


def extract_heading_candidates(page, pno):
    """Extract line-start `#N` heading candidates with typography metadata
    (skipping ToC leader lines and unstyled wrapped continuation lines)."""
    candidates = []
    data = page.get_text("dict")
    for block in data.get("blocks", []):
        if block.get("type") != 0:
            continue
        lines = block.get("lines", [])
        if not lines:
            continue
        block_sizes = [
            float(s.get("size") or 0)
            for ln in lines
            for s in ln.get("spans", [])
            if (s.get("text") or "").strip()
        ]
        min_block_size = min(block_sizes) if block_sizes else 0.0
        for line_idx, line in enumerate(lines):
            spans = [s for s in line.get("spans", []) if (s.get("text") or "").strip()]
            if not spans:
                continue
            line_text = " ".join((s.get("text") or "").strip() for s in spans).strip()
            if not line_text or LEADER_RE.search(line_text):
                continue
            tokens = line_text.split()
            m = TASK_HEADING_RE.fullmatch(tokens[0])
            if not m:
                continue
            first_span = spans[0]
            span_flags = int(first_span.get("flags") or 0)
            span_font = str(first_span.get("font") or "").lower()
            span_size = float(first_span.get("size") or 0)
            is_bold = bool(span_flags & 16) or ("bold" in span_font)
            is_block_larger = min_block_size > 0 and span_size >= min_block_size + 1.0
            if line_idx > 0 and not (is_bold or is_block_larger):
                continue
            bbox = line.get("bbox") or first_span.get("bbox")
            if not bbox:
                continue
            candidates.append({
                "num": int(m.group(1)),
                "pno": pno,
                "rect": pymupdf.Rect(bbox[0], bbox[1], bbox[2], bbox[3]),
                "size": span_size,
                "bold": is_bold,
            })
    return candidates


def select_report_headings(candidates):
    """Separate confident task headings from same-page and cross-page section
    boundaries using pure typography bands (matching plangrid-mcp b814d2c):
    - heading_size_floor = 0.75 * max_cand_size keeps smaller genuine headings
      while excluding tiny sub-body notes (e.g., 9pt bold under 16pt bold).
    - Boldness convention is computed only from candidates inside the size band
      so out-of-band bold notes never suppress regular-weight headings.
    - Same-page boundaries block preceding tasks from stealing a smaller
      in-band heading's drawing; cross-page boundaries stop overflow search on
      the following page from crossing any `#N` line.
    """
    if not candidates:
        return [], [], []
    max_cand_size = max(c["size"] for c in candidates)
    heading_size_floor = 0.75 * max_cand_size
    in_band = [
        c for c in candidates
        if max_cand_size <= 0 or c["size"] >= heading_size_floor
    ]
    has_band_bold = any(c["bold"] for c in in_band)
    band_min_size = min(c["size"] for c in in_band) if in_band else 0.0
    has_band_size_tier = (max_cand_size - band_min_size) >= 0.8

    confident, same_page_bounds, cross_page_bounds = [], [], []
    for c in candidates:
        item = (c["num"], c["pno"], c["rect"])
        cross_page_bounds.append(item)
        if max_cand_size > 0 and c["size"] < heading_size_floor:
            continue
        same_page_bounds.append(item)
        if has_band_bold:
            if c["bold"]:
                confident.append(item)
        elif has_band_size_tier:
            if c["size"] >= max_cand_size - 0.5:
                confident.append(item)
        else:
            confident.append(item)

    sort_key = lambda item: (item[1], item[2].y0, item[2].x0)
    confident.sort(key=sort_key)
    same_page_bounds.sort(key=sort_key)
    cross_page_bounds.sort(key=sort_key)
    return confident, same_page_bounds, cross_page_bounds


def find_clip_box(page, below_y, above_y=None):
    """
    The clip box is a real drawn rectangle. Pick the highest plausible one
    strictly below the heading and strictly above the next section boundary
    (`above_y`, when present). Filtering by aspect and size keeps this from
    matching table rules or photo frames.
    """
    best = None
    for dr in page.get_drawings():
        r = dr["rect"]
        if r.y0 < below_y:
            continue
        if above_y is not None and r.y1 > above_y:
            continue
        if not (90 < r.width < 340 and 55 < r.height < 280):
            continue
        aspect = r.width / r.height if r.height else 0
        if not (1.1 < aspect < 2.2):
            continue
        if best is None or r.y0 < best.y0:
            best = r
    return best


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pdf")
    ap.add_argument("out_dir")
    ap.add_argument("--items-from", default="data/items.json")
    ap.add_argument("--dims-out", default="build/sheet_clip_dims_jpg.json")
    # PlanGrid draws the clip box at a fixed 178 x 122 pt regardless of page size
    # (verified identical on Letter 612x792 and A4 595x842), so the source is small and
    # the render zoom is what determines print quality. The renderer now shows the clip
    # at double its previous width, about 3.17in, so 4x would land at roughly 225 dpi.
    # 6x gives about 337 dpi, which holds up in print. Raise this if the clip column is
    # ever widened again: display width and zoom have to move together or the clip just
    # gets bigger and blurrier.
    ap.add_argument("--zoom", type=float, default=6.0)
    ap.add_argument("--quality", type=int, default=80)
    ap.add_argument("--near-threshold", type=int, default=6,
                    help="max Hamming distance (of 64) between clip difference hashes to call two pins adjacent")
    args = ap.parse_args()

    doc = pymupdf.open(args.pdf)
    try:
        items = json.load(open(args.items_from, encoding="utf-8"))
        counts = Counter(i["number"] for i in items)
        # an export lists live tasks: one heading for a number that a deleted task also has is the live one's
        live = Counter(i["number"] for i in items if not i.get("deleted_in_plangrid"))
        targets = list(counts)
        earlier = {}
        if os.path.isfile(args.dims_out):
            with open(args.dims_out, encoding="utf-8") as fh:
                earlier = json.load(fh)

        start = first_content_page(doc)
        print(f"pages={doc.page_count}  content starts at page {start + 1} (auto-detected)")

        all_candidates = []
        for p in range(start, doc.page_count):
            all_candidates.extend(extract_heading_candidates(doc[p], p))
        headings, same_page_bounds, cross_page_bounds = select_report_headings(all_candidates)
        by_num = {}
        for idx, (num, _, _) in enumerate(headings):
            by_num.setdefault(num, []).append(idx)

        def next_boundary_after(pno, hrect):
            for _bnum, bpno, brect in same_page_bounds:
                if bpno == pno and brect.y0 > hrect.y0 + 0.5:
                    return bpno, brect.y0
            for _bnum, bpno, brect in cross_page_bounds:
                if bpno > pno:
                    return bpno, brect.y0
            return None, None

        os.makedirs(args.out_dir, exist_ok=True)
        dims, fallback, missing, collisions, kept = {}, [], [], [], []
        seen_hashes = {}  # sha1 of clip bytes -> (first pin that produced it, its page and box)
        duplicates, same_spot = [], []

        for n in targets:
            idxs = by_num.get(n)
            shared = (live[n] or counts[n]) > 1
            if not idxs:
                name = f"item_{n}.jpg"
                if not shared and name in earlier and os.path.isfile(os.path.join(args.out_dir, name)):
                    dims[name] = earlier[name]
                    kept.append(n)
                else:
                    missing.append(n)
                continue
            if len(idxs) > 1 or shared:
                # two PlanGrid tasks share this number: never guess which
                # drawing is whose. The item has NO clip, so it goes through
                # the same path as a missing clip (listed, checked by hand)
                collisions.append({"number": n, "pages": [headings[i][1] + 1 for i in idxs]})
                missing.append(n)
                continue
            _, pno, hrect = headings[idxs[0]]
            next_pno, next_y0 = next_boundary_after(pno, hrect)

            page = doc[pno]
            same_page_limit = next_y0 if next_pno == pno else None
            box = find_clip_box(page, hrect.y1, same_page_limit)
            used_fb = False

            if (
                box is None
                and pno + 1 < doc.page_count
                and (next_pno is None or next_pno >= pno + 1)
            ):
                # overflow: clip pushed to the following page, strictly above any heading on it
                next_page = doc[pno + 1]
                next_page_limit = next_y0 if next_pno == pno + 1 else None
                box = find_clip_box(next_page, 0.0, next_page_limit)
                if box is not None:
                    page = next_page
                    used_fb = True

            if box is None:
                missing.append(n)
                continue

            # inset by the border stroke so the frame line is not baked into the image
            clip = pymupdf.Rect(box.x0 + 0.8, box.y0 + 0.8, box.x1 - 0.8, box.y1 - 0.8) & page.rect
            pix = page.get_pixmap(clip=clip, matrix=pymupdf.Matrix(args.zoom, args.zoom))
            name = f"item_{n}.jpg"
            out_path = os.path.join(args.out_dir, name)
            pix.pil_save(out_path, format="JPEG",
                         quality=args.quality, optimize=True)
            # Two pins must never share a clip. It happened in circulation once: two
            # items carried byte-identical clips and one was therefore showing the
            # wrong drawing (segment A1 for a pin on segment A2). Byte-hash every
            # emitted clip and flag collisions loudly.
            with open(out_path, "rb") as fh:
                h = hashlib.sha1(fh.read()).hexdigest()
            where = (page.number, tuple(round(v, 1) for v in box))
            if h in seen_hashes:
                first, first_where = seen_hashes[h]
                (duplicates if where == first_where else same_spot).append((first, n))
            else:
                seen_hashes[h] = (n, where)
            dims[name] = [pix.width, pix.height]
            if used_fb:
                fallback.append(n)
    finally:
        doc.close()

    # One box claimed by two pins: no telling whose it is, so neither shows it.
    for n in sorted({n for pair in duplicates for n in pair}):
        dims.pop(f"item_{n}.jpg", None)
        missing.append(n)
    # gen_report.js draws any item_<N>.jpg it finds, so a clip with no entry in the
    # dims file (an earlier run's, for a pin that has none now) must not stay behind.
    for n in targets:
        if f"item_{n}.jpg" not in dims and os.path.isfile(os.path.join(args.out_dir, f"item_{n}.jpg")):
            os.remove(os.path.join(args.out_dir, f"item_{n}.jpg"))

    unresolved_candidates = (
        sorted({c["num"] for c in all_candidates})
        if (all_candidates and not headings)
        else []
    )

    os.makedirs(os.path.dirname(os.path.abspath(args.dims_out)) or ".", exist_ok=True)
    json.dump(dims, open(args.dims_out, "w", encoding="utf-8"), indent=1)

    # Adjacent pins: difference-hash every clip and compare all pairs. Clips are
    # centred on their pin, so a small Hamming distance means two pins at nearly
    # the same spot. Written beside the dims file for run_record.py and drafting.
    near = []
    try:
        from PIL import Image
        hashes = {}
        for name in dims:
            im = Image.open(os.path.join(args.out_dir, name)).convert("L").resize((9, 8), Image.BILINEAR)
            px = im.tobytes()  # 72 grey values, row-major
            bits = 0
            for row in range(8):
                for col in range(8):
                    bits = (bits << 1) | (1 if px[row * 9 + col] > px[row * 9 + col + 1] else 0)
            hashes[int(name[5:-4])] = bits
        nums = sorted(hashes)
        for i, a in enumerate(nums):
            for b in nums[i + 1:]:
                dist = bin(hashes[a] ^ hashes[b]).count("1")
                if dist <= args.near_threshold:
                    near.append([a, b, dist])
    except ImportError:
        print("  (Pillow missing; clip similarity not computed)")
    sim_path = os.path.join(os.path.dirname(os.path.abspath(args.dims_out)), "sheet_clip_similarity.json")
    json.dump({"near_identical": near, "byte_identical": duplicates, "same_spot": same_spot,
               # item numbers whose drawing is not from task_report but from one read before it
               # (finish_list.py names them; run_record.py copies this file into run.json)
               "kept_from_earlier": sorted(kept), "task_report": os.path.basename(args.pdf),
               # every item number the PDF has a page for, with a drawing or without one: finish_list.py
               # tells a Task Report of other pins from one whose tasks are not placed on a sheet
               "headings": sorted(set(by_num) | set(unresolved_candidates)),
               "collisions": collisions, "unresolved_headings": unresolved_candidates,
               "threshold": args.near_threshold,
               "meaning": "near_identical pairs are pins at nearly the same spot on the same sheet; "
                          "the only clip-based evidence for a possible duplicate item"},
              open(sim_path, "w", encoding="utf-8"), indent=1)

    print(f"extracted {len(dims)}/{len(targets)} sheet clips -> {args.out_dir}")
    print(f"  used overflow fallback : {fallback or 'none'}")
    print(f"  missing                : {missing or 'none'}")
    print(f"  duplicate headings     : {collisions or 'none'}")
    print(f"  duplicate clips        : {duplicates or 'none'}")
    if kept:
        print(f"  kept, earlier report   : {kept}  (not in this PDF; clips cut from an earlier Task Report)")
    if same_spot:
        print(f"  pins on the same spot  : {same_spot}  (identical clips, each from its own page box; both kept)")
    print(f"  near-identical clips   : {[(a, b) for a, b, _ in near] or 'none'}  (adjacent pins; see {os.path.basename(sim_path)})")
    print(f"  wrote {args.dims_out}")
    if unresolved_candidates:
        print(f"  WARNING: found {len(unresolved_candidates)} #N candidate(s) ({unresolved_candidates}) "
              "that could not be resolved as confident headings.")
    if collisions:
        print("  WARNING: duplicate task headings in the PDF: "
              + ", ".join(f"#{c['number']} (pages {', '.join(map(str, c['pages']))})" for c in collisions)
              + ". No clip was cut for them (they are listed as missing) rather than guessing "
              "which drawing belongs to which task.")
    if missing:
        print("  CHECK the missing items by hand before rendering.")
    if duplicates:
        pairs = ", ".join(f"pins {a} and {b}" for a, b in duplicates)
        sys.exit(f"ERROR: byte-identical clips for {pairs}. One of each pair is "
                 f"showing the wrong drawing, so neither has a clip now. A wrong "
                 f"drawing has shipped this way before; fix the Task Report or the "
                 f"heading match to get their clips.")


if __name__ == "__main__":
    main()
