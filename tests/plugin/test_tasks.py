import json
import shlex
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2] / "plugin" / "notchscribe"
TASKS = ROOT / "skills" / "tasks"
sys.dont_write_bytecode = True
sys.path.insert(0, str(TASKS))
sys.path.insert(0, str(ROOT / "hooks"))

import call
import evidence
import notchscribe_common as common
import sessions
import tasks


class ProjectTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.notes = Path(temp.name)
        self.repo = self.notes / "sample"
        (self.repo / ".git").mkdir(parents=True)
        self.italian = self.notes / common.MAP_NAMES[1]
        self.italian.write_text("## Demo\n- etichetta: test\n- codice: sample (da confermare)\n"
                                "- vault: Notes\n- parole: Example\n", encoding="utf-8")

    def session(self, cwd, title=""):
        return dict(cwd=str(cwd), title=title, asked=[], commits=[], outcomes=[])

    def test_map_is_shared_by_the_hook_and_all_three_scripts(self):
        self.assertEqual(call.project_names("test", common.map_file(self.notes)), {"test", "demo"})
        self.assertEqual(evidence.repositories(self.notes), [("Demo", self.repo)])
        project = tasks.project_of([self.repo / "file"], tasks.projects(self.notes))
        self.assertEqual(project["tag"], "test")
        matches = sessions.project_filter("test", self.notes)
        self.assertTrue(matches(self.session(self.repo / "src")))
        self.assertTrue(matches(self.session(self.notes / "Notes")))
        self.assertTrue(matches(self.session(self.notes, "An example")))
        self.assertFalse(matches(self.session(self.notes / "sample-old")))

    def test_english_map_takes_precedence_and_short_names_do_not_match_every_session(self):
        (self.notes / common.MAP_NAMES[0]).write_text("## AB\n- tag: ab\n- code: sample (to confirm)\n")
        self.assertEqual(evidence.repositories(self.notes), [("AB", self.repo)])
        matches = sessions.project_filter("ab", self.notes)
        self.assertTrue(matches(self.session(self.repo)))
        self.assertFalse(matches(self.session(self.notes, "unrelated text")))

    def test_missing_map_is_optional(self):
        self.italian.unlink()
        self.assertEqual(evidence.repositories(self.notes), [])
        self.assertEqual(tasks.projects(self.notes), [])
        self.assertEqual(call.project_names("test", common.map_file(self.notes)), {"test"})

    def test_older_engine_settings(self):
        with patch.object(common, "engine", return_value="demo"), patch.object(common.subprocess, "run") as run:
            run.side_effect = [subprocess.CompletedProcess([], 1, "unknown"),
                               subprocess.CompletedProcess([], 0, '{"note":"demo"}')]
            self.assertEqual(common.setting(common.app_settings(), "notes", "note"), "demo")
            self.assertEqual(run.call_args.args[0], ["demo", "impostazioni", "--json"])

    def test_scripts_work_from_an_unrelated_folder(self):
        for file in ("call.py", "evidence.py", "sessions.py"):
            subprocess.run([sys.executable, TASKS / file, "--help"], cwd=self.notes, capture_output=True, check=True)

    def test_registered_hook_runs_from_an_unrelated_folder(self):
        manifest = json.loads((ROOT / "hooks" / "hooks.json").read_text(encoding="utf-8"))
        hook = manifest["hooks"]["PostToolUse"][0]["hooks"][0]
        command = shlex.split(hook["command"].replace("${CLAUDE_PLUGIN_ROOT}", str(ROOT)))
        self.assertEqual(command, ["python3", str(Path(tasks.__file__))])
        subprocess.run([sys.executable, command[1]], cwd=self.notes, input=b"{}", check=True)
