#!/usr/bin/env python3
"""Hook after every tool (Claude Code and Codex): the board's tasks when a piece of work is done.

The rule "when a piece of work is done, offer to close the task" is in the skill tasks, which a working session almost
never opens: the tasks done stayed open. This hook brings it into the session by itself:

- the first time the session writes a file in a project of the map (its code or vault folders) or makes a commit or a
  merge in its code, it gives the assistant the user's open tasks for that project and the rule;
- at the following commits and merges, a short reminder (the whole list again after 3 hours).

It closes nothing: the assistant offers, the user says yes. It reads the app's settings (`notchscribe-engine settings
--json`), the project map and the board; it writes only its own state, per session.

Claude Code sends Bash (tool_input.command), Write, Edit, MultiEdit (file_path) and NotebookEdit (notebook_path);
Codex sends Bash and apply_patch (tool_input.command with the patch, the paths relative to the session's folder).
"""
import json
import os
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "skills" / "tasks"))
from notchscribe_common import app_settings, engine_json, folders, inside, map_file, read_projects, setting

HOME = Path.home()
STATE = HOME / "Library" / "Application Support" / "notchscribe" / "hook-compiti"
OPEN_COLUMNS = "To Do,In Progress"
AGAIN_AFTER = 3 * 3600
SETTINGS_FOR = 600
MAX_TASKS = 60
GIT_SAVE = re.compile(r"\bgit\b((?:\s+-C\s+(?:\"[^\"]+\"|'[^']+'|\S+))?)\s+(commit|merge)\b(?!-)")
FAILED = ("nothing to commit", "nothing added to commit", "fatal:", "error:", "CONFLICT", "Aborting",
          "Already up to date", "Already up-to-date")
PATCHED = re.compile(r"^\*\*\* (?:Add|Update|Delete) File: (.+)$", re.M)


def settings():
    """The app's settings (name, notes folder, board), kept 10 minutes: the hook runs after every tool."""
    cache = STATE / "impostazioni.json"
    try:
        if time.time() - cache.stat().st_mtime < SETTINGS_FOR:
            return json.loads(cache.read_text())
    except (OSError, json.JSONDecodeError):
        pass
    found = app_settings(timeout=5)
    if not found:
        return None
    STATE.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps(found))
    return found


def projects(notes):
    """The projects of the map: name, tag, folders (code and notes) and the name a folder of theirs may have (the
    project's own name only: a keyword like "reports" names many folders that are not the project's). The fields are
    English (tag, vault, code); the Italian ones of the maps written before are read as their twin."""
    found = read_projects(map_file(notes))
    for project in found:
        project["code_folders"] = folders(project, "code", notes)
        project["folders"] = project["code_folders"] + folders(project, "vault", notes)
        name = project["name"].strip()
        project["names"] = [name.casefold()] if len(name) >= 5 and " " not in name else []
    return [p for p in found if p.get("tag")]


def project_of(paths, all_projects):
    """The project whose folders (the map's code and vault folders) hold one of the paths. Failing that, only a
    folder named exactly as the project (never one of its keywords), among the folders around the map's code (up to
    two levels above it): "~/coding/work/atlas/app.py" is the project Atlas when another project's code is in
    "~/coding/work/beta". The file's own name never counts, nor a word inside a longer name, nor a keyword: a file
    "~/coding/personal/draw/atlas.svg", a folder "atlas-drawings" or, for Atlas with the keyword "reports", a folder
    "~/coding/personal/reports" is not that project's work."""
    for path in paths:
        for project in all_projects:
            if any(inside(path, folder) for folder in project["folders"]):
                return project
    code = [folder for project in all_projects for folder in project["code_folders"]]
    roots = {folder.parent for folder in code} | {folder.parent.parent for folder in code}
    roots = sorted(roots - {HOME, HOME.parent, Path("/")}, key=lambda r: len(r.parts), reverse=True)
    for path in paths:
        root = next((r for r in roots if inside(path, r)), None)
        if not root:
            continue
        # The folders only: a commit gives its repository's folder, a file its own name last
        relative = path.relative_to(root)
        folders = relative.parts if path.is_dir() else relative.parent.parts
        names = {part.casefold() for part in folders}
        for project in all_projects:
            if names & set(project["names"]):
                return project
    return None


def repo_paths(folder):
    """The repository's folder and, for a worktree kept elsewhere, the main repository's."""
    paths = [folder]
    for args in (["rev-parse", "--show-toplevel"], ["rev-parse", "--path-format=absolute", "--git-common-dir"]):
        try:
            out = subprocess.run(["git", "-C", str(folder), *args], capture_output=True, text=True, timeout=3).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            continue
        if out:
            path = Path(out)
            paths.append(path.parent if path.name == ".git" else path)
    return paths


def git_folder(command, cwd):
    """Where the commit or merge ran: `git -C …`, a `cd …` before it, or the session's folder."""
    match = GIT_SAVE.search(command)
    folder = Path(cwd)
    before = command[:match.start()] if match else command
    for cd in re.finditer(r"(?:^|&&|;|\n)\s*cd\s+(\"[^\"]+\"|'[^']+'|[^\s;&]+)", before):
        target = shlex.split(cd.group(1))[0] if cd.group(1)[0] in "\"'" else cd.group(1)
        folder = folder / os.path.expanduser(target)
    if match and match.group(1).strip():
        target = shlex.split(match.group(1).strip()[2:].strip())[0]
        folder = folder / os.path.expanduser(target)
    return folder.resolve()


def open_tasks(tag):
    """The user's tasks of the project still To Do or In Progress, the most recent first."""
    tasks = engine_json(["tasks", "--json", "--mine", "--project", tag, "--status", OPEN_COLUMNS],
                        ["compiti", "--json", "--miei", "--progetto", tag, "--stato", "Da fare,In corso"], timeout=8)
    if not isinstance(tasks, list):
        return []
    return sorted(tasks, key=lambda t: t.get("created", ""), reverse=True)


def rule(name):
    return (f"When in this session you finish a piece of work (commit or merge, document delivered, message sent, "
            f"analysis closed) and one or two of these tasks turn out CLEARLY completed by that work, end the answer "
            f"with one line per task, in the user's language: \"✅ Shall I close TASK-n “title”? Reason: …\". Close "
            f"only after {name}'s yes, with `notchscribe-engine tasks --done TASK-n --reason \"…\"`. If nothing "
            f"clearly matches say nothing (no \"no task to close\" lines); if {name} says no, don't offer it again. "
            f"Mentioned doesn't mean done. No need to open the skill tasks.")


def touched(event):
    """What the tool did: (paths, saved) — the files written, or the repository of a commit or merge (saved)."""
    tool, data = event.get("tool_name", ""), event.get("tool_input") or {}
    cwd = Path(event.get("cwd") or HOME)
    if tool == "Bash":
        command = data.get("command", "")
        command = " ".join(command) if isinstance(command, list) else str(command)
        if not GIT_SAVE.search(command) or "--abort" in command or "--dry-run" in command:
            return [], False
        response = event.get("tool_response") or {}
        output = f"{response.get('stdout', '')}\n{response.get('stderr', '')}" if isinstance(response, dict) else str(response)
        if any(word in output for word in FAILED):
            return [], False
        return repo_paths(git_folder(command, cwd)), True
    if tool == "apply_patch":
        return [(cwd / os.path.expanduser(p.strip())).resolve() for p in PATCHED.findall(str(data.get("command", "")))], False
    file = data.get("file_path") or data.get("notebook_path")
    return ([Path(file).resolve()] if file else []), False


def main():
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return
    # For trying the hook in an assistant: one line per event it received
    if os.environ.get("NOTCHSCRIBE_HOOK_LOG"):
        with open(os.environ["NOTCHSCRIBE_HOOK_LOG"], "a") as log:
            log.write(f"{event.get('tool_name')} {os.environ.get('PLUGIN_ROOT') or os.environ.get('CLAUDE_PLUGIN_ROOT')}\n")
    paths, saved = touched(event)
    if not paths:
        return
    found = settings()
    notes_folder = setting(found, "notes", "note") if found else None
    if not notes_folder:
        return
    notes, board = Path(notes_folder), Path(setting(found, "tasks", "compiti") or HOME / "Compiti")
    # Not work on a project: the board itself, the assistants' own files, scratch space, the recordings
    skip = [board, HOME / ".claude", HOME / ".codex", Path("/tmp"), Path("/private"), Path("/var")]
    recordings = setting(found, "recordings", "registrazioni")
    if recordings:
        skip.append(Path(recordings))
    paths = [p for p in paths if not any(inside(p, s) for s in skip)]
    project = project_of(paths, projects(notes)) if paths else None
    if not project:
        return
    tag, name, person = project["tag"], project["name"], (setting(found, "name", "nome") or "the user").split(" ")[0]
    STATE.mkdir(parents=True, exist_ok=True)
    state_file = STATE / f"{re.sub(r'[^A-Za-z0-9_-]', '', str(event.get('session_id', 'senza-sessione')))}.json"
    try:
        state = json.loads(state_file.read_text())
    except (OSError, json.JSONDecodeError):
        state = {}
    if time.time() - state.get(tag, 0) < AGAIN_AFTER:
        if not saved:
            return
        text = (f"Task board: you just saved work (commit or merge) in the project “{name}” ({tag}). If it CLEARLY "
                f"completes one of the open tasks listed before in this session (if you no longer have them: "
                f"`notchscribe-engine tasks --mine --project {tag} --status \"{OPEN_COLUMNS}\"`), offer to close it "
                f"with the line \"✅ Shall I close TASK-n “title”? Reason: …\" at the bottom of the answer, in the "
                f"user's language, and close only after the yes. Otherwise say nothing.")
    else:
        tasks = open_tasks(tag)
        if not tasks:
            return
        lines = [f"- {t['id']} · {t['title']} (since {t.get('created', '?')[:10]})" for t in tasks[:MAX_TASKS]]
        more = f"\n(and {len(tasks) - MAX_TASKS} more, older)" if len(tasks) > MAX_TASKS else ""
        text = (f"Task board (notchscribe app): you are working in the project “{name}” ({tag}). Open tasks of "
                f"{person} for this project, the most recent first:\n" + "\n".join(lines) + more + "\n\n" + rule(person))
        state[tag] = time.time()
        state_file.write_text(json.dumps(state))
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": text}},
                     ensure_ascii=False))


if __name__ == "__main__":
    main()
