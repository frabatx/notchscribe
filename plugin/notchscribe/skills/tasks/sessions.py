#!/usr/bin/env python3
"""What was done with Claude Code and with Codex in a period: a short card per session.

It serves the board cleanup (skill tasks): for each session the date, the folder, the title, what the user asked, the
commits made and the outcomes (Claude's end-of-turn recaps, Codex's final messages). Of a session lasting weeks only
what happened in the period asked counts. Times are in local time.

    python3 sessions.py                                   # last 14 days
    python3 sessions.py --from 2026-11-01 [--to 2026-11-15]
    python3 sessions.py --from "2026-11-01 19:05"         # from that moment on (the app's evening check)
    python3 sessions.py --project alfa                    # only the project's sessions (folders and keywords of the map)
    python3 sessions.py --search "budget,demo"            # only the passages naming at least one of these words

It reads the sessions from ~/.claude/projects (Claude Code, or $CLAUDE_CONFIG_DIR/projects), from the other Claude
Code accounts kept in ~/.claude-<name>/projects, and from ~/.codex/sessions (Codex, or $CODEX_HOME/sessions). The
project map and the recordings folder come from `notchscribe-engine settings --json`; --notes picks the notes folder
by hand. It leaves out the drafts of the notes written by the app (sessions born in the recordings folder), the tests
in /tmp, the sub-agents, the `codex exec` sessions and the duplicates (a forked session shows up only once). It only
reads. The Italian options of before (--dal, --al, --progetto, --cerca, --note) still work.
"""
import argparse
import datetime as dt
import json
import os
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True
from notchscribe_common import app_settings, map_file, read_projects, setting, folders, inside, values

HOME = Path.home()
CLAUDE = Path(os.environ.get("CLAUDE_CONFIG_DIR") or HOME / ".claude") / "projects"


def claude_roots():
    """Claude Code's sessions, also of the other accounts kept in ~/.claude-<name> (CLAUDE_CONFIG_DIR): label, folder."""
    roots, seen = [], set()
    for root in [CLAUDE] + sorted(HOME.glob(".claude-*/projects")):
        if root.is_dir() and root.resolve() not in seen:
            seen.add(root.resolve())
            suffix = root.parent.name.removeprefix(".claude").lstrip("-")
            roots.append((f"Claude {suffix}" if root != CLAUDE and suffix else "Claude", root))
    return roots
CODEX = Path(os.environ.get("CODEX_HOME") or HOME / ".codex") / "sessions"
COMMIT = re.compile(r"git commit[^\n]*?-m\s+(?:\"((?:[^\"\\]|\\.)*)\"|'([^']*)'|\"\$\(cat <<'?EOF'?\n(.*?)\n)", re.S)
NOISE = ("<", "[Request interrupted", "[Image", "Your response above was cut off",
         "This session is being continued from a previous conversation")


def short(text, size):
    text = re.sub(r"\s+", " ", text or "").strip()
    return text if len(text) <= size else text[: size - 1] + "…"


def local(stamp):
    """'2026-11-19T14:58:24.123Z' → '2026-11-19T15:58:24' in the Mac's time zone."""
    if not stamp:
        return ""
    try:
        moment = dt.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    except ValueError:
        return stamp[:19]
    if moment.tzinfo is None:
        return moment.isoformat()[:19]
    return moment.astimezone().replace(tzinfo=None).isoformat()[:19]


def commits_in(command):
    found = []
    for match in COMMIT.finditer(command or ""):
        message = next(group for group in match.groups() if group is not None).strip().split("\n")[0]
        if message and not message.startswith("$"):
            found.append(message)
    return found


def human_text(content):
    """The words the user typed, without tool results, reminders, attachments and resumed-session summaries."""
    if isinstance(content, str):
        parts = [content]
    else:
        parts = [b.get("text", "") for b in content or [] if isinstance(b, dict) and b.get("type") == "text"]
    text = re.sub(r"<system-reminder>.*?</system-reminder>", "", "\n".join(parts), flags=re.S).strip()
    text = re.sub(r"^Another Claude session sent a message:\s*<(cross-session-message|agent-message)[^>]*>\s*"
                  r"(\[Subagent hand-back\][^\n]*\n)?|</(cross-session-message|agent-message)>[\s\S]*$", "", text).strip()
    return "" if not text or text.startswith(NOISE) else text


def new_session(tool, path):
    # Every item is (local time, text), so a long session can be cut to the period
    return {"tool": tool, "file": str(path), "title": "", "cwd": "", "asked": [], "commits": [], "outcomes": []}


def claude_session(path, tool="Claude"):
    session = new_session(tool, path)
    last_text = None
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if '"custom-title"' in line:
                try:
                    session["title"] = json.loads(line).get("customTitle") or session["title"]
                except ValueError:
                    pass
                continue
            if '"type":"user"' not in line and '"type":"assistant"' not in line:
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if entry.get("isSidechain"):
                continue
            when = local(entry.get("timestamp"))
            message = entry.get("message") or {}
            if entry.get("type") == "user":
                origin = (entry.get("origin") or {}).get("kind")
                if origin not in (None, "human", "peer"):
                    continue
                text = human_text(message.get("content"))
                if text:
                    session["asked"].append((when, ("[from another session] " if origin == "peer" else "") + text))
                    session["cwd"] = session["cwd"] or entry.get("cwd", "")
                continue
            for block in message.get("content") or []:
                if not isinstance(block, dict):
                    continue
                if block.get("type") == "text" and block.get("text", "").strip():
                    last_text = (when, block["text"])
                elif block.get("type") == "tool_use":
                    data = block.get("input") or {}
                    if block.get("name") == "Bash":
                        session["commits"] += [(when, c) for c in commits_in(data.get("command", ""))]
                    elif block.get("name", "").endswith("wrap_up") and data.get("recap"):
                        session["outcomes"].append((when, data["recap"]))
    if not session["outcomes"] and last_text:
        session["outcomes"].append(last_text)
    return session


def codex_session(path):
    session = new_session("Codex", path)
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            payload = entry.get("payload") or {}
            kind, when = entry.get("type"), local(entry.get("timestamp"))
            if kind == "session_meta":
                session["cwd"] = payload.get("cwd", "")
                if payload.get("source") == "exec" or payload.get("originator") == "codex_exec":
                    session["tool"] = "Codex exec"
            elif kind == "event_msg" and payload.get("type") == "item_completed":
                item = payload.get("item") or {}
                if item.get("type") == "UserMessage":
                    text = "\n".join(c.get("text", "") for c in item.get("content") or [] if isinstance(c, dict)).strip()
                    if text and not text.startswith(("#",) + NOISE):
                        session["asked"].append((when, text))
            elif kind == "event_msg" and payload.get("type") == "user_message":
                text = (payload.get("message") or "").strip()
                if text and not text.startswith(NOISE):
                    session["asked"].append((when, text))
            elif kind == "event_msg" and payload.get("type") == "task_complete":
                if payload.get("last_agent_message"):
                    session["outcomes"].append((when, payload["last_agent_message"]))
            elif kind == "response_item" and payload.get("type") in ("custom_tool_call", "function_call"):
                text = str(payload.get("input") or payload.get("arguments") or "")
                session["commits"] += [(when, c) for c in commits_in(text)]
    return session


def project_filter(wanted, notes):
    """From the project map: the project's folders (code, vault) and its keywords and people, as a test. The map's
    fields are English; the Italian ones of the maps written before (codice, parole, persone, etichetta) are read too."""
    if not wanted:
        return None
    path = map_file(notes) if notes else None
    if not path or not path.is_file():
        print("The project map is missing: check `notchscribe-engine settings` or pass --notes FOLDER",
              file=sys.stderr)
        sys.exit(2)
    found = next((p for p in read_projects(path)
                  if wanted.casefold() in (p["name"].casefold(), p.get("tag", "").casefold())), None)
    if not found:
        print(f"Project not in the map: {wanted}", file=sys.stderr)
        sys.exit(1)
    roots = folders(found, "code", notes) + folders(found, "vault", notes)
    words = [found["name"]] + values(found, "keywords") + [re.sub(r"\s*\(.*\)$", "", p) for p in values(found, "people")]
    terms = [re.escape(w) for w in words if len(w) > 2]
    pattern = re.compile(r"\b(" + "|".join(terms) + r")\b", re.I) if terms else None

    def matches(session):
        if any(inside(Path(session["cwd"]), folder) for folder in roots):
            return True
        texts = [session["title"]] + [t for key in ("asked", "commits", "outcomes") for _, t in session[key]]
        return bool(pattern and pattern.search(" ".join(texts)))
    return matches


def recent_files(root, since, skip):
    if not root.exists():
        return []
    found = []
    for path in root.rglob("*.jsonl"):
        try:
            if not skip(path) and path.stat().st_mtime >= since.timestamp():
                found.append(path)
        except OSError:
            continue
    return found


def within(items, start, last):
    """The items of the period, each text once (the same message can arrive twice). `start` is a day
    ("2026-11-01") or a moment ("2026-11-01T19:05"): the local times compare as text."""
    kept, seen = [], set()
    for when, text in items:
        if when >= start and when[:10] <= last and text not in seen:
            seen.add(text)
            kept.append((when, text))
    return kept


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from", "--dal", dest="first",
                        help="YYYY-MM-DD, or \"YYYY-MM-DD HH:MM\" from that moment (by default 14 days ago)")
    parser.add_argument("--to", "--al", dest="last", help="YYYY-MM-DD (by default today)")
    parser.add_argument("--project", "--progetto", dest="project", help="tag or name of the project in the project map")
    parser.add_argument("--search", "--cerca", dest="search", help="words separated by commas: only the passages naming at least one")
    parser.add_argument("--json", action="store_true", help="the cards in JSON, complete")
    parser.add_argument("--notes", "--note", dest="notes", help="the notes folder (by default the one of the app's settings)")
    args = parser.parse_args()

    settings = app_settings()
    folder = args.notes or setting(settings, "notes", "note")
    notes = Path(os.path.expanduser(folder)) if folder else None
    recordings = setting(settings, "recordings", "registrazioni")
    skip_cwd = tuple(p for p in (os.path.expanduser(recordings) if recordings else None, "/private/tmp", "/tmp") if p)

    today = dt.date.today()
    first = args.first or (today - dt.timedelta(days=14)).isoformat()
    last = args.last or today.isoformat()
    found = re.fullmatch(r"(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}:\d{2}))?", first)
    if not found or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", last):
        parser.error(f"not a valid date: {first if not found else last}")
    # From a moment (the app's last check) or from the start of a day
    start = f"{found.group(1)}T{found.group(2)}" if found.group(2) else found.group(1)
    since = dt.datetime.fromisoformat(found.group(1)) - dt.timedelta(days=1)
    words = [w.strip().lower() for w in (args.search or "").split(",") if w.strip()]
    in_project = project_filter(args.project, notes)

    sessions = [claude_session(p, tool) for tool, root in claude_roots()
                for p in recent_files(root, since, lambda p: "subagents" in p.parts)]
    sessions += [codex_session(p) for p in recent_files(CODEX, since, lambda p: False)]

    seen = {}
    for session in sessions:
        if session["cwd"].startswith(skip_cwd) or session["tool"] == "Codex exec":
            continue
        for key in ("asked", "commits", "outcomes"):
            session[key] = within(session[key], start, last)
        if not session["asked"]:
            continue
        if in_project and not in_project(session):
            continue
        if words:
            hit = lambda text: any(word in text.lower() for word in words)
            if not (hit(session["title"]) or any(hit(t) for key in ("asked", "commits", "outcomes") for _, t in session[key])):
                continue
            session["hits"] = {key: [(w, t) for w, t in session[key] if hit(t)] for key in ("asked", "commits", "outcomes")}
        session["start"] = session["asked"][0][0]
        session["end"] = max(t for key in ("asked", "commits", "outcomes") for t, _ in session[key])
        # A forked session repeats its parent's messages: keep the one that went further
        key = session["asked"][0]
        size = sum(len(session[k]) for k in ("asked", "commits", "outcomes"))
        if key in seen and seen[key][0] >= size:
            continue
        seen[key] = (size, session)
    chosen = sorted((s for _, s in seen.values()), key=lambda s: s["start"])

    if args.json:
        print(json.dumps(chosen, ensure_ascii=False, indent=1))
        return 0
    print(f"Sessions from {first} to {last}: {len(chosen)}")
    for s in chosen:
        when = s["start"][:16].replace("T", " ")
        if s["end"][:10] != s["start"][:10]:
            when += f" → {s['end'][:10]}"
        folder = s["cwd"].replace(str(HOME) + "/", "~/")
        title = f" · «{s['title']}»" if s["title"] else ""
        print(f"\n{when} · {s['tool']} · {folder}{title}")
        asked = [text for _, text in s["asked"]]
        print(f"  asked: {short(asked[0], 300)}")
        if "hits" in s:
            for w, t in s["hits"]["asked"][:8]:
                print(f"    {w[5:16].replace('T', ' ')} asked: {short(t, 240)}")
            for w, t in s["hits"]["commits"][:10]:
                print(f"    {w[5:16].replace('T', ' ')} commit: {short(t, 160)}")
            for w, t in s["hits"]["outcomes"][:10]:
                print(f"    {w[5:16].replace('T', ' ')} outcome: {short(t, 300)}")
            continue
        for text in asked[1:4]:
            print(f"    then: {short(text, 140)}")
        if len(asked) > 4:
            print(f"    (and {len(asked) - 4} more messages)")
        if s["commits"]:
            print("  commit: " + " | ".join(short(c, 110) for _, c in s["commits"]))
        outcomes = s["outcomes"][-12:]
        if len(s["outcomes"]) > 12:
            print(f"  (the first {len(s['outcomes']) - 12} outcomes with --json)")
        for w, t in outcomes:
            print(f"  {w[5:16].replace('T', ' ')} outcome: {short(t, 300)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
