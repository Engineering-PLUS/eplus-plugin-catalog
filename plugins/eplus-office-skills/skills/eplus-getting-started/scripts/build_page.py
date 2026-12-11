#!/usr/bin/env python3
"""
build_page.py -- build the "Getting started with Claude" page as one HTML file.

Fills assets/getting-started.html with assets/cheatsheet-content.json (what to
ask for, the / menu: EPLUS skills and Claude's own, background skills, what to
do when something goes wrong) and assets/connectors.json (every connector, who
built it, what each tool does, which tools write, the skills that use it), and
inlines the EPLUS logo and icon from the eplus-branding skill and the connector
icons from assets/connector-icons as data URIs, so the page is one self-contained file with
no external requests. The model never retypes the page: it runs this script.
When a skill is added to or removed from the catalog, update eplus_skills or
background_skills in cheatsheet-content.json.

Without --name or --cards it builds the shared page everyone sees, which is
what gets hosted. With them it builds one person's copy.

    python3 build_page.py --out getting-started.html
    python3 build_page.py --name "Victor" --out <outputs>/Claude-Guide-Victor.html \
        [--cards <outputs>/cheatsheet-cards.json]

--cards   JSON list of {"title", "what", "try"}, one per demo done, in order.
"""
import argparse
import base64
import datetime
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
ASSETS = os.path.join(SKILL, "assets")
LOGOS = os.path.join(os.path.dirname(SKILL), "eplus-branding", "assets", "logos")
ICONS = os.path.join(ASSETS, "connector-icons")


def data_uri(name, folder=LOGOS):
    path = os.path.join(folder, name)
    try:
        with open(path, "rb") as f:
            return "data:image/png;base64," + base64.b64encode(f.read()).decode("ascii")
    except OSError:
        hint = "is the eplus-branding skill installed beside this one?" if folder == LOGOS else "check the connector's icon in connectors.json"
        sys.exit(f"ERROR: image not found at {path}; {hint}")


def load(name):
    with open(os.path.join(ASSETS, name), encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="")
    ap.add_argument("--out", required=True)
    ap.add_argument("--cards", default=None)
    ap.add_argument("--date", default=None, help="shown date (default today)")
    args = ap.parse_args()

    cards = []
    if args.cards:
        # A wrong path must not quietly build a page without the user's cards.
        if not os.path.isfile(args.cards):
            sys.exit(f"ERROR: no cards file at {os.path.abspath(args.cards)}; run this from the outputs folder or leave --cards out")
        with open(args.cards, encoding="utf-8") as f:
            try:
                cards = json.load(f) or []
            except ValueError as e:
                sys.exit(f"ERROR: {args.cards} is not valid JSON: {e}")
    # The page's script stops at the first card it cannot read and leaves every
    # section after it empty, so check them here.
    if not isinstance(cards, list):
        sys.exit(f"ERROR: {args.cards} must hold a list of cards")
    for n, c in enumerate(cards, 1):
        if not isinstance(c, dict) or not all(isinstance(c.get(k), str) and c[k].strip() for k in ("title", "what")):
            sys.exit(f"ERROR: card {n} in {args.cards} needs \"title\" and \"what\" as text and \"try\" as a list of prompts: {c!r}")
        # One copy button per prompt: a "try" written as one string of prompts
        # joined with " / " (seen in the field, 2026-10-29) is split back apart.
        # A list is taken as it is: "Compare the AC / DC loads" is one prompt.
        tries = c.get("try") or []
        tries = tries.split(" / ") if isinstance(tries, str) else tries
        if not isinstance(tries, list) or not all(isinstance(t, str) for t in tries):
            sys.exit(f"ERROR: card {n} in {args.cards}: every entry of \"try\" must be text: {c['try']!r}")
        c["try"] = [t.strip().strip('"') for t in tries if t.strip()]
    content = load("cheatsheet-content.json")
    connectors = load("connectors.json")
    slash = [c["command"] for c in content.get("eplus_skills", []) + content["commands"]]
    dupes = sorted({s for s in slash if slash.count(s) > 1})
    if dupes:
        sys.exit(f"ERROR: listed more than once in the / menu: {dupes}")
    known = set(slash) | {b["skill"] for b in content.get("background_skills", [])}
    for c in connectors["connectors"]:
        if c["maker"] not in connectors["makers"]:
            sys.exit(f"ERROR: connector {c['name']!r} has unknown maker {c['maker']!r}")
        # writes: the tools that create, change, send or act; every other tool only reads.
        bad = [t for t in c.get("writes", []) if t not in c["tools"]]
        if bad:
            sys.exit(f"ERROR: {c['name']!r} lists writes that are not among its tools: {bad}")
        bad = [s for s in c.get("skills", []) if s not in known]
        if bad:
            sys.exit(f"ERROR: {c['name']!r} lists skills that are not in cheatsheet-content.json: {bad}")
        if c.get("icon"):
            c["icon"] = data_uri(c["icon"], ICONS)

    data = {
        "name": args.name.strip(),
        "date": args.date or datetime.date.today().strftime("%B %d, %Y").replace(" 0", " "),
        "cards": cards,
        "content": content,
        "connectors": connectors,
    }
    # "</" and "<!--" inside the data would end or swallow the <script> block;
    # JSON allows the escaped form of every "<".
    blob = json.dumps(data, ensure_ascii=False).replace("<", "\\u003c")

    with open(os.path.join(ASSETS, "getting-started.html"), encoding="utf-8") as f:
        page = f.read()
    fills = {
        "{{LOGO_WHITE}}": data_uri("EPlus-Logo-White.png"),
        "{{ICON}}": data_uri("EPlus-Icon.png"),
        "{{DATA}}": blob,
    }
    for k, v in fills.items():
        page = page.replace(k, v)
    left = [k for k in fills if k in page]
    if left:
        sys.exit(f"ERROR: placeholders left in the page: {left}")

    os.makedirs(os.path.dirname(os.path.abspath(args.out)) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(page)
    n_tools = sum(len(c["tools"]) for c in connectors["connectors"])
    print(f"page: {args.out}  ({len(connectors['connectors'])} connectors, {n_tools} tools, "
          f"{len(cards)} demo card(s), {len(slash)} / menu entries, {os.path.getsize(args.out) // 1024} KB)")


if __name__ == "__main__":
    main()
