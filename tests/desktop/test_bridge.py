"""Contract between the panel and the shared Swift code. Only synthetic input."""
import json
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

    def test_empty_or_invalid(self):
        self.assertEqual(json.loads(run(b"# Plain note").stdout), [])
        for result in (run(b"\xff"), run(b"", "unknown"), run(b"x" * (8 * 1024 * 1024 + 1))):
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(result.stdout or result.stderr)


if __name__ == "__main__":
    executable = sys.argv.pop(1)
    unittest.main()
