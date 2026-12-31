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

    @unittest.skipUnless(sys.platform == "darwin" and os.environ.get("NOTCHSCRIBE_CORE_ONLY") != "1", "Mac settings bridge")
    def test_original_mac_settings_stay_separate(self):
        with tempfile.TemporaryDirectory() as directory:
            home = pathlib.Path(directory).resolve()
            original = home / "Library/Application Support/notchscribe/settings.json"
            original.parent.mkdir(parents=True)
            folder = str(home / "Earlier calls")
            legacy = dict(recorderName="Earlier", recordingsFolder=folder, vaultFolder=str(home / "Notes"),
                          liveCaptionLocale="en_US", stopWhenCallEnds=False, callsBase="off",
                          presets=[dict(id="ab94bdcc-8c43-4041-9ae5-e0602aebc4da", name="Planning", source="window",
                                        windowTitle="Private window", headphones=True, writeNote=True, recognizeVoices=True)])
            original.write_text(json.dumps(legacy))
            desktop = home / "preferences.json"
            desktop.write_text(json.dumps(dict(recorderName="Current", recordings=str(home / "Desktop calls"))))
            env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), NOTCHSCRIBE_DESKTOP_DATA=str(home))
            result = subprocess.run([executable, "settings"], input=b'{"action":"defaults"}',
                                    capture_output=True, env=env, timeout=30, check=True)
            values = json.loads(result.stdout)
            self.assertEqual(values["name"], "Current")
            self.assertEqual(values["macRecordings"], folder)
            self.assertEqual(values["macStop"], "false")
            self.assertEqual(values["macCallsBase"], "off")
            self.assertEqual(values["macCaptions"], "en_US")
            self.assertEqual(json.loads(values["macPresets"]), [dict(name="Planning", source="window", headphones="true")])
            self.assertEqual(original.read_text(), json.dumps(legacy))
            self.assertFalse((home / "Earlier calls").exists())

    def test_desktop_preferences_and_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            source, vault, tasks = root / "Source", root / "Notes", root / "Board"
            source.mkdir()
            vault.mkdir()
            env = dict(os.environ, NOTCHSCRIBE_DESKTOP_DATA=str(root))
            env.pop("NOTCHSCRIBE_TASKS", None)
            prefs = dict(recorderName="Test Host", language="it", vault=str(vault), tasks=str(tasks),
                         destination="cartella", inbox="Inbox", pictures="Images", model="opus",
                         notionDisconnected=True)
            file = root / "preferences.json"
            file.write_text(json.dumps(prefs))

            def send(action, command="settings", **fields):
                request = json.dumps(dict(action=action, **fields)).encode()
                result = subprocess.run([executable, command], input=request, capture_output=True,
                                        env=env, timeout=30, check=True)
                return json.loads(result.stdout)

            defaults = send("defaults")
            self.assertEqual(defaults["name"], "Test Host")
            for key in ["destination", "inbox", "pictures", "language", "model"]:
                self.assertEqual(defaults[key], prefs[key])
            self.assertEqual(defaults["database"], "")
            self.assertNotIn("token", defaults)
            self.assertEqual(send("list", command="board")["owner"], "Test Host")
            self.assertFalse(tasks.exists())
            self.assertIn("error", send("transfer", source="obsidian", folder=str(root)))
            self.assertIn("error", send("transfer", source="obsidian", folder=str(vault)))
            text = '---\ntranscript: "[[Transcript]]"\n---\n# Weekly sync\nSynthetic decision.\n'
            (source / "Weekly sync.md").write_text(text)
            (source / "Transcript.md").write_text("# Transcript\nSynthetic discussion.\n")
            request = dict(source="obsidian", folder=str(source))
            self.assertEqual(send("count", **request)["total"], "1")
            self.assertEqual(list(vault.iterdir()), [])
            self.assertIn("1 copied", send("transfer", **request)["message"])
            self.assertIn("1 skipped", send("transfer", **request)["message"])
            self.assertEqual((source / "Weekly sync.md").read_text(), text)
            self.assertTrue(any("Synthetic decision" in f.read_text(encoding="utf-8") for f in vault.rglob("*.md")))
            self.assertEqual(json.loads(file.read_text()), prefs)

    def test_meeting_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            vault = root / "Notes"
            vault.mkdir()
            env = dict(os.environ, NOTCHSCRIBE_DESKTOP_DATA=str(root))
            prefs = root / "preferences.json"

            def send(command, **request):
                result = subprocess.run([executable, command], input=json.dumps(request).encode(),
                                        capture_output=True, env=env, timeout=15, check=True)
                return json.loads(result.stdout)

            prefs.write_text(json.dumps(dict(vault=str(vault), destination="obsidian")))
            for plain in [True, False]:
                result = subprocess.run([executable, "check-meetings"],
                                        input=json.dumps(dict(provider="local", plain=plain)).encode(),
                                        capture_output=True, env=env, check=True, timeout=15)
                self.assertIn("Found Orbit", json.loads(result.stdout)["message"])
            self.assertEqual(list(vault.iterdir()), [])
            (vault / "Team").mkdir()
            (vault / "Team" / "00 - Call.base").write_text("custom")
            (vault / "Books.base").write_text("books")
            choices = send("settings", action="findBases", folder=str(vault))
            self.assertEqual(choices["suggested"], "Team/00 - Call.base")
            self.assertEqual(len(json.loads(choices["paths"])), 2)
            self.assertIn("error", send("settings", action="callsBase", folder=str(root)))
            self.assertIn("unchanged", send("settings", action="callsBase", folder=str(vault))["message"])
            self.assertFalse((vault / "Calls.base").exists())
            (vault / "Team" / "00 - Call.base").rename(vault / "Research.base")
            self.assertIn("Created", send("settings", action="callsBase", folder=str(vault))["message"])
            base = vault / "Calls.base"
            self.assertIn("No project", base.read_text(encoding="utf-8"))
            base.write_text("custom")
            self.assertIn("unchanged", send("settings", action="callsBase", folder=str(vault))["message"])
            self.assertEqual(base.read_text(), "custom")

            transcripts = vault / "00_Transcriptions"
            transcripts.mkdir()
            (transcripts / "Sync.md").write_text("## Transcript\n\n**Lee** [02:03 → 02:05]\n: Caffè.\n", encoding="utf-8")
            (vault / "Quick sync.md").write_text('---\ndate: 2026-03-08\nparticipants: [Lee]\ntranscript: "[[Sync]]"\n---\n# Quick sync')
            self.assertEqual(send("meetings", query="caffè")["total"], 0)
            result = send("meetings", query="CAFFE", transcripts=True, unassigned=True, person="Lee")
            self.assertEqual(result["total"], 1)
            self.assertEqual(result["results"][0]["quotes"], [{"time": 123, "speaker": "Lee", "text": "Caffè."}])
            self.assertEqual(result["results"][0]["transcript"], "00_Transcriptions/Sync.md")
            prefs.write_text(json.dumps(dict(vault=str(vault), destination="cartella")))
            self.assertIn("error", send("settings", action="callsBase", folder=str(vault)))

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
