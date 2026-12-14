#!/usr/bin/env python3
"""
normalize_photos.py, letterbox every site photo onto one identical canvas.

Why letterbox: the report renders all photos at the exact same size. A source set
mixes portrait and landscape. Scaling each to a common *width* still leaves
different heights, which breaks both the uniform-grid rule and the row-height math
that pagination depends on. Letterboxing onto a single canvas makes every embedded
image byte-for-byte identical in dimensions, so rows are predictable.

CRITICAL: PIL does NOT apply EXIF orientation on save. ImageOps.exif_transpose()
must be called BEFORE resize or every portrait photo renders sideways in the docx,
while still looking correct in every normal image viewer. Easy to miss until the
document is built. Do not remove that call.

Changed from the NVA06B version: this reads data/items.json and pulls photos from
wherever they live (base and delta folders both), rather than globbing one source
directory, and names outputs by photo uid so items.json paths stay valid. The
canvas is always 700 x 933: gen_report.js draws every photo at that 3:4 shape, so
a landscape canvas (used until 0.9.18 when most photos were landscape) came out
squeezed to about half its width.

An iPhone .heic is opened through pillow-heif (heic_to_jpg.py).
A photo that cannot be opened (a damaged file) never stops the run: it is taken off its item, listed in the item's "photos_unreadable" in
items.json, and named in the output.

Usage:
    python3 normalize_photos.py --items data/items.json --dest images/thumbs_uniform
"""
import argparse
import json
import os

from PIL import Image, ImageOps

from heic_to_jpg import enable, srgb, whole

CANVAS_W, CANVAS_H = 700, 933   # matches PHOTO_H_DXA in gen_report.js


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--items", default="data/items.json")
    ap.add_argument("--dest", default="images/thumbs_uniform")
    ap.add_argument("--dims-out", default="data/thumb_dims.json")
    ap.add_argument("--quality", type=int, default=72)
    args = ap.parse_args()

    enable()
    items = json.load(open(args.items, encoding="utf-8"))
    os.makedirs(args.dest, exist_ok=True)

    dims, rotated, unreadable = {}, 0, []
    for item in items:
        for p in list(item["photos"]):
            try:
                whole(p["path"])
                with Image.open(p["path"]) as raw:
                    before = raw.size
                    im = ImageOps.exif_transpose(raw)   # MUST precede resize
                    if im.size != before:
                        rotated += 1
                    im = srgb(im)
            except FileNotFoundError:
                raise   # items.json is from another session: re-run consolidate.py, drop nothing
            except Exception as e:   # damaged or unknown: PIL and its decoders raise OSError, EOFError, SyntaxError, ...
                item["photos"].remove(p)
                item.setdefault("photos_unreadable", []).append(os.path.basename(p["path"]))
                unreadable.append(f"#{item['number']} {os.path.basename(p['path'])}: {str(e)[:80]}")
                continue

            scale = min(CANVAS_W / im.width, CANVAS_H / im.height)
            new = (max(1, round(im.width * scale)), max(1, round(im.height * scale)))
            im = im.resize(new, Image.LANCZOS)

            canvas = Image.new("RGB", (CANVAS_W, CANVAS_H), "white")
            canvas.paste(im, ((CANVAS_W - new[0]) // 2, (CANVAS_H - new[1]) // 2))

            name = f"{p['uid']}.jpg"
            canvas.save(os.path.join(args.dest, name), "JPEG",
                        quality=args.quality, optimize=True)
            dims[name] = [CANVAS_W, CANVAS_H]
    if unreadable:
        with open(args.items, "w", encoding="utf-8") as fh:
            json.dump(items, fh, indent=2)

    os.makedirs(os.path.dirname(os.path.abspath(args.dims_out)) or ".", exist_ok=True)
    json.dump(dims, open(args.dims_out, "w", encoding="utf-8"), indent=1)

    total_mb = sum(os.path.getsize(os.path.join(args.dest, n)) for n in dims) / 1e6
    print(f"normalized {len(dims)} photos ({rotated} EXIF-rotated) -> {args.dest}")
    if unreadable:
        print(f"PHOTOS UNREADABLE : {len(unreadable)}, left out of the report; say so in the finish list")
        for u in unreadable:
            print(f"   {u}")
    print(f"total embedded size: {total_mb:.1f} MB")
    print(f"wrote {args.dims_out}")


if __name__ == "__main__":
    main()
