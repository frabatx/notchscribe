#!/usr/bin/env python3
"""Test of the project map (vault: "00 - Projects and people map.md", or "00 - Mappa progetti e persone.md" in the
vaults set up in Italian).

For each dated note in a project's folder, it guesses the project only from title, text and people (with the map's
keywords and names) and compares it with the folder. It prints the percentage, the wrong notes and what it guesses
for the notes of the meetings inbox. The map's fields are read in English (keywords, Teams meetings, people, vault…)
and in Italian (parole, riunioni Teams, persone, vault…). Usage: python3 scripts/check-project-map.py [NOTES FOLDER]
(without it, the notes folder set in the app: "vaultFolder" in ~/Library/Application Support/notchscribe/settings.json)
"""
import json, os, re, collections, sys


def notes_folder():
    """The notes folder: the one given, otherwise the app's."""
    if len(sys.argv) > 1:
        return os.path.expanduser(sys.argv[1])
    settings = os.path.expanduser("~/Library/Application Support/notchscribe/settings.json")
    try:
        with open(settings, encoding="utf-8") as file:
            folder = json.load(file).get("vaultFolder")
    except (OSError, ValueError):
        folder = None
    if not folder:
        sys.exit("Which notes folder? Pass it: python3 scripts/check-project-map.py <notes folder> "
                 f"(no \"vaultFolder\" in {settings})")
    return os.path.expanduser(folder)


V = notes_folder()
MAP_NAMES = ("00 - Projects and people map.md", "00 - Mappa progetti e persone.md")
# The Italian fields of the maps written before, as their English twin
ITALIAN = {"cliente": "client", "etichetta": "tag", "stato": "status", "parole": "keywords",
           "riunioni Teams": "Teams meetings", "persone": "people", "codice": "code"}
INBOXES = ("_Inbox riunioni", "Inbox riunioni", "Meetings inbox")
path = next((os.path.join(V, n) for n in MAP_NAMES if os.path.exists(os.path.join(V, n))), None)
if not path: sys.exit(f"no project map in {V} ({' or '.join(MAP_NAMES)})")
text = open(path).read()
projects = {}
for block in re.split(r"^## ", text, flags=re.M)[1:]:
    name, *lines = block.strip().split("\n")
    fields = {}
    for l in lines:
        m = re.match(r"- ([^:]+): ?(.*)", l)
        if m:
            key = ITALIAN.get(m.group(1).strip(), m.group(1).strip())
            fields[key] = [v.strip() for v in re.sub(r"\((?:to confirm|da confermare)\)", "", m.group(2)).split(",") if v.strip()]
    projects[name] = fields
def score(title, body):
    scores = {}
    for p, f in projects.items():
        s = 0
        for k in f.get("keywords", []):
            rx = re.compile(r"(?<!\w)" + re.escape(k) + r"(?!\w)", re.I)
            if rx.search(title): s += 3
            elif rx.search(body): s += 1
        for t in f.get("Teams meetings", []):
            if t.lower() in body.lower(): s += 5
        for person in f.get("people", []):
            if person in body: s += 2
        scores[p] = s
    best = max(scores, key=scores.get)
    return (best if scores[best] > 0 else "none"), scores
dated = re.compile(r"^(\d{4}-\d{2}-\d{2}) - (.*)\.md$")
truth_of = lambda rel: next((p for p, f in projects.items() for v in f.get("vault", []) if rel == v or rel.startswith(v + "/")), None)
ok = 0; tot = 0; wrong = []; per = collections.Counter(); perok = collections.Counter(); inbox = []
for root, dirs, files in os.walk(V):
    if "/." in root: continue
    rel = os.path.relpath(root, V)
    truth = truth_of(rel)
    for f in files:
        m = dated.match(f)
        if not m: continue
        body = open(os.path.join(root, f), errors="ignore").read()
        guess, _ = score(m.group(2), body)
        if any(name in rel for name in INBOXES): inbox.append((f, guess))
        if truth is None: continue
        tot += 1; per[truth] += 1
        if guess == truth: ok += 1; perok[truth] += 1
        else: wrong.append((truth, guess, f[:80]))
print(f"dated notes in the projects' folders: {tot}, right project: {ok} ({100*ok/max(tot,1):.0f}%)")
for p in per: print(f"  {p:38s} {perok[p]}/{per[p]}")
print("\nwrong (true → guessed):")
for t, g, f in wrong[:40]: print(f"  {t} → {g}: {f}")
print("\nMeetings inbox:")
for f, g in inbox: print(f"  {g}: {f}")
