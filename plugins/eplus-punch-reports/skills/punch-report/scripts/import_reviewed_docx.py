#!/usr/bin/env python3
"""
import_reviewed_docx.py, recover a reviewer's edited report back into the pipeline.

It has been run on files edited by script and saved by LibreOffice, not yet on many
real ones saved by Word: compare every entry it writes with the reviewed document.

The gap this fills
------------------
The real workflow is:

    pipeline drafts  ->  reviewer edits heavily in Word  ->  more site visits
    happen  ->  the report must be rebuilt with the reviewer's wording intact

Drafting from scratch would discard the reviewer's approved text. On the
project this was written for the reviewer had also deleted two items, merged
two pins into one, retyped several headings (destroying their bookmarks) and
silently dropped one photo. None of that is recorded anywhere except in the
document itself.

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
build_master.py's sanitize() replaces dashes and collapses runs of whitespace,
and refuses approved text it would still change. The recovered strings go
through the same cleaning as the review sheet and update_report.py BEFORE they
are loaded, and every field it changed is printed with both texts, so approved
wording is never altered silently. Until 0.9.19 one double space typed in Word
stopped the import of every item.

What the reviewer changed, and what they only left alone
--------------------------------------------------------
A reviewed copy of v0.1 can come back after v0.2 was reworded. Taking all of its
text would put the old wording back. gen_report.js therefore records the text
and photos of every render in data/printed_wording.json and stamps the .docx
with the record's id. Here each field is compared with what that render printed:
a field the reviewer left alone keeps the current draft, a field they changed is
taken, and when the draft changed too both texts are printed. For a document
from before 0.9.19 there is no record, so all of its text is taken and every
approved wording that gives way to it is printed.

What it writes
--------------
The recovered wording goes INTO data/drafted_items.json: only the title,
description and corrective action of the items it matched change (origin
reviewer_final). Every other entry, editor notes, merges and omitted pins stay
as they are, and a timestamped .bak.json is written first. Until 0.9.18 the
file was replaced by the matched items alone, so the next render failed and the
merges, the dropped pins and every photo-less item's draft were gone. An item
with no photo is matched by its title or its description, and only where one pin
of that version (dropped and merged ones count) and one item of the document have
it: with "Missing label" on two pins, one finding's words used to land on the
other. An item whose words are one pin's and whose photo is another's is not
imported either. Whatever could not be matched is named and keeps its earlier wording.

A photo the reviewer deleted in Word goes on the entry's "removed_photos", and
build_master.py leaves it out from then on. What cannot come back by itself is
named under NEEDS A DECISION, recorded in data/reviewed_docx.json for the packager
and the finish list, and never dropped quietly: a photo pasted in Word (saved in
review/, which the package keeps), an Editor's Note deleted or reworded, and a
change to a date, a drawing sheet or location, a caption, a visit title, page 1,
the contents page, the header or footer, a photo moved to another item, a photo
thrown away while two items were merged, the order of the photos, the order of
the items, or a row added in the review sheet (R1) that is not in the document.
Text and pictures deleted or moved with Track Changes on count as deleted or moved.

Items the reviewer merged (one report item matching photos from two pins, the
second of which has no item of its own any more) are SKIPPED here. Encode them
as a "merges" block in drafted_items.json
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
import functools
import hashlib
import html
import json
import os
import re
import shutil
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from package import accepted, around_items, distance, render_id, signature
from update_report import clean, quoted  # clean: build_master.py's sanitize(), which will judge this text at the next build

P_RE = re.compile(r'<w:p[ >].*?</w:p>', re.S)
HEAD_RE = re.compile(r'<w:pStyle w:val="Heading1"/>')

# Where the corrective action ends: the note box, the photo block, or a continuation page.
# A caption is "Photo 2  |  08/27/2026 10:02" or a bare "Photo 2"; "Photo 2 shows the lug" is a sentence.
PHOTOS = r"Photos(,? see following page| \(continued\))?$|Photo \d+(\s*\||$)|Item \d+ \(continued\)"
AFTER_CA_RE = re.compile(rf"^(EDITOR'S NOTE|{PHOTOS})")

NOTE_RE = re.compile(r"^EDITOR'S NOTE")
PRECEDENT = 'EPLUS precedent basis: '
AFTER_NOTE_RE = re.compile(rf"^({PHOTOS})")
# the renderer's own lines among the photos
PHOTO_FRAME_RE = re.compile(r"^(Photos(,? see following page| \(continued\))?$|Item \d+ \(continued\)|\[image unavailable\]$)")


@functools.lru_cache(maxsize=None)
def flat(t):
    return re.sub(r'\s+', ' ', clean(t))


def same(a, b):
    """The same words, whatever Word did to the spacing and the dashes."""
    return flat(a) == flat(b)


def caption(t):
    """What a photo caption says after its number, which the next render gives anew."""
    return flat(re.sub(r'^Photo \d+\s*\|?', '', t))


def differ(printed, found):
    """(lines that are gone, lines that are new), each kept line counted once."""
    new = list(found)
    gone = [t for t in printed if t not in new or new.remove(t)]
    return gone, new


def as_printed(field, text):
    """A draft's field as build_master.py puts it in the report."""
    text = clean(text)
    return text[:1].upper() + text[1:] if field == 'corrective_action' else text


def printed_wording(path, data_dir):
    """What the render this document came from printed, or None: by the id gen_report.js stamped on
    it, else (the stamp was stripped) by the version in its file name."""
    try:
        with open(os.path.join(data_dir, 'printed_wording.json'), encoding='utf-8') as fh:
            renders = json.load(fh)['renders']
    except (OSError, ValueError, KeyError):
        return None
    with zipfile.ZipFile(path) as z:
        stamp = render_id(z)
    if stamp:
        return next((r for r in reversed(renders) if r['id'] == stamp), None)
    m = re.search(r'^(.*-DRAFT-v\d+\.\d+)(?!\d)', os.path.basename(path), re.I)
    return next((r for r in reversed(renders) if m and os.path.splitext(r['file'])[0].lower() == m.group(1).lower()), None)


# ----------------------------------------------------------------- docx parsing
def parse_reviewed(path):
    """One record per item of a rendered punch report, and (title, the lines under it) of every other
    Heading 1: a visit section, or an item whose "Item Description" line somebody retyped."""
    with zipfile.ZipFile(path) as z:
        doc = accepted(z.read('word/document.xml').decode('utf8'))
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

    out, others = [], []
    for k in range(len(heads)):
        lo, hi = bounds[k], bounds[k + 1]
        chunk = [paras[i].group(0) for i in range(lo, hi)]
        texts = [txt(p).strip() for p in chunk]

        if 'Item Description' not in texts:
            others.append((texts[0], '\n'.join(t for t in texts[1:] if t)))
            continue
        media = []                        # (paragraph index, file)
        for i, p in enumerate(chunk):
            for rid in re.findall(r'r:embed="([^"]+)"', p):
                if rel_map.get(rid):
                    media.append((i, rel_map[rid]))

        def after(label, stop):
            """Every paragraph between this label and the next one, one per line. A picture ends the
            corrective action (the photo grid) and not the description (one pasted into it)."""
            if label not in texts:
                return None
            got = []
            for i in range(texts.index(label) + 1, len(texts)):
                if stop(texts[i]) or (label == 'Corrective Action' and 'r:embed=' in chunk[i]):
                    break
                if texts[i]:
                    got.append(re.sub(r'[ \t]*\n\s*', '\n', texts[i]))
            return '\n'.join(got) or None

        # the red internal box: its note, and the precedent line under it
        note = next((i for i, t in enumerate(texts) if NOTE_RE.match(t)), None)
        lines, boxed = [], {note}
        for i in range(note + 1, len(texts)) if note is not None else []:
            if AFTER_NOTE_RE.match(texts[i]) or 'r:embed=' in chunk[i]:
                break
            boxed.add(i)
            lines.append(re.sub(r'[ \t]*\n\s*', '\n', texts[i]))
        box = '\n'.join(t for t in lines if t)
        at = box.find(PRECEDENT)

        body = texts.index('Item Description')
        action = texts.index('Corrective Action') if 'Corrective Action' in texts else body
        grid = next((i for i in range(action + 1, len(texts)) if AFTER_NOTE_RE.match(texts[i]) or 'r:embed=' in chunk[i]), len(texts))
        out.append({
            'item_number': len(out) + 1,
            'title': texts[0],
            'description': after('Item Description', lambda t: t == 'Corrective Action' or AFTER_CA_RE.match(t)),
            'corrective_action': after('Corrective Action', AFTER_CA_RE.match),
            # The pin clip sits in the table above the description; photos come after
            # it. An item with no clip has no first image to skip.
            'clip_media': next((m for i, m in media if i < body), None),
            'photo_media': [m for i, m in media if i > body],
            # what else a person can have typed over: the table above the description, the lines by the photos
            'head': [t for t in texts[1:body] if t and t != '(no pin clip)'],
            'by_photos': [t for i, t in enumerate(texts) if i >= grid and i not in boxed and t and not PHOTO_FRAME_RE.match(t)],
            'head_media': [m for i, m in media if i < body],
            'editor_note': re.sub(r'^Note: ?', '', (box[:at] if at >= 0 else box)).strip(),
            'precedent_note': box[at + len(PRECEDENT):].strip() if at >= 0 else '',
        })
    return out, others


# ------------------------------------------------------------- pixel matching
def match_photos(reviewed, docx_path, thumbs_dir, owners, title_of, max_distance):
    """owners: photo uid -> the items it belongs to, in report order. One photo can be on two pins."""
    import tempfile

    thumbs = {}
    for f in os.listdir(thumbs_dir) if os.path.isdir(thumbs_dir) else []:
        if f.lower().endswith('.jpg'):
            thumbs[os.path.splitext(f)[0]] = signature(os.path.join(thumbs_dir, f))

    scratch = tempfile.mkdtemp(prefix='reviewed_media_')
    with zipfile.ZipFile(docx_path) as z:
        for name in z.namelist():
            if name.startswith('word/media/') and not name.endswith('/'):
                with open(os.path.join(scratch, os.path.basename(name)), 'wb') as fh:
                    fh.write(z.read(name))

    for rec in reviewed:
        hits = []
        for m in rec['photo_media']:
            try:
                sig = signature(os.path.join(scratch, m))
            except Exception:                      # a metafile or another kind Pillow cannot open: not ours
                sig = None
            near = sorted((distance(sig, t), uid) for uid, t in thumbs.items()) if sig else []
            # every copy of this picture (one photo can be on two pins), not merely a similar shot
            good = [(d, uid) for d, uid in near if d <= max_distance and d <= near[0][0] + 0.001]
            pins = list(dict.fromkeys(k for _, uid in good for k in owners.get(uid, [])))
            hits.append({'media': m, 'path': os.path.join(scratch, m), 'uids': [uid for _, uid in good],
                         'distance': round(near[0][0], 4) if near else None, 'pins': pins})
        rec['photo_matches'] = hits
        rec['head_matches'] = [{'media': m, 'path': os.path.join(scratch, m)} for m in rec['head_media']]
        sure = {h['pins'][0] for h in hits if len(h['pins']) == 1}
        for h in hits:
            if len(h['pins']) > 1 and not sure & set(h['pins']):
                rec.setdefault('either', []).append(h['pins'])
        rec['pins'] = sorted(sure, key=str)

    # A photo two pins share says "one of these". The item's own title settles it, else the
    # report's order: the first such item is the first such pin nobody else has.
    for by_title in (True, False):
        for rec in reviewed:
            for pins in rec.get('either', []):
                taken = {k for r in reviewed for k in r['pins']}
                free = [k for k in pins if k not in taken]
                if set(pins) & set(rec['pins']) or not free:
                    continue
                if by_title:
                    free = [k for k in free if same(title_of(k), rec['title'])]
                if free:
                    rec['pins'] = sorted(set(rec['pins']) | {free[0]}, key=str)
                    rec['chosen'] = (free[0], pins, 'its title' if by_title else 'the order in the report')
    return reviewed


def md5(path):
    with open(path, 'rb') as fh:
        return hashlib.md5(fh.read()).hexdigest()


def by_hand(pictures, printed, args):
    """The pictures above the description that are not the drawing clip that version had there."""
    if not pictures or not printed.get('clip'):
        return pictures
    clip = os.path.join(os.path.dirname(os.path.abspath(args.thumbs)), 'sheet_clips_jpg',
                        f"item_{printed['ref'].lstrip('#')}.jpg")
    if not os.path.isfile(clip) or md5(clip) != printed['clip']:
        return pictures[1:]                        # cut again since: only a second picture is surely new
    try:
        ours = signature(clip)                     # by the pixels, because Word may compress it when it saves
        return [h for h in pictures if distance(signature(h['path']), ours) > args.max_distance]
    except Exception:
        return pictures[1:]


# ------------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(
        description='Recover reviewer-approved wording from an edited report into drafted_items.json.')
    ap.add_argument('reviewed_docx')
    ap.add_argument('--items', default='data/items.json')
    ap.add_argument('--thumbs', default='build/thumbs_uniform')
    ap.add_argument('-o', '--out', default='data/drafted_items.json')
    ap.add_argument('--report-map', action='store_true',
                    help='print the item to pin mapping and exit without writing')
    ap.add_argument('--max-distance', type=float, default=0.05,
                    help='refuse a photo match worse than this')
    args = ap.parse_args()
    if args.reviewed_docx.lower().endswith('-cover.docx'):
        sys.exit('ERROR: a cover cannot be imported, it has no items. A fact typed there (a name, an address, a date) goes in with '
                 'update_report.py --set; anything else is copied onto the new cover in Word. Nothing was changed.')

    with open(args.items, encoding='utf-8') as fh:
        items = json.load(fh)
    path = args.reviewed_docx
    reviewed, others = parse_reviewed(path)
    doc = {'items': []}
    if os.path.isfile(args.out):
        with open(args.out, encoding='utf-8') as fh:
            doc = json.load(fh)
        doc = doc if isinstance(doc, dict) else {'items': doc}
    doc.setdefault('items', [])
    data_dir = os.path.dirname(os.path.abspath(args.out))

    # An item is known by its number, by its uid when two PlanGrid tasks share the number
    numbers = [i['number'] for i in items]
    uids = {str(i['uid']): i for i in items if i.get('uid')}
    number_of = {}

    def key_of(number, uid=None):
        k = uid if uid in uids and numbers.count(number) > 1 else number
        number_of[k] = number
        return k

    def key_named(v):
        """The key of a merge end or an omitted pin, which may be a number or a uid."""
        v = str(v).strip()
        if v in uids:
            return [key_of(uids[v]['number'], v)]
        n = int(v.lstrip('#')) if v.lstrip('#').isdigit() else v
        return [key_of(n, i.get('uid')) for i in items if i['number'] == n] or [n]

    def label(k):
        if re.fullmatch(r'R\d+', str(k)):                # a row a reviewer added in the sheet
            return k
        return f'#{number_of.get(k, k)}' + (f' uid {k}' if k in uids else '')

    def arg(k):
        return f'--item {k}'

    def edits(changes):
        """The command that puts these fields on these items, safe to run as it is printed."""
        return 'update_report.py --edits /dev/stdin <<< ' + quoted(json.dumps(
            [{'number': number_of[k], **({'uid': k} if k in uids else {}), **fields} for k, fields in changes.items()], ensure_ascii=False))

    item_of = {key_of(i['number'], i.get('uid')): i for i in items}
    doc['items'] = [d for n, d in enumerate(doc['items']) if d not in doc['items'][:n]]
    drafts, drafted_uids = {}, {d.get('uid') for d in doc['items']}
    for d in doc['items']:
        k = key_of(int(d['number']), d.get('uid'))
        if k not in item_of:
            # an entry without a uid is the one live task's, when the other with its number is deleted
            live = [i for i in items if i['number'] == k and i.get('uid') not in drafted_uids
                    and not i.get('deleted_in_plangrid')]
            k = key_of(k, live[0].get('uid')) if len(live) == 1 else k
        drafts[k] = d
    absorbed = {k: key_named(m['into'])[0] for m in doc.get('merges') or [] for k in key_named(m['from'])}
    for k in absorbed:                             # 7 into 6 and 6 into 2: 7 is in 2
        seen = {k}
        while absorbed[k] in absorbed and absorbed[k] not in seen:
            seen.add(absorbed[k])
            absorbed[k] = absorbed[absorbed[k]]
    dropped = {k for n in doc.get('omit') or [] for k in key_named(n)}
    out_already = dropped | set(absorbed)
    if len(item_of) < len(items):
        sys.exit('ERROR: two entries in items.json have the same number and no uid, so nothing tells them apart')

    base = printed_wording(path, data_dir)
    was = {key_of(int(r['ref'].lstrip('#')), r.get('uid')): r for r in base['items']
           if r['ref'].lstrip('#').isdigit()} if base else {}
    owners = {}
    for k in list(was) + sorted((k for k in item_of if k not in was), key=lambda k: item_of[k]['number']):
        for p in item_of[k]['photos'] if k in item_of else []:
            # a pin already merged into another: its photos are the other item's
            into = absorbed.get(k, k)
            if into not in owners.setdefault(p['uid'], []):
                owners[p['uid']].append(into)
    # a pin taken out of the report only answers for a photo no other pin has
    owners = {u: [k for k in ks if k not in out_already] or ks for u, ks in owners.items()}
    title_of = lambda k: (was.get(k) or drafts.get(k) or {}).get('title') or ''
    reviewed = match_photos(reviewed, path, args.thumbs, owners, title_of, args.max_distance)
    try:
        with open(os.path.join(data_dir, 'review_sheet.json'), encoding='utf-8') as fh:
            rows_added = {a['plangrid_ref']: a for a in json.load(fh).get('added', [])}
    except (OSError, ValueError):
        rows_added = {}
    # every row that version had, each with the words it was printed with and the ones it has now
    printed = {key_of(int(r['ref'].lstrip('#')), r.get('uid')) if r['ref'].lstrip('#').isdigit() else r['ref']: r
               for r in base['items']} if base else {}
    rows = {k: [r, drafts.get(k) or rows_added.get(k) or {}] for k, r in printed.items()} if base else {
        k: [r] for k, r in {**drafts, **rows_added}.items()}

    def reads_like(rec, field):
        """The rows of that version with this title or description, dropped and merged ones too."""
        return {k for k, texts in rows.items() if rec[field] and any(x.get(field) and same(x[field], rec[field]) for x in texts)}

    def named_by(rec):
        """The rows its title and its description name, each only where one row and one item have it."""
        hits = [reads_like(rec, f) for f in ('title', 'description')
                if sum(bool(r[f]) and same(r[f], rec[f] or '') for r in reviewed) == 1]
        return {k for found in hits if len(found) == 1 for k in found}

    for rec in reviewed:
        rec['held'] = set(rec['pins'])                # what its photos say
        rec['reads'] = reads_like(rec, 'title') | reads_like(rec, 'description')
        rec['names'] = named_by(rec)
        if rec['pins']:
            if rec['names'] and not {absorbed.get(k, k) for k in rec['names']} & rec['held']:
                rec['torn'], rec['pins'] = True, []       # one pin's photo under another one's words
        elif not rec.get('either') and len(rec['names']) == 1:
            k = next(iter(rec['names']))
            if k in absorbed or k not in item_of:
                rec['row'] = k                            # no item of its own in the report now: named below
            else:
                rec['pins'] = [k]

    # Photos of two pins under one item: merged, or only a photo moved while the other pin still has its item?
    found = [(rec, set(rec['pins']), {k for r in reviewed if r is not rec for k in r['pins']},
              {k for r in reviewed if r is not rec and not r['pins'] for k in r['reads']}) for rec in reviewed]
    for rec, pins, elsewhere, perhaps in found:
        if len(pins) < 2:
            continue
        own = {absorbed.get(k, k) for k in rec['names']} & pins
        own = own if len(own) == 1 else pins - elsewhere
        rec['away'] = pins & (elsewhere | perhaps)
        if len(own) == 1 and pins - own <= elsewhere:
            rec['away'], rec['pins'] = pins - own, list(own)

    in_doc = {p for rec in reviewed for p in rec['pins']}
    for rec in reviewed:
        rec['like'] = set() if rec['pins'] or rec.get('row') else (rec['reads'] | (rec['held'] if rec.get('torn') else set())) - in_doc
    unsure = {k for rec in reviewed for k in rec['like']}
    print(f'{len(reviewed)} items recovered from {os.path.basename(path)}')
    print('compared with : ' + (f"the render of {base['at']} ({base['file']}); only what the reviewer changed is taken" if base
                                else 'nothing: there is no record of what that version printed, so all of its text is taken') + '\n')
    problems, open_points, pasted, merged = [], [], [], False

    def decide(text, **resolved_by):
        """A point the import cannot settle: printed, and on record until it is settled."""
        problems.append(text)
        open_points.append(dict(resolved_by, text=text))

    def text_of(rec):
        return f"{rec['title']!r}, {rec['description']!r}, {rec['corrective_action']!r}"

    since = ' since' if base else ''                  # without a record nobody knows what came first

    def some(keys):
        return ', '.join(label(k) + (f' (dropped here{since})' if k in dropped else '') for k in sorted(keys, key=lambda k: (len(str(k)), str(k))))

    def untouched(rec, k):
        """This item reads as row k was printed: nothing in it to bring over, whichever row it is."""
        row = rows[k][0]
        return (all(same(as_printed(f, row.get(f) or ''), rec[f] or '')
                    for f in ('title', 'description', 'corrective_action', 'editor_note', 'precedent_note'))
                and not rec['by_photos'] and not row.get('photos' if base else 'no record') and (base or not item_of.get(k, {}).get('photos'))
                and differ([flat(t) for line in row.get('head', []) for t in line if flat(t)], [flat(t) for t in rec['head']] if 'head' in row else []) == ([], []))

    shots = os.path.join(os.path.dirname(data_dir), 'review')
    stem = re.sub(r'[^A-Za-z0-9.]+', '-', os.path.splitext(os.path.basename(path))[0]).strip('-')
    unmoved = []
    for rec in reviewed:
        new = [h for h in rec['photo_matches'] if not h['uids']]
        if len(rec['pins']) == 1 and rec['pins'][0] in was:
            new += by_hand(rec['head_matches'], was[rec['pins'][0]], args)
        rec['quiet'] = not rec['pins'] and not rec.get('torn') and any(untouched(rec, k) for k in rec['like'] | {rec.get('row')} - {None})
        if rec['quiet'] and not new and not rec.get('away'):
            unmoved.append(rec['item_number'])     # one line for all of them, below
            continue
        flag = '  <-- CHECK' if (new or rec.get('away') or len(rec['pins']) != 1 and not rec['quiet']) else ''
        print(f"  item {rec['item_number']:>2} -> pins {rec['pins']}  "
              f"{len(rec['photo_matches'])} photo(s){flag}")
        if rec.get('chosen'):
            k, pins, how = rec['chosen']
            print(f"           its photo is on {' and '.join(label(x) for x in pins)}; taken as {label(k)} by {how}")
        for n, h in enumerate(new, 1):
            who = label(rec['pins'][0]) if len(rec['pins']) == 1 else 'no pin'
            name = f"{stem}-item{rec['item_number']}-{n}{os.path.splitext(h['media'])[1].lower() or '.bin'}"
            if not args.report_map:
                os.makedirs(shots, exist_ok=True)
                shutil.copyfile(h['path'], os.path.join(shots, name))
            pasted.append({'file': f'review/{name}', 'item': rec['title'], 'ref': who})
            decide(f"item {rec['item_number']} ({who}): the reviewer pasted a photo that is not in the pull. It will NOT be in "
                   f"the next version; it is saved as _pipeline/review/{name}. Paste it into the next version in Word",
                   photo=f'review/{name}')
        at, pins = f"item {rec['item_number']}", ', '.join(label(k) for k in rec['pins'])
        if len(rec['pins']) == 1 and rec.get('away'):
            for k in sorted(rec['away'], key=str):
                shown = [u for h in rec['photo_matches'] if h['pins'] == [k] for u in h['uids']]
                decide(f"{at} ({pins}): {len(shown)} photo(s) of {label(k)} now stand(s) under it ({', '.join(shown)}), and {label(k)} is still "
                       f"an item of its own. Do NOT merge the two: {label(k)} would leave the report. NOT moved: the photo stays with "
                       f"{label(k)}; move it by hand in the next version in Word")
        elif rec.get('away'):
            decide(f"{at}: holds photos of {pins}, and {some(rec['away'])} may still be an item of its own, so it cannot be told whether they were "
                   f"merged or a photo was moved. Do NOT merge them before you know. NOT imported: {text_of(rec)}")
        elif len(rec['pins']) > 1:
            merged = True
            own = {absorbed.get(k, k) for k in rec['names']} & set(rec['pins'])
            into = own.pop() if len(own) == 1 else min(rec['pins'], key=lambda k: (number_of[k], str(k)))
            blocks = ', '.join(json.dumps({'into': into, 'from': k}) for k in rec['pins'] if k != into)
            loose = [f"item {r['item_number']}" for r in reviewed if not r['pins'] and not r['like'] and not r.get('row')]
            decide(f"{at}: holds the photos of pins {pins}, the reviewer merged them"
                   + (f" (unless {' or '.join(loose)}, which matched nothing, is one of them reworded: then only a photo was moved)" if loose else '')
                   + f". NOT imported: {text_of(rec)}. To merge them here too, add "
                   f"to data/drafted_items.json \"merges\": [{blocks}]; the pin merged into the other then leaves the report by itself")
        elif rec['pins'] or rec['quiet']:
            pass
        elif rec.get('row') in absorbed:
            decide(f"{at}: {label(rec['row'])}, merged into {label(absorbed[rec['row']])} here{since}, was reworded in Word. NOT imported: {text_of(rec)}")
        elif rec.get('row') in number_of:
            decide(f"{at}: {label(rec['row'])} is not in the report any more. NOT imported: {text_of(rec)}")
        elif rec.get('row'):
            decide(f"{at}: {rec['row']}, a row a reviewer added in the review sheet, was reworded "
                   f"in Word. NOT imported; make the change in the review sheet and import that: {text_of(rec)}")
        elif rec.get('torn'):
            decide(f"{at}: its words are those of {some(rec['names'])} and its photo is one of {some(rec['held'])}, so photos or words changed "
                   f"places and it cannot be told which finding it is. NOT imported: {text_of(rec)}")
        elif rec['like']:
            decide(f"{at}: it reads like {some(rec['like'])}, but its title and description do not say for sure which finding it "
                   f"is. NOT imported: {text_of(rec)}; above it: {', '.join(rec['head'])!r}. Find out which item it is, "
                   "then give it the words with update_report.py --item")
        else:
            decide(f"{at}: no pin matched, "
                   f"possibly an item the reviewer wrote by hand. "
                   f"NOT imported: {text_of(rec)}")
    if unmoved:
        print(f"  item(s) {', '.join(str(n) for n in unmoved)}: no photo to match by, and they read exactly as that version printed them, so there is "
              "nothing to bring over")
    # rows that read alike: was one of them taken out, or copied?
    groups = []
    for rec in (r for r in reviewed if r['like'] and not r.get('torn')):
        there, alike = [rec], set(rec['like'])
        for g in [g for g in groups if g[1] & alike]:
            groups.remove(g)
            there, alike = g[0] + there, g[1] | alike
        groups.append((there, alike))
    for there, alike in groups:
        missing = len(alike) - len(there)
        if missing > 0 and (base or len(alike - out_already) > len(there)) or missing < 0 and all(r['quiet'] for r in there):
            had = f'that version had {len(alike)} item(s) that read like this' if base else (
                f'there is no record of that version; here {len(alike)} item(s) read like this, {len(alike & dropped)} of them dropped,')
            decide(f"{some(alike)}: {had} and the reviewed document has {len(there)}; "
                   + (('which one the reviewer took out cannot be told' if base else 'whether the reviewer took one out cannot be told')
                      + ', so nothing was dropped. Find out, then: update_report.py --drop <number>'
                      if missing > 0 else 'if one is a copy to add a finding, add it in the review sheet'),
                   **({'gone': [[str(k), str(number_of.get(k, k))] for k in alike], 'n': missing + len(alike & out_already)} if missing > 0 else {}))
    maybe = {k for rec in reviewed for h in rec['photo_matches'] for k in h['pins']} - in_doc - unsure
    gone = [k for k in drafts if k not in in_doc | out_already | maybe | unsure and k in item_of
            and not item_of[k].get('deleted_in_plangrid') and (not was or k in was)]
    later = [k for k in drafts if was and k not in was and k in item_of and k not in out_already]
    if later:
        print(f"\nnot in that version, so nothing was said about them: {', '.join(label(k) for k in later)}")
    if maybe - out_already:
        decide(f"{', '.join(label(k) for k in sorted(maybe - out_already, key=str))}: the photo is in the reviewed document, but the item "
               "it stands under went to another pin. NOT imported; the earlier wording is kept")
    for k in gone:
        decide(f"in the drafts but not matched in the reviewed document: {label(k)}. Its earlier wording is kept; if the reviewer "
               f"deleted it: update_report.py --drop {k}", gone=[[str(k), str(number_of[k])]])

    here = {k for rec in reviewed for k in rec['like'] | {rec.get('row')}}
    for k, a in rows_added.items():
        if k not in here and (not base or k in printed):
            decide(f"{k}, {a.get('title')!r}, a row added in the review sheet, was not matched in the reviewed document. It is still in "
                   'the report; if the reviewer deleted it, set Include? = N on it in the current review sheet and import that', row=k)

    # Photos the document was printed with and no longer holds were deleted by the
    # reviewer. They stay out: never restored by the next render.
    used = {}
    for rec in reviewed:
        for k in rec['held'] | set(rec['pins']):       # a photo moved to another item was not deleted
            used.setdefault(k, set()).update(u for h in rec['photo_matches'] for u in h['uids'])
    strange = {k for rec in reviewed for h in rec['photo_matches'] if not h['uids'] for k in rec['pins']}
    removed = {}
    for k, it in item_of.items():
        into = absorbed.get(k, k)
        if into not in in_doc or into in strange or (was and into not in was):
            continue
        had = set(was[into]['photos']) if was else {p['uid'] for p in it['photos']
                                                    if os.path.isfile(os.path.join(args.thumbs, p['uid'] + '.jpg'))}
        for p in it['photos']:
            if p['uid'] in had and p['uid'] not in used[into]:
                removed.setdefault(into, []).append(p['uid'])
    if removed and not any(used.values()):
        decide('not one photo of the report was found in the reviewed document, so the file lost its pictures on the way; '
               'no photo is taken as deleted')
        removed = {}
    for k in strange:
        if k in item_of and any(p['uid'] not in used[k] and (not was or p['uid'] in was.get(k, {}).get('photos', []))
                                for p in item_of[k]['photos']):
            decide(f'{label(k)}: a photo of the pull is gone and an unknown picture is there (a replaced or retouched one?); '
                   'the pull\'s photo stays in the report')

    # A merges block alone would bring back what the reviewer threw away while merging
    for rec in reviewed:
        lost = {k: removed[k] for k in rec['pins'] if removed.get(k)} if len(rec['pins']) > 1 else {}
        if lost:
            out = {k: {'removed_photos': list(dict.fromkeys([*(drafts.get(k, {}).get('removed_photos') or []), *us]))} for k, us in lost.items()}
            decide(f"item {rec['item_number']}: the reviewer deleted " + ' and '.join(f"photo(s) {', '.join(us)} of {label(k)}" for k, us in lost.items())
                   + f'. NOT taken out yet, and a merges block brings them along. To keep them out: {edits(out)}',
                   photos_out=[u for us in lost.values() for u in us])

    claimed = [r['pins'][0] for r in reviewed if len(r['pins']) == 1]
    split = {n for n in claimed if claimed.count(n) > 1}
    for n in sorted(split, key=str):
        decide(f'{label(n)} matches more than one item: the reviewer split or copied it' + (
            ', or that version is from before another pin was merged into it here' if n in absorbed.values() else '')
            + '. NOT imported; its earlier wording is kept. Its items there: ' + '; '.join(
                text_of(r) for r in reviewed if r['pins'] == [n]))

    # What else the reviewer changed. None of it has a place in the drafts, so each one is named.
    again = 'or make the change again in the next version in Word'
    if not base:
        decide('that version left no record of what it printed, so a change to a date, a drawing sheet, a photo caption, a visit title, '
               'the order of the items, page 1, the contents page, the header or the footer cannot be seen here: compare those by eye')
    elif base.get('around'):
        with zipfile.ZipFile(path) as z:
            now = around_items(z)
        for then, pics, have, shown, where, how in (
                (*base['around'][:2], *now[:2], 'page 1 or the contents page', 'copy it over in the next version in Word'),
                (*base['around'][2:], *now[2:], 'the header or footer', 'copy it over in the next version in Word, or for the footer '
                 'line update_report.py --set footer_text="..."')):
            less, more = differ(then, have)
            said = ([f"new {', '.join(map(repr, more))}"] if more else []) + ([f"gone {', '.join(map(repr, less))}"] if less else []) \
                + ([f'{shown} picture(s) where there were {pics}'] if shown != pics else [])
            if said:
                decide(f"{where} was changed: {'; '.join(said)}. NOT imported, so it is not in the next version: {how}")
    for rec in reviewed:
        if len(rec['pins']) != 1 or rec['pins'][0] in split or rec['pins'][0] not in was:
            continue
        pin = rec['pins'][0]
        old = was[pin]
        name_of = {flat(v): n for n, v in old.get('head', []) if n}
        lines = [flat(t) for row in old.get('head', []) for t in row if flat(t)]
        less, more = differ(lines, [flat(t) for t in rec['head']]) if 'head' in old else ([], [])
        if less or more:
            decide(f"{label(pin)}: above the description the reviewer changed "
                   + (', '.join(f"{name_of[t]} {t!r}" if t in name_of else repr(t) for t in less) or 'nothing that was there')
                   + (f" to {', '.join(map(repr, more))}" if less and more else f" and added {', '.join(map(repr, more))}" if more
                      else ' (taken out)')
                   + '. NOT imported: it comes from PlanGrid, or from data/notes_items.json in a notes report. Correct it there, ' + again)
        less, more = differ([c for c in map(caption, old.get('captions', [])) if c],
                            [c for c in map(caption, rec['by_photos']) if c]) if 'captions' in old else ([], [])
        came = [c for k in rec.get('away', ()) for c in map(caption, was.get(k, {}).get('captions', []))]
        more = [c for c in more if c not in came]
        left = sum(h['pins'] == [pin] for r in reviewed if pin in r.get('away', ()) for h in r['photo_matches'])
        if more or len(less) > len(removed.get(pin, [])) + left:
            decide(f"{label(pin)}: the text by the photos was changed: " + (f"new {', '.join(map(repr, more))}" if more else '')
                   + (', ' if more and less else '') + (f"gone {', '.join(map(repr, less))}" if less else '')
                   + '. NOT imported, a caption prints the photo\'s own time: give a sentence to the description, ' + again)
        seq = []
        for h in rec['photo_matches']:                # the same picture twice on one item: each copy counts once
            seq += [u for u in old['photos'] if u in h['uids'] and u not in seq][:1]
        if seq != [u for u in old['photos'] if u in seq]:
            decide(f"{label(pin)}: the reviewer put its photos in another order ({', '.join(seq)}). NOT imported: {again[3:]}")
    placed = [r['pins'][0] if len(r['pins']) == 1 else r.get('row') for r in reviewed]
    seq = [k for k in placed if k in printed and (k in in_doc or k in rows_added) and placed.count(k) == 1]
    if seq != [k for k in printed if k in seq]:
        decide(f"the reviewer put the items in another order: {', '.join(label(k) for k in seq)}. NOT imported: give the rows that "
               'Order in the review sheet and import it')
    visits = [flat(t) for t in (base or {}).get('visits', [])]
    less, more = differ(visits, [flat(t) for t, _ in others if flat(t)])
    for title, rest in others:
        if base and flat(title) in more or rest:
            decide(f"the heading {title!r} is no item as that version printed it (a changed visit title, or its \"Item Description\" line "
                   f"was retyped). NOT imported: {title!r}, {rest!r}")
    if less:
        decide(f"visit title(s) no longer there: {', '.join(map(repr, less))}. They come from visit_breaks or visit_sections in "
               'build/report.config.json (update_report.py --set) and come back in the next version')

    changed, notes, n_in = [], [], 0
    for rec in reviewed:
        if len(rec['pins']) != 1 or rec['pins'][0] in split:
            continue
        n_in += 1
        pin = rec['pins'][0]
        entry = drafts.get(pin)
        if entry is None:
            entry = drafts[pin] = {'number': number_of[pin], **({'uid': pin} if pin in uids else {})}
            doc['items'].append(entry)
        old, got, kept = was.get(pin), {}, []
        for f in ('title', 'description', 'corrective_action'):
            if not rec[f]:
                if not old or old.get(f):
                    decide(f"{label(pin)}: no {f.replace('_', ' ')} in the reviewed document; the earlier one is kept")
                continue
            v, now = clean(rec[f]), entry.get(f) or ''
            if v != rec[f]:
                notes.append(f'{label(pin)} {f}: dashes or spacing changed per the house rule: {rec[f]!r} -> {v!r}')
            if old and same(old.get(f) or '', v):
                if now and not same(as_printed(f, now), old.get(f) or ''):
                    kept.append(f)
                    notes.append(f'{label(pin)} {f}: the reviewer left it as that version had it, and it was reworded since; '
                                 f'the newer wording stays: {now!r}')
                    continue
            elif now and not same(now, v) and (not same(as_printed(f, now), old.get(f) or '') if old else
                                               entry.get('origin') in ('user_reviewed', 'reviewer_final')):
                decide(f"{label(pin)} {f}: the reviewer's wording replaces another approved one. Now: {v!r}. Before: {now!r}. "
                       f"If the earlier one is the newer: update_report.py {arg(pin)} --{f.replace('_', '-')} \"...\"",
                       key=str(pin), field=f, was=now)
            got[f] = v
        # as the draft is printed: a dash the build had cleaned there is nobody's change
        reworded = [f'{label(pin)} {f}' for f, v in got.items() if not same(as_printed(f, entry.get(f)), v)]
        changed += reworded
        if reworded and pin in dropped:
            decide(f"{label(pin)}: the reviewer reworded it, but it was dropped from the report here, so the new wording is saved and "
                   f"does not show. To bring it back: update_report.py --restore {pin}", dropped=[str(pin), str(number_of[pin])])
        if not kept or any(entry.get(f) != v for f, v in got.items()):
            # build_master.py must treat this as untouchable.
            entry.update({f: clean(entry.get(f)) for f in ('title', 'description', 'corrective_action') if f not in got})
            entry.update(got, origin='reviewer_final', confidence='reviewer approved')

        # The red box: internal, so it is not changed here, but a change is never dropped in silence
        had = old if old else {f: entry.get(f) or '' for f in ('editor_note', 'precedent_note')}
        for f, name in (('editor_note', "Editor's Note"), ('precedent_note', 'EPLUS precedent line')):
            if same(had.get(f) or '', rec[f]) or same(entry.get(f) or '', rec[f]):
                continue
            how = f'update_report.py {arg(pin)} --editor-note {quoted(rec[f])}' if f == 'editor_note' else edits({pin: {f: rec[f]}})
            decide(f"{label(pin)}: the {name} was {'changed' if rec[f] else 'removed'} in Word and comes back as it was in the "
                   f"next version. To keep the reviewer's change: {how}", key=str(pin), field=f, want=rec[f])
        if removed.get(pin):
            entry['removed_photos'] = list(dict.fromkeys([*(entry.get('removed_photos') or []), *removed[pin]]))
            print(f"\n{label(pin)}: {len(removed[pin])} photo(s) the reviewer deleted stay out of the report: {', '.join(removed[pin])}\n"
                  f"  to bring them back: {edits({pin: {'removed_photos': []}})}")

    for n in notes:
        print(f'note: {n}')
    if problems:
        print('\nNEEDS A DECISION:')
        for p in problems:
            print('  ' + p)

    if args.report_map:
        return

    if os.path.isfile(args.out):
        bak = f'{args.out}.{datetime.datetime.now():%Y%m%d_%H%M%S}.bak.json'
        shutil.copy2(args.out, bak)
        print(f'\nbackup: {bak}')
    with open(args.out, 'w', encoding='utf-8') as fh:
        json.dump(doc, fh, indent=2, ensure_ascii=False)
    # What this very file was, so the packager does not call its edits missing
    log = os.path.join(data_dir, 'reviewed_docx.json')
    try:
        with open(log, encoding='utf-8') as fh:
            record = json.load(fh)
    except (OSError, ValueError):
        record = {'imported': []}
    digest = md5(path)
    record['imported'] = [r for r in record['imported'] if r['md5'] != digest] + [{
        'md5': digest, 'file': os.path.basename(path), 'at': f'{datetime.datetime.now():%Y-%m-%d %H:%M}',
        'open': open_points, 'pasted': pasted}]
    with open(log, 'w', encoding='utf-8') as fh:
        json.dump(record, fh, indent=1, ensure_ascii=False)
    print(f"matched {n_in} of {len(doc['items'])} drafted item(s), saved in {args.out}; wording changed: {', '.join(changed) or 'none'}")
    if merged:
        print('An item that holds the photos of two or more pins was NOT imported: add its merges block (above) first, then give '
              'it the reviewer\'s words with update_report.py --item.')
    print('Check every item against the reviewed document before you deliver.')


if __name__ == '__main__':
    main()
