"""Test the Desktop release guard offline. No credentials or network calls."""
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import desktop_release as release


class Channels(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.latest = dict(draft=False, prerelease=False, id=1,
                           assets=[dict(name="appcast.xml", state="uploaded", digest="original")])
        self.draft = dict(draft=True, prerelease=False, tag_name="v1.2.2", target_commitish="a" * 40, assets=[])
        self.writes = []
        mock = patch.object(release, "api", self.api)
        mock.start()
        self.addCleanup(mock.stop)

        def add(name, data):
            (self.folder / name).write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            self.draft["assets"].append(dict(name=name, state="uploaded", size=len(data), digest="sha256:" + digest))
            return digest

        for suffix in ("mac-arm64.dmg", "win-x64-Setup.exe"):
            name = "Notchscribe-Desktop-1.2.2-" + suffix
            digest = add(name, b"installer")
            add(name + ".sha256", f"{digest}  {name}\n".encode())
        add("notchscribe-source.zip", b"archive")
        add("SHA256SUMS", "".join(a["digest"][7:] + "  " + a["name"] + "\n" for a in self.draft["assets"]).encode())

    def api(self, path, **fields):
        if not fields:
            return {"releases/2": self.draft, "releases/latest": self.latest, "commits/v1.2.2": {"sha": "a" * 40}}[path]
        self.writes.append((path, fields))
        return dict(self.draft, draft=False, html_url="fixture")

    def test_explicit_publish_only_and_never_latest(self):
        for beta in (True, False):
            self.draft["prerelease"] = beta
            self.writes.clear()
            release.run(2, "v1.2.2", beta, self.folder)
            self.assertFalse(self.writes)
            release.run(2, "v1.2.2", beta, self.folder, True)
            self.assertEqual(self.writes, [("releases/2", dict(draft=False, prerelease=beta, make_latest="false"))])

    def test_bad_release_never_published(self):
        def rejected():
            with self.assertRaises(ValueError):
                release.run(2, "v1.2.2", False, self.folder, True)
            self.assertFalse(self.writes)

        with patch.dict(self.draft, prerelease=True):
            rejected()
        with patch.dict(self.latest, assets=[]):
            rejected()
        with patch.dict(self.draft, target_commitish="main"):
            rejected()
        with patch.dict(self.draft["assets"][0], digest="changed"):
            rejected()
        with patch.dict(self.draft, assets=self.draft["assets"][:-1]):
            rejected()
        (self.folder / "SHA256SUMS").write_bytes(b"bad")
        rejected()


if __name__ == "__main__":
    unittest.main()
