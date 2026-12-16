#!/usr/bin/env python3
"""Everything that happened in a period, in a single text: the evidence for closing the board's tasks.

Three parts, from the most useful: the calls and the documents (call.py --text --documents), the work with Claude Code
and Codex (sessions.py: what was asked, the commits and the outcomes) and the commits of the project map's
repositories made outside those sessions. The notchscribe app's evening check of the board uses it; it also serves the
cleanup by hand (skill tasks) when you want everything together.

    python3 evidence.py --from 2026-12-01 [--to 2026-12-05] [--max 150000]
    python3 evidence.py --from "2026-12-01 19:05"        # from that moment on (the app: from its last check)

Each part has a cap, so that an assistant can read the text in one go. It only reads. The Italian options of before
(--dal, --al, --massimo, --note) still work. When the calls, the sessions or a repository's commits could not be read
the text is printed all the same, the reason goes to the error output and the exit code is 1.
"""
import argparse
import datetime as dt
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
from notchscribe_common import app_settings, map_file, read_projects, setting, folders

HERE = Path(__file__).resolve().parent
HOME = Path.home()


def script(name, *args):
    """What the script printed, and why it failed (None when it worked)."""
    try:
        done = subprocess.run([sys.executable, str(HERE / name), *args], capture_output=True, text=True, timeout=300)
    except (OSError, subprocess.SubprocessError) as error:
        return f"(can't read them: {error})", f"{name}: {error}"
    text = done.stdout.strip() or done.stderr.strip()
    if done.returncode != 0:
        last = (done.stderr.strip() or done.stdout.strip() or "no output").splitlines()[-1]
        return text, f"{name} ended with code {done.returncode}: {last}"
    return text, None


def cut(text, size):
    return text if len(text) <= size else text[:size].rsplit("\n", 1)[0] + "\n[… cut]"


def repositories(notes):
    """The git repositories of the map's code folders (`- code:`, `- codice:` in the Italian maps): the folder
    itself, or the repositories one level inside it."""
    found = []
    for project in read_projects(map_file(notes)):
        for path in folders(project, "code", notes):
            if not path.is_dir():
                continue
            inner = [path] if (path / ".git").exists() else [p for p in sorted(path.iterdir()) if (p / ".git").exists()]
            found += [(project["name"], repo) for repo in inner[:20]]
    return found


def moment(value):
    """'2026-12-08' or '2026-12-08 21:00' (also '2026-12-08T21:00'): (day, 'HH:MM' or None); None if neither."""
    found = re.fullmatch(r"(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}:\d{2}))?", value or "")
    return (found.group(1), found.group(2)) if found else None


def commits(notes, first, last):
    """The commits of the map's repositories in the period, and why some could not be read (a repository whose
    `git log` fails or takes too long: the evidence is incomplete, not "no commits")."""
    lines, problems = [], []
    for project, repo in repositories(notes):
        where = str(repo).replace(str(HOME), "~")
        try:
            done = subprocess.run(
                ["git", "-C", str(repo), "log", "--all", "--no-merges", f"--since={first}", f"--until={last} 23:59",
                 "--format=%ad %h %s", "--date=format:%Y-%m-%d %H:%M"], capture_output=True, text=True, timeout=20)
        except (OSError, subprocess.SubprocessError) as error:
            problems.append(f"git log in {where}: {error}")
            lines.append(f"\n{project} · {where}\n  (can't read the commits: {error})")
            continue
        if done.returncode != 0:
            reason = (done.stderr.strip() or done.stdout.strip() or "no output").splitlines()[-1]
            problems.append(f"git log in {where} ended with code {done.returncode}: {reason}")
            lines.append(f"\n{project} · {where}\n  (can't read the commits: {reason})")
            continue
        found = [line for line in done.stdout.splitlines() if line.strip()]
        if found:
            lines.append(f"\n{project} · {where}")
            lines += [f"  {line[:200]}" for line in found[:40]]
    return "\n".join(lines).strip() or "No commits.", problems


def main():
    parser = argparse.ArgumentParser(description="The evidence of a period for closing the board's tasks.")
    parser.add_argument("--from", "--dal", dest="first", required=True, help="YYYY-MM-DD, or \"YYYY-MM-DD HH:MM\"")
    parser.add_argument("--to", "--al", dest="last", default=dt.date.today().isoformat(), help="YYYY-MM-DD (by default today)")
    parser.add_argument("--max", "--massimo", dest="max", type=int, default=150_000, help="at most this many characters, in all")
    parser.add_argument("--notes", "--note", dest="notes", help="the notes folder (by default the one of the app's settings)")
    args = parser.parse_args()
    start = moment(args.first)
    if not start:
        parser.error(f"not a valid date: {args.first}")
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args.last):
        parser.error(f"not a valid date: {args.last}")
    # From the moment given (the app's last check), or from the start of the day
    first = f"{start[0]} {start[1]}" if start[1] else start[0]
    settings = {} if args.notes else app_settings()
    folder = args.notes or setting(settings, "notes", "note")
    notes = Path(folder).expanduser() if folder else None
    period = ["--from", first, "--to", args.last] + (["--notes", str(notes)] if args.notes else [])
    calls, calls_failed = script("call.py", *period, "--text", "--documents", "--length", "1500")
    sessions, sessions_failed = script("sessions.py", *period)
    code, code_failed = (commits(notes, f"{start[0]} {start[1] or '00:00'}", args.last) if notes and notes.is_dir()
                         else ("No commits (the notes folder is missing).", []))
    share = args.max // 10
    print(f"# Evidence from {first} to {args.last}\n")
    print("## Calls and documents\n\n" + cut(calls, share * 5) + "\n")
    print("## Work with Claude Code and Codex\n\n" + cut(sessions, share * 4) + "\n")
    print("## Commits in the projects' repositories\n\n" + cut(code, share) + "\n")
    # A part missing: the text above is still printed, but the evidence is incomplete and the exit code says so
    # (the app's evening check then tries the same days again later, instead of taking them as checked)
    failed = [problem for problem in (calls_failed, sessions_failed) if problem] + code_failed
    if failed:
        print("Incomplete evidence: " + "; ".join(failed), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
