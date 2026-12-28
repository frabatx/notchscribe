"""Contract between the panel and the shared Swift code. Only synthetic input."""
import json
import os
import pathlib
import tempfile
import subprocess
import sys
import unittest


def run(markdown, command="transcript"):
    return subprocess.run([executable, command], input=markdown, capture_output=True, timeout=15)


class TranscriptTests(unittest.TestCase):
    def test_formats(self):
        for heading, newline in [("Transcript", "\n"), ("Trascrizione", "\r\n")]:
            with self.subTest(heading=heading):
                content = newline.join([
                    "# Sample", "", "## " + heading, "", "**Tu** [00:01 → 00:05]", ": Sì.",
                    "**Guest** [1:02:03 → 1:02:10]", ": Tomorrow.", "", "## Frames",
                    "**Other** [1:03:00]", ": This must stay out.",
                ])
                result = run(content.encode())
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stderr, b"")
                self.assertEqual(json.loads(result.stdout), [
                    {"speaker": "Tu", "time": 1, "text": "Sì."},
                    {"speaker": "Guest", "time": 3723, "text": "Tomorrow."},
                ])

    def test_board_persistence_and_stale_edits(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory) / "board"
            def send(action, **fields):
                data = json.dumps(dict(action=action, **fields)).encode()
                result = subprocess.run([executable, "board"], input=data, capture_output=True,
                                        env=dict(os.environ, NOTCHSCRIBE_TASKS=str(root)), timeout=15, check=True)
                return json.loads(result.stdout)
            self.assertEqual(send("list")["tasks"], [])
            self.assertFalse(root.exists())
            edit = dict(title="Review launch", description="Check progress", due="2026-02-29", priority="high",
                        status="To Do", labels=["atlas"], assignees=["Demo User"])
            self.assertIn("error", send("add", edit=edit))
            self.assertFalse(root.exists())
            edit["due"] = "2028-02-29"
            original = send("add", edit=edit)["tasks"][0]
            self.assertEqual(original["id"], "TASK-1")
            self.assertEqual(original["assignees"], edit["assignees"])
            self.assertEqual(send("list")["tasks"], [original])
            self.assertEqual(len(list((root / "backlog" / "tasks").glob("*.md"))), 1)
            edit.update(title="Revised plan", status="Waiting", assignees=["Reviewer"])
            waiting = send("save", original=original, edit=edit)["tasks"][0]
            self.assertEqual(waiting["title"], "Revised plan")
            edit["status"] = "Done"
            self.assertIn("error", send("save", original=original, edit=edit))
            done = send("save", original=waiting, edit=edit)["tasks"][0]
            self.assertEqual(done["status"], "Done")
            edit["status"] = "In Progress"
            self.assertEqual(send("save", original=done, edit=edit)["tasks"][0]["status"], "In Progress")
            self.assertIn("error", send("add", edit=dict(edit, title="Bad\nstatus: Done")))
            self.assertEqual(len(send("list")["tasks"]), 1)

    def test_empty_or_invalid(self):
        self.assertEqual(json.loads(run(b"# Plain note").stdout), [])
        for result in (run(b"\xff"), run(b"", "unknown"), run(b"x" * (8 * 1024 * 1024 + 1))):
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(result.stdout or result.stderr)


if __name__ == "__main__":
    executable = sys.argv.pop(1)
    unittest.main()
