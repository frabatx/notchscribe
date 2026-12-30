"""Exercise both CLI protocols and the real desktop review services without external accounts."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

bridge, fixture = (Path(arg).resolve() for arg in sys.argv[1:])
assert bridge.is_file() and fixture.is_file()
with tempfile.TemporaryDirectory(prefix="desktop review ") as scratch:
    root = Path(scratch)
    videos, vault, data = root / "Videos", root / "Test vault", root / "App data"
    vault.mkdir()
    env = dict(os.environ, NOTCHSCRIBE_VOICES=str(data / "voices" / "known.json"),
               NOTCHSCRIBE_DESKTOP_RECORDINGS=str(videos), NOTCHSCRIBE_DESKTOP_DATA=str(data),
               NOTCHSCRIBE_TASKS=str(root / "tasks"), NOTCHSCRIBE_NOTION_TOKEN="synthetic")
    env.pop("NOTCHSCRIBE_NOTION_DATA_SOURCE", None)

    for index, provider in enumerate(["claude", "codex"]):
        account = root / ("Account " + provider)
        account.mkdir()
        (account / "test-profile").write_text(provider)
        env["FIXTURE_EXPECT_ACCOUNT"] = provider
        env["CLAUDE_CONFIG_DIR"] = env["CODEX_HOME"] = "stale"
        if sys.platform == "win32":
            probe = dict(provider=provider, executable=str(fixture), configFolder=str(account), plain=index == 1)
            result = subprocess.run([bridge, "check-meetings"], input=json.dumps(probe).encode(),
                                    capture_output=True, env=env, check=True, timeout=30)
            assert "Found Orbit" in json.loads(result.stdout)["message"]
            print("OK", provider, "blind sample search", flush=True)
        folder = videos / f"2026-03-0{index+1} 12-00-00"
        folder.mkdir(parents=True)
        (folder / "meeting.json").write_text(json.dumps(dict(title="Example", recorder="You",
            started="2026-03-01T12:00:00Z", source="audio", preset="Audio", headphones=True)))
        header, markers = ("Transcript", "Marked moments") if index == 0 else ("Trascrizione", "Momenti segnati")
        (folder / "transcript.md").write_bytes(
            (f"# Sample\r\n## {markers} ⭐\r\n- Bookmark\r\n## Frames\r\nPRIVATE_FRAME\r\n"
             f"## {header}\r\n**You** [00:01]\r\n: Example sentence {index}\r\n").encode())
        (folder / "markers.jsonl").write_bytes(b'{"time":2,"note":"Example marker"}\r\n{"time":3,"note":"Second marker"}\r\n')
        (folder / "punti.md").write_text("Example point")

        def send(action, state, payload=None, **extra):
            request = dict(action=action, provider=provider, executable=str(fixture), session=folder.name,
                           language="it", configFolder=str(account), text=json.dumps(payload) if payload else "")
            request.update(extra)
            run = subprocess.run([bridge, "windows"], input=json.dumps(request).encode(), env=env,
                                 capture_output=True, check=True, timeout=30)
            result = json.loads(run.stdout)
            assert result["state"] == state, (action, result)
            print("OK", provider, action, state, flush=True)
            return result["message"]

        send("load", "ready")
        send("draft", "draftFailed", configFolder=str(root / "missing account"))
        send("draft", "draftFailed", executable=str(root / "missing.exe"))
        assert not (folder / "nota-bozza.md").exists()
        draft = send("draft", "draft")
        assert "Atlas review" in draft and send("load", "draft") == draft
        choice = dict(mode="obsidian", root=str(vault), title="Reviewed", path="Atlas/Notes",
                      markdown=draft, wish="", project=None)
        send("routes", "routeFailed", dict(choice, mode="notion"))
        if index == 0:
            choice["project"] = dict(name="Atlas", folder="Atlas", client="", keywords="atlas")
            assert send("plan", "planned", choice) == "Atlas/Notes"
            assert not list(vault.iterdir())
            send("approve", "saveFailed", dict(choice, path="../outside"))
            assert not list(vault.iterdir())
        else:
            catalog = json.loads(send("routes", "routes", dict(choice, mode="automatic", root="")))
            assert catalog["path"] == "Atlas/Notes" and catalog["projects"][0]["name"] == "Atlas", catalog
            assert json.loads(send("suggest", "suggested", choice))["path"] == "Atlas/Notes"
            choice.update(mode="folder")
        proposals = json.loads(send("tasks", "taskChoices", choice))
        assert proposals["tasks"][0]["title"] == "Send details"
        assert not (root / "tasks").exists()
        receipt = json.loads(send("approve", "published", choice))
        assert receipt["problems"] == [], receipt["problems"]
        note = Path(receipt["location"])
        assert note.parent == vault / "Atlas/Notes" and "# Reviewed" in note.read_text(encoding="utf-8")
        transcripts = list((vault / "Atlas/00_Transcriptions").glob("*.md"))
        assert len(transcripts) == index + 1
        copy, = [p.read_text(encoding="utf-8") for p in transcripts
                 if f"Example sentence {index}" in p.read_text(encoding="utf-8")]
        assert "Bookmark" in copy and "PRIVATE_FRAME" not in copy and "sul Mac" not in copy
        assert json.loads(send("load", "published")) == receipt
        assert json.loads(send("approve", "published", choice)) == receipt
print("PASS")
