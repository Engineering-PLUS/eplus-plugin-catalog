#!/usr/bin/env python3
"""
import_reviewed_docx.py, recover a reviewer's edited report back into the pipeline.

STATUS: PROTOTYPE. NOT YET RUN END TO END AS A SINGLE PROGRAM. Assembled from
the ad hoc code that recovered 16 approved write-ups from a reviewed report on
one project and mapped every one to its PlanGrid pin. Packaged here as the
starting point for a first-class script. Expect to debug it the first time it
runs; check its output by hand before trusting the drafted entries it writes.

The gap this fills
------------------
The real workflow is:

    pipeline drafts  ->  reviewer edits heavily in Word  ->  more site visits
    happen  ->  the report must be rebuilt with the reviewer's wording intact

The pipeline has no answer for this. It can only draft from scratch, which
discards the reviewer's approved text. On the project this was written for the
reviewer had also deleted two items, merged two pins into one, retyped several
headings (destroying their bookmarks) and silently dropped one photo. None of
that is recorded anywhere except in the document itself.

The hard part is not parsing the docx. It is working out WHICH REPORT ITEM
CORRESPONDS TO WHICH PLANGRID PIN, because the document does not record it.

Matching strategy, and why
--------------------------
First attempt was photo caption timestamps: the report prints
`Photo 1  |  08/20/2026 16:23` and the source filenames are
`<uid>__20260820_162337_photo.jpg`. This is ambiguous the moment two photos share
a minute, and three did.

What works is PIXEL MATCHING. Compare a 32x32 greyscale signature of each image
embedded in the reviewer's document against each normalised thumbnail. On the
real data all 27 photos matched at distance 0.0, because the embedded image IS
the normalised thumbnail, byte for byte. It also identified, for free, the one
photo the reviewer had deleted.

Guard rail that must not be dropped
-----------------------------------
build_master.py's sanitize() rewrites " - " to ", " and collapses runs of
whitespace. Run it against the reviewer's recovered strings BEFORE loading them
and FAIL LOUDLY on any difference, rather than silently altering approved
wording. That check is implemented below and it is the reason verbatim lifting
was safe on this project. build_master.py applies the same check again to any
entry whose origin is reviewer_final or user_reviewed.

What it writes
--------------
The recovered wording goes INTO data/drafted_items.json: only the title,
description and corrective action of the items it matched change (origin
reviewer_final). Every other entry, editor notes, merges and omitted pins stay
as they are, and a timestamped .bak.json is written first. Until 0.9.18 the
file was replaced by the matched items alone, so the next render failed and the
merges, the dropped pins and every photo-less item's draft were gone. An item
with no photo is matched by its exact title, else by its exact description;
whatever could not be matched is named and keeps its earlier wording.

Items the reviewer merged (one report item matching photos from two pins) are
SKIPPED here. Encode them as a "merges" block in drafted_items.json
({"items": [...], "merges": [{"into": N, "from": M, "drop_photos": [...]}]}),
which build_master.py applies in memory; never mutate items.json.

Usage:
    python3 import_reviewed_docx.py <reviewed.docx> \
        --items data/items.json \
        --thumbs build/thumbs_uniform \
        -o data/drafted_items.json \
        [--report-map]
"""
import argparse
import datetime
import html
import json
import os
import re
import shutil
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_master import sanitize  # the one that will judge this text at the next build

P_RE = re.compile(r'<w:p[ >].*?</w:p>', re.S)
HEAD_RE = re.compile(r'<w:pStyle w:val="Heading1"/>')

# Where the corrective action ends: the note box, the photo block, or a continuation page.
AFTER_CA_RE = re.compile(r"^(EDITOR'S NOTE|Photos(,? see following page| \(continued\))?$|Photo \d+|Item \d+ \(continued\))")


# ----------------------------------------------------------------- docx parsing
def parse_reviewed(path):
    """Pull one record per Heading1 out of a rendered punch report."""
    with zipfile.ZipFile(path) as z:
        doc = z.read('word/document.xml').decode('utf8')
        rels = z.read('word/_rels/document.xml.rels').decode('utf8')
    rel_map = dict(re.findall(r'Id="([^"]+)"[^>]*Target="media/([^"]+)"', rels))

    paras = list(P_RE.finditer(doc))
    heads = [i for i, m in enumerate(paras) if HEAD_RE.search(m.group(0))]
    bounds = heads + [len(paras)]

    def txt(p):
        # a typed line break or tab counts as one; entities come back as the characters they are
        p = re.sub(r'<w:br/>|<w:cr/>', '<w:t>\n</w:t>', p)
        p = re.sub(r'<w:tab/>', '<w:t> </w:t>', p)
        return html.unescape(''.join(re.findall(r'<w:t(?: [^>]*)?>([^<]*)</w:t>', p)))

    out = []
    for k in range(len(heads)):
        lo, hi = bounds[k], bounds[k + 1]
        chunk = [paras[i].group(0) for i in range(lo, hi)]
        texts = [txt(p).strip() for p in chunk]

        if 'Item Description' not in texts:
            continue                      # a visit section title, also Heading 1
        media = []                        # (paragraph index, file)
        for i, p in enumerate(chunk):
            for rid in re.findall(r'r:embed="([^"]+)"', p):
                if rel_map.get(rid):
                    media.append((i, rel_map[rid]))

        def after(label, stop):
            """Every paragraph between this label and the next one, one per line."""
            if label not in texts:
                return None
            got = []
            for i in range(texts.index(label) + 1, len(texts)):
                if stop(texts[i]) or 'r:embed=' in chunk[i]:
                    break
                if texts[i]:
                    got.append(re.sub(r'[ \t]*\n\s*', '\n', texts[i]))
            return '\n'.join(got) or None

        body = texts.index('Item Description')
        out.append({
            'item_number': len(out) + 1,
            'title': texts[0],
            'description': after('Item Description', lambda t: t == 'Corrective Action'),
            'corrective_action': after('Corrective Action', AFTER_CA_RE.match),
            # The pin clip sits in the table above the description; photos come after
            # it. An item with no clip has no first image to skip.
            'clip_media': next((m for i, m in media if i < body), None),
            'photo_media': [m for i, m in media if i > body],
            'captions': [t for t in texts if re.match(r'^Photo \d+', t)],
        })
    return out, path


# ------------------------------------------------------------- pixel matching
def signature(path):
    """32x32 greyscale pixel vector, scaled by its own std so exposure differences
    do not dominate. Pure Python on purpose: numpy is not a pipeline dependency."""
    from PIL import Image
    im = Image.open(path).convert('L').resize((32, 32))
    vals = [float(v) for v in im.tobytes()]
    mean = sum(vals) / len(vals)
    std = (sum((v - mean) ** 2 for v in vals) / len(vals)) ** 0.5 or 1.0
    return [v / std for v in vals]


def distance(a, b):
    """Mean squared difference between two signatures."""
    return sum((x - y) ** 2 for x, y in zip(a, b)) / len(a)


def match_photos(reviewed, docx_path, thumbs_dir, items, absorbed, max_distance):
    import tempfile

    thumbs = {}
    for f in os.listdir(thumbs_dir):
        if f.lower().endswith('.jpg'):
            thumbs[os.path.splitext(f)[0]] = signature(os.path.join(thumbs_dir, f))

    uid_to_pin = {}
    for it in items:
        for p in it['photos']:
            # a pin already merged into another: its photos are the other item's
            uid_to_pin[p['uid']] = absorbed.get(it['number'], it['number'])

    scratch = tempfile.mkdtemp(prefix='reviewed_media_')
    with zipfile.ZipFile(docx_path) as z:
        for name in z.namelist():
            if name.startswith('word/media/') and not name.endswith('/'):
                with open(os.path.join(scratch, os.path.basename(name)), 'wb') as fh:
                    fh.write(z.read(name))

    for rec in reviewed:
        hits = []
        for m in rec['photo_media'] if thumbs else []:
            sig = signature(os.path.join(scratch, m))
            best = min(((uid, distance(sig, t))
                        for uid, t in thumbs.items()), key=lambda x: x[1])
            hits.append({'media': m, 'uid': best[0], 'distance': round(best[1], 4),
                         'pin': uid_to_pin.get(best[0])})
        rec['photo_matches'] = hits
        rec['pins'] = sorted({h['pin'] for h in hits if h['pin'] is not None and h['distance'] <= max_distance})
    return reviewed


# ------------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(
        description='PROTOTYPE, not yet run end to end. Recover reviewer-approved '
                    'wording from an edited report into drafted_items.json.')
    ap.add_argument('reviewed_docx')
    ap.add_argument('--items', default='data/items.json')
    ap.add_argument('--thumbs', default='build/thumbs_uniform')
    ap.add_argument('-o', '--out', default='data/drafted_items.json')
    ap.add_argument('--report-map', action='store_true',
                    help='print the item to pin mapping and exit without writing')
    ap.add_argument('--max-distance', type=float, default=0.05,
                    help='refuse a photo match worse than this')
    args = ap.parse_args()

    items = json.load(open(args.items, encoding='utf-8'))
    reviewed, path = parse_reviewed(args.reviewed_docx)
    doc = {'items': []}
    if os.path.isfile(args.out):
        doc = json.load(open(args.out, encoding='utf-8'))
        doc = doc if isinstance(doc, dict) else {'items': doc}
    drafts = {int(d['number']): d for d in doc.setdefault('items', [])}
    absorbed = {m['from']: m['into'] for m in doc.get('merges') or []}
    out_already = {int(n) for n in doc.get('omit') or []} | set(absorbed)
    reviewed = match_photos(reviewed, path, args.thumbs, items, absorbed, args.max_distance)
    # An item with no photo to go by: its exact title, else its exact description,
    # when exactly one draft nobody else matched reads the same.
    for field in ('title', 'description'):
        for rec in reviewed:
            taken = {p for r in reviewed for p in r['pins']} | out_already
            same = [n for n, d in drafts.items() if n not in taken and rec[field]
                    and sanitize(d.get(field) or '') == sanitize(rec[field])]
            if not rec['pins'] and len(same) == 1:
                rec['pins'] = same

    in_doc = {p for rec in reviewed for p in rec['pins']}
    print(f'{len(reviewed)} items recovered from {os.path.basename(path)}\n')
    problems = []
    for rec in reviewed:
        bad = [h for h in rec['photo_matches'] if h['distance'] > args.max_distance]
        flag = '  <-- CHECK' if (bad or len(rec['pins']) != 1) else ''
        print(f"  item {rec['item_number']:>2} -> pins {rec['pins']}  "
              f"{len(rec['photo_matches'])} photo(s){flag}")
        if bad:
            problems.append(f"item {rec['item_number']}: weak photo match "
                            f"{[(h['media'], h['distance']) for h in bad]}")
        if len(rec['pins']) > 1:
            problems.append(f"item {rec['item_number']}: spans pins {rec['pins']}, "
                            f"the reviewer merged them. Encode as a merges block "
                            f"in drafted_items.json; the absorbed pin is omitted "
                            f"automatically.")
        if not rec['pins']:
            problems.append(f"item {rec['item_number']}: no pin matched, "
                            f"possibly an item the reviewer wrote by hand. "
                            f"NOT imported: {rec['title']!r}")
    gone = sorted(set(drafts) - in_doc - out_already - {i['number'] for i in items if i.get('deleted_in_plangrid')})
    if gone:
        problems.append("in the drafts but not matched in the reviewed document: " + ', '.join(f'#{n}' for n in gone)
                        + ". Their earlier wording is kept; if the reviewer deleted them: update_report.py --drop "
                        + ','.join(map(str, gone)))

    # Photos present in the pull but absent from the reviewed document were
    # deliberately deleted by the reviewer. Surface, never silently restore.
    used = {h['uid'] for rec in reviewed for h in rec['photo_matches'] if h['distance'] <= args.max_distance}
    dropped = [(it['number'], p['title']) for it in items if absorbed.get(it['number'], it['number']) in in_doc
               for p in it['photos'] if p['uid'] not in used]
    if dropped:
        print(f'\nphotos in the pull but NOT in the reviewed document '
              f'(reviewer deleted these, do not restore): {dropped}')

    claimed = [r['pins'][0] for r in reviewed if len(r['pins']) == 1]
    split = {n for n in claimed if claimed.count(n) > 1}
    for n in sorted(split):
        problems.append(f'#{n} matches more than one item, the reviewer split it. NOT imported; its earlier wording is kept')
    for rec in reviewed:
        for f in ('description', 'corrective_action'):
            if rec['pins'] and not rec[f]:
                problems.append(f"item {rec['item_number']}: no {f.replace('_', ' ')} in the reviewed document; the earlier one is kept")

    if problems:
        print('\nNEEDS A DECISION:')
        for p in problems:
            print('  ' + p)

    if args.report_map:
        return

    changed, unsafe, n_in = [], [], 0
    for rec in reviewed:
        if len(rec['pins']) != 1 or rec['pins'][0] in split:
            continue
        n_in += 1
        pin = rec['pins'][0]
        got = {f: rec[f] for f in ('title', 'description', 'corrective_action') if rec[f]}
        for field, v in got.items():
            if sanitize(v) != v:
                unsafe.append(f"item {rec['item_number']} {field}: build_master's "
                              f"sanitizer would alter approved wording: {v!r}")
        entry = drafts.setdefault(pin, {'number': pin})
        changed += [f'#{pin} {f}' for f, v in got.items() if entry.get(f) != v]
        # build_master.py must treat this as untouchable.
        entry.update({f: sanitize(entry.get(f) or '') for f in ('title', 'description', 'corrective_action') if f not in got})
        entry.update(got, origin='reviewer_final', confidence='reviewer approved')

    if unsafe:
        raise SystemExit('REFUSING TO WRITE. The sanitizer would change the '
                         "reviewer's text:\n  " + '\n  '.join(unsafe))

    doc['items'] = [drafts[n] for n in sorted(drafts)]
    if os.path.isfile(args.out):
        bak = f'{args.out}.{datetime.datetime.now():%Y%m%d_%H%M%S}.bak.json'
        shutil.copy2(args.out, bak)
        print(f'\nbackup: {bak}')
    with open(args.out, 'w', encoding='utf-8') as fh:
        json.dump(doc, fh, indent=2, ensure_ascii=False)
    print(f"wrote {n_in} reviewer_final items of {len(drafts)} -> {args.out}; wording changed: {', '.join(changed) or 'none'}")
    print('Items spanning multiple pins were SKIPPED and must be encoded as a '
          'merges block in drafted_items.json before re-running.')
    print('PROTOTYPE: check every recovered entry against the reviewed document '
          'before rendering from it.')


if __name__ == '__main__':
    main()
