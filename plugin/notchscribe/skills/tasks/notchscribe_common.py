"""Settings and the project map shared by the task scripts and the tool hook."""

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

HOME = Path.home()
# The project map: its English name, or the Italian one of the notes set up in Italian
MAP_NAMES = ("00 - Projects and people map.md", "00 - Mappa progetti e persone.md")
# The map's fields of the maps written in Italian, as their English twin
ITALIAN_FIELDS = {"cliente": "client", "etichetta": "tag", "stato": "status", "parole": "keywords",
                  "riunioni Teams": "Teams meetings", "persone": "people", "codice": "code"}
GUESS = re.compile(r"\((?:to confirm|da confermare)\)")


def engine():
    found = shutil.which("notchscribe-engine")
    places = [found] if found else []
    places += [HOME / ".local/bin/notchscribe-engine", Path("/Applications/Notchscribe.app/Contents/MacOS/notchscribe-engine"),
               HOME / "Applications/Notchscribe.app/Contents/MacOS/notchscribe-engine"]
    return next((Path(p) for p in places if p and os.access(p, os.X_OK)), None)


def engine_json(*commands, timeout=5):
    """What the engine prints as JSON for the first command it knows: the English one, then the Italian one of the
    engines before (they had `impostazioni` and `compiti`). None if it does not answer."""
    command = engine()
    if not command:
        return None
    for args in commands:
        try:
            return json.loads(subprocess.run([str(command), *args], capture_output=True, text=True,
                                             timeout=timeout).stdout)
        except (OSError, subprocess.SubprocessError, ValueError):
            continue
    return None


def setting(found, english, italian):
    """A value of `settings --json`: the English key, or the Italian one an older engine printed."""
    return found.get(english) or found.get(italian)


def app_settings(timeout=30):
    found = engine_json(["settings", "--json"], ["impostazioni", "--json"], timeout=timeout)
    return found if isinstance(found, dict) else {}


def map_file(folder):
    """The project map in the notes folder: the English name, or the Italian one if that is the one there."""
    return next((folder / name for name in MAP_NAMES if (folder / name).exists()), folder / MAP_NAMES[0])


def read_projects(path):
    """Read both map formats, dropping confirmation markers from field values."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except FileNotFoundError:
        return []
    found, current = [], None
    for line in lines:
        if line.startswith("## "):
            current = {"name": line[3:].strip()}
            found.append(current)
        elif current is not None and re.match(r"^- [\w ]+:", line.strip()):
            key, value = line.strip()[2:].split(":", 1)
            key = ITALIAN_FIELDS.get(key.strip(), key.strip())
            if key != "name":
                current[key] = GUESS.sub("", value).strip()
    return found


def values(project, key):
    return [value.strip() for value in project.get(key, "").split(",") if value.strip()]


def folders(project, key, notes):
    return [notes / os.path.expanduser(value) for value in values(project, key)]


def inside(path, folder):
    try:
        path.relative_to(folder)
        return True
    except ValueError:
        return False
