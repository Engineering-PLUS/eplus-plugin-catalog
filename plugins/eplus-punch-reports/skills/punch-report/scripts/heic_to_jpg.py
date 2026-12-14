#!/usr/bin/env python3
"""
heic_to_jpg.py -- make iPhone photos (.heic, .heif) readable.

    python3 scripts/heic_to_jpg.py ../site_photos

Writes a .jpg beside every .heic / .heif in the folder, upright, at most 2400 px
on its long side, and leaves the original alone. Run it before you look at the
photos: neither the Read tool nor Word's photo grid takes a .heic. A .jpg of the
same name that is already there is kept and named (the phone exported both, or it
is another photo: look). notes_to_items.py converts the
photos it is given by itself, so either name works in data/notes_items.json.

It needs the pillow-heif package (scripts/install_deps.sh installs it). Without
it nothing stops: the photos are named here, left out of the report, and listed
for the user. Exit status 0 when every photo could be read, 2 when one could not.
"""
import argparse
import io
import os
import sys

HEIC = (".heic", ".heif")
LONG_SIDE = 2400


def enable():
    """Let PIL open .heic; False when pillow-heif is not installed or does not load."""
    try:
        import pillow_heif
        pillow_heif.register_heif_opener()
        return True
    except Exception:  # not installed, or built for another Pillow: the report goes on without these photos
        return False


def whole(path):
    """Raise when a .heic ends too early. libheif paints the tiles a half-copied file lacks in plain green
    and says nothing, so such a photo went into the report. Other kinds of file are left to PIL."""
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        if f.read(8)[4:] != b"ftyp":
            return
        at, passed = 0, set()
        while at < size:                             # the file is a row of boxes, each with its length in front
            f.seek(at)
            head = f.read(16)
            n, kind = int.from_bytes(head[:4], "big"), head[4:8]
            n = int.from_bytes(head[8:16], "big") if n == 1 else size - at if n == 0 else n
            if len(head) < 8 or n < 8 or at + n > size:
                if {b"meta", b"mdat"} <= passed and kind not in (b"meta", b"mdat"):
                    return                           # the photo is all there; some phones add data of their own
                raise OSError("the file is cut short (only partly copied)")
            if kind == b"mdat" and n > 8192:
                f.seek(at + n - 4096)
                if not any(f.read(4096)):
                    raise OSError("the end of the picture is empty (only partly copied)")
            passed.add(kind)
            at += n


def srgb(im):
    """im as RGB in the colours every viewer assumes: an iPhone saves in Display P3, and without its
    profile a red label came out duller than it is."""
    icc = im.info.get("icc_profile")
    if icc and im.mode in ("RGB", "RGBA"):
        try:
            from PIL import ImageCms
            im = ImageCms.profileToProfile(im.convert("RGB"), ImageCms.ImageCmsProfile(io.BytesIO(icc)),
                                           ImageCms.createProfile("sRGB"), outputMode="RGB")
        except Exception:                            # a profile nobody can read: the plain numbers, as before
            pass
    return im.convert("RGB")


def convert(src, dst):
    """src (.heic) as an upright .jpg at dst, capture time and all. Raises when it cannot be read."""
    from PIL import Image, ImageOps
    if not enable():
        raise OSError("pillow-heif is not installed, so .heic photos cannot be opened; run scripts/install_deps.sh")
    whole(src)
    with Image.open(src) as raw:
        im = ImageOps.exif_transpose(raw)           # pillow-heif turns it already; a tag that is left is honoured
        exif = im.getexif()
        exif.pop(0x0112, None)                      # upright now, so no orientation to apply twice
        im = srgb(im)
        im.info.pop("icc_profile", None)            # the numbers are sRGB now
        im.thumbnail((LONG_SIDE, LONG_SIDE))
        part = dst + ".part"
        im.save(part, "JPEG", quality=88, exif=exif.tobytes())
    os.replace(part, dst)                           # never a half-written photo under the final name


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("folder")
    a = ap.parse_args()
    if not os.path.isdir(a.folder):
        sys.exit(f"ERROR: {a.folder} is not a folder")
    names = sorted(f for f in os.listdir(a.folder) if f.lower().endswith(HEIC) and not f.startswith("."))
    have = {os.path.splitext(f)[0].lower() for f in os.listdir(a.folder) if f.lower().endswith((".jpg", ".jpeg"))}
    made, kept, bad = [], [], []
    for f in names:
        stem, ext = os.path.splitext(f)
        if sum(os.path.splitext(x)[0].lower() == stem.lower() for x in names) > 1:
            stem += "_" + ext[1:].lower()            # IMG_2.heic beside IMG_2.heif: two photos, two names
        src, dst = os.path.join(a.folder, f), os.path.join(a.folder, stem + ".jpg")
        if stem.lower() in have:
            kept.append(f)
            continue
        try:
            convert(src, dst)
            made.append(os.path.basename(dst))
        except Exception as e:  # damaged, or a kind libheif does not know: name it and go on
            bad.append(f"{f}: {str(e)[:120]}")
    print(f"heic photos  : {len(names)}; {len(made)} converted" + (f", {len(kept)} already have a .jpg" if kept else "")
          + (f", {len(bad)} NOT readable" if bad else ""))
    for b in bad:
        print(f"   {b}")
    if kept:
        print(f"   kept the .jpg already there for: {', '.join(kept)}. Look whether it shows the same; if not, use the .heic "
              "name in the notes file")
    return 2 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
