#!/usr/bin/env python3
"""The notes of the calls in a period, for the board cleanup (skill tasks).

For each call: date and time, title, participants, note and transcript; with --text also Summary, Conclusions and
Action items, that is where you see whether something was done or cleared up. The calls are recognised by the
properties notchscribe writes (participants, minutes, meeting; partecipanti, minuti, riunione in the notes written
before in Italian); the documents with only a date are added with --documents.

    python3 call.py --from 2026-11-10                                 # list of the calls since 10/11
    python3 call.py --from "2026-11-10 19:05"                         # since that moment (the app's evening check)
    python3 call.py --from 2026-11-10 --project alfa --search "budget,demo" --text
    python3 call.py --from 2026-11-10 --person "Elio Rossi"

The notes folder is the one `notchscribe-engine settings --json` gives (key "notes"); --notes picks it by hand.
--project takes the project map's tag (alfa) or the name (Project Alfa). Better the list first, then --text only
with --search or on one day: the text of two weeks of calls is long. It only reads. The Italian options of before
(--dal, --al, --progetto, --persona, --cerca, --testo, --lunghezza, --documenti, --note) still work.
"""
import argparse
import datetime as dt
import os
import re
import sys
import unicodedata
from pathlib import Path
from urllib.parse import unquote

sys.dont_write_bytecode = True
from notchscribe_common import app_settings, map_file, read_projects, setting

# The sections that tell what was decided and what is left, in English and in Italian ("Action item" covers both)
SECTIONS = ("Summary", "Conclusions", "Decisions", "Action item", "Action Item", "Next steps",
            "Riassunto", "Conclusioni", "Decisioni", "Prossimi passi")
# The word after a note's name in its transcript's name: "Weekly sync (transcript).md", "(trascrizione)" in Italian
TRANSCRIPT_WORDS = ("(transcript)", "(trascrizione)")


def field(fields, key, italian):
    """A property of the note: its English name, or the Italian one of the notes written before."""
    value = fields.get(key)
    return value if value not in (None, "", []) else fields.get(italian)


def plain(text):
    return unicodedata.normalize("NFC", text or "").casefold()


def project_names(wanted, map_file):
    """The names a project goes by in the notes: its map name, from the tag or the name itself."""
    if not wanted:
        return set()
    names = {plain(wanted)}
    for project in read_projects(map_file):
        if plain(project.get("tag")) == plain(wanted):
            names.add(plain(project["name"]))
    return names


def listed(value):
    """A YAML list as notchscribe or a person writes it: block items, or inline "[A, B]"."""
    if isinstance(value, list):
        return value
    value = (value or "").strip()
    if value.startswith("[") and value.endswith("]"):
        return [v.strip().strip("\"'") for v in value[1:-1].split(",") if v.strip()]
    return [value] if value else []


def front_matter(text):
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 4)
    if end < 0:
        return {}, text
    fields, key = {}, None
    for line in text[4:end].splitlines():
        if re.match(r"^[\w-]+:", line):
            key, value = line.split(":", 1)
            fields[key] = value.strip().strip('"') or []
        elif key and line.strip().startswith("- ") and isinstance(fields.get(key), list):
            fields[key].append(line.strip()[2:].strip().strip('"'))
    return fields, text[end + 4:]


def link_target(value):
    """Where a link points, as written: Obsidian's [[Name]], a Markdown [text](path/Name.md), or the plain relative
    path the notes in a Markdown folder have in their properties ("../00_Transcriptions/Name (transcript).md")."""
    value = str(value or "").strip()
    found = re.match(r"\[\[([^\]|#]+)", value) or re.search(r"\]\(<?(.+?\.md)>?\)", value)
    if found:
        return unquote(found.group(1))
    value = value.strip("<>")
    return unquote(value) if value.lower().endswith(".md") and "](" not in value and "://" not in value else None


def linked_name(value):
    """The file name a link points to (see link_target), without ".md"."""
    target = link_target(value)
    if not target:
        return None
    name = Path(target).name
    return unicodedata.normalize("NFC", name[:-3] if name.endswith(".md") else name)


def linked_file(value, note):
    """The file a relative path in `note`'s properties points to, when it is there."""
    target = link_target(value)
    if not target or not target.lower().endswith(".md"):
        return None
    path = (note.parent / target).resolve()
    return path if path.is_file() else None


def moment(value):
    """'2026-12-08' or '2026-12-08 21:00' (also '2026-12-08T21:00'): (day, 'HH:MM' or None); None if neither."""
    found = re.fullmatch(r"(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}:\d{2}))?", value or "")
    return (found.group(1), found.group(2)) if found else None


def after_start(when, path, day, time, cutoff):
    """Whether a note of the first day counts from the moment `day time`: the call's own time is from then on, or
    the note was written or changed since (a note approved after the last check still counts). Later days always."""
    if not time or when[:10] != day:
        return True
    if len(when) >= 16 and when[11:16] >= time:
        return True
    try:
        return path.stat().st_mtime >= cutoff
    except OSError:
        return False


def cut(text, size):
    """At most `size` characters, ending at a line or a sentence, never in the middle of a word."""
    if len(text) <= size:
        return text
    piece = text[:size]
    end = max(piece.rfind("\n"), piece.rfind(". "), piece.rfind("; "))
    return (piece[: end + 1] if end > size // 2 else piece.rsplit(" ", 1)[0]).rstrip() + " …"


def sections(body, size):
    """The sections that tell what was decided and what is left."""
    found, current, lines = [], None, []
    for line in body.splitlines() + ["## end"]:
        if line.startswith("## "):
            if current and lines:
                text = cut("\n".join(lines).strip(), size)
                found.append(f"  [{current}]\n" + "\n".join("    " + l for l in text.splitlines() if l.strip()))
            title = line[3:].strip()
            current = title if any(title.startswith(s) for s in SECTIONS) else None
            lines = []
        elif current:
            lines.append(line)
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from", "--dal", dest="first",
                        help="YYYY-MM-DD, or \"YYYY-MM-DD HH:MM\" from that moment (by default 14 days ago)")
    parser.add_argument("--to", "--al", dest="last", help="YYYY-MM-DD (by default today)")
    parser.add_argument("--project", "--progetto", dest="project", help="tag in the map (alfa) or name of the project")
    parser.add_argument("--person", "--persona", dest="person", help="only the calls with this person among the participants")
    parser.add_argument("--search", "--cerca", dest="search", help="words separated by commas: only the notes naming at least one")
    parser.add_argument("--text", "--testo", dest="text", action="store_true", help="also Summary, Conclusions and Action items")
    parser.add_argument("--length", "--lunghezza", dest="length", type=int, default=2500,
                        help="at most this many characters per section with --text")
    parser.add_argument("--documents", "--documenti", dest="documents", action="store_true",
                        help="also the documents (notes with a date but no call)")
    parser.add_argument("--notes", "--note", dest="notes", help="the notes folder (by default the one of the app's settings)")
    args = parser.parse_args()

    folder = args.notes or setting(app_settings(), "notes", "note")
    vault = Path(os.path.expanduser(folder)) if folder else None
    if not vault or not vault.is_dir():
        print("Can't find the notes folder: check `notchscribe-engine settings` or pass --notes FOLDER",
              file=sys.stderr)
        return 2

    today = dt.date.today()
    start = moment(args.first or (today - dt.timedelta(days=14)).isoformat())
    last = args.last or today.isoformat()
    if not start or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", last):
        print(f"Not a valid date: {args.first if not start else last} (YYYY-MM-DD, or \"YYYY-MM-DD HH:MM\" for --from)",
              file=sys.stderr)
        return 2
    first, first_time = start
    cutoff = dt.datetime.fromisoformat(f"{first} {first_time}").timestamp() if first_time else 0
    names = project_names(args.project, map_file(vault))
    person = plain(args.person)
    words = [plain(w.strip()) for w in (args.search or "").split(",") if w.strip()]

    notes, transcripts = [], {}
    for path in vault.rglob("*.md"):
        if "/." in str(path):
            continue
        if any(word in path.name for word in TRANSCRIPT_WORDS):
            if path.name.endswith(tuple(f"{word}.md" for word in TRANSCRIPT_WORDS)):
                transcripts.setdefault(unicodedata.normalize("NFC", path.stem), path)
        elif re.match(r"\d{4}-\d{2}-\d{2}", path.name) and first <= path.name[:10] <= last:
            notes.append(path)

    calls, seen = [], {}
    for path in notes:
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        fields, body = front_matter(text)
        is_call = any(k in fields for k in ("participants", "minutes", "meeting", "partecipanti", "minuti", "riunione"))
        if not is_call and not (args.documents and ("date" in fields or "data" in fields)):
            continue
        project = field(fields, "project", "progetto") or ""
        if names and plain(str(project)) not in names:
            continue
        people = listed(field(fields, "participants", "partecipanti"))
        if person and not any(person in plain(p) or plain(p) in person for p in people):
            continue
        if words and not any(w in plain(text) for w in words):
            continue
        when = str(field(fields, "date", "data") or path.name[:10]).replace("T", " ")
        if not after_start(when, path, first, first_time, cutoff):
            continue
        key = (when, unicodedata.normalize("NFC", path.stem))
        if key in seen:  # the same note copied in two folders
            seen[key][5].append(path)
            continue
        linked = field(fields, "transcript", "trascrizione")
        link = linked_name(linked)
        transcript = linked_file(linked, path) or (transcripts.get(link) if link else None)
        seen[key] = (when, path, project, people, body, [], transcript, is_call)
        calls.append(seen[key])

    calls.sort(key=lambda c: c[0])
    kind = "Calls and documents" if args.documents else "Calls"
    print(f"{kind} from {first}{' ' + first_time if first_time else ''} to {last}: {len(calls)}")
    for when, path, project, people, body, copies, transcript, is_call in calls:
        title = path.stem[13:] if len(path.stem) > 13 else path.stem  # without "YYYY-MM-DD - "
        label = "" if is_call else " (document)"
        print(f"\n{when} · {title}{label} · {project or '-'}")
        if people:
            print(f"  with: {', '.join(people)}")
        print(f"  note: {path}")
        for copy in copies:
            print(f"  copy: {copy}")
        if transcript:
            print(f"  transcript: {transcript}")
        if args.text:
            for block in sections(body, args.length):
                print(block)
    return 0


if __name__ == "__main__":
    sys.exit(main())
