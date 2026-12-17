#!/usr/bin/env python3
"""Exercise the actual Sparkle installer on disposable ad hoc bundles using a loopback-only server."""
import argparse
import functools
import hashlib
import http.server
import os
import plistlib
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from pathlib import Path

import sparkle

ROOT = Path(__file__).resolve().parents[1]
INFO = "Contents/Info.plist"
EXE = "Contents/MacOS/Notchscribe"


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


def make_app(source, destination, identifier, key, feed, host=None):
    app = destination / "Notchscribe.app"
    shutil.copytree(source, app, symlinks=True)
    info = plistlib.loads((app / INFO).read_bytes())
    # Never claim the installed app's URLs or register a second copy of the user's widget.
    info.pop("CFBundleURLTypes", None)
    shutil.rmtree(app / "Contents/PlugIns")
    info["CFBundleIdentifier"] = identifier
    if host:
        shutil.copy2(host, app / EXE)
    else:
        info["CFBundleVersion"] = str(int(info["CFBundleVersion"]) + 1)
        major, minor, patch = info["CFBundleShortVersionString"].split(".")
        info["CFBundleShortVersionString"] = f"{major}.{minor}.{int(patch) + 1}"
    sparkle.configure(info, key, feed)
    info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
    (app / INFO).write_bytes(plistlib.dumps(info))
    run("codesign", "--force", "--sign", "-", "--identifier", identifier, app)
    run("codesign", "--verify", "--deep", "--strict", app)
    return app, info


def clear_test_data(identifier):
    # Sparkle's out-of-process tools can create caches outside CFFIXED_USER_HOME.
    library = Path.home() / "Library"
    prefs = library / "Preferences" / (identifier + ".plist")
    if prefs.is_file():
        if plistlib.loads(prefs.read_bytes()):
            subprocess.run(["defaults", "delete", identifier], capture_output=True, check=True)
        prefs.unlink(missing_ok=True)
    for subfolder in ["Caches", "HTTPStorages"]:
        shutil.rmtree(library / subfolder / identifier, ignore_errors=True)


def exercise(work, source, host, key, sign, identifier, launch):
    web = work / "web"
    web.mkdir(parents=True)
    requests = []

    class Handler(http.server.SimpleHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path.split("?")[0])
            super().do_GET()

    handler = functools.partial(Handler, directory=str(web))
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        base = f"http://127.0.0.1:{server.server_port}"
        feed = base + "/appcast.xml"
        app, original = make_app(source, work / "Applications", identifier, key, feed, host)
        target, info = make_app(source, work / "new", identifier, key, feed)
        image = web / "update.dmg"
        run("hdiutil", "create", "-format", "UDZO", "-fs", "HFS+", "-volname",
            identifier, "-srcfolder", target.parent, image)
        xml = sparkle.signed_feed(info, image, sign, base + "/" + image.name)
        signed_feed, signed_image = xml.read_bytes(), image.read_bytes()
        # Isolate feed verification from archive verification. Only the last run may replace the app.
        damaged = signed_feed.replace(b"<title>notchscribe", b"<title>changed")
        assert damaged != signed_feed
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for scenario in ["opt-out", "busy", "notify-only", "damaged-feed", "damaged-image", "valid"]:
                clear_test_data(identifier)
                requests.clear()
                xml.write_bytes(damaged if scenario == "damaged-feed" else signed_feed)
                if scenario == "damaged-image":
                    image.write_bytes(bytes([signed_image[0] ^ 1]) + signed_image[1:])
                elif scenario == "valid":
                    image.write_bytes(signed_image)
                home = work / scenario
                home.mkdir()
                env = {"HOME": str(home), "CFFIXED_USER_HOME": str(home),
                       "PATH": os.defpath, "TMPDIR": tempfile.gettempdir()}
                result = subprocess.run([app / EXE, scenario], timeout=55, text=True, stdout=subprocess.PIPE, env=env)
                print(scenario, result.returncode, result.stdout.strip(), requests, flush=True)
                if scenario in ("opt-out", "busy"):
                    assert result.returncode == 0 and not requests
                elif scenario == "notify-only":
                    assert result.returncode == 0 and "update available" in result.stdout
                    assert requests == ["/appcast.xml"]
                else:
                    assert "/appcast.xml" in requests
                    assert ("/update.dmg" in requests) == (scenario != "damaged-feed")
                    if scenario == "valid":
                        assert result.returncode == 0 and "ready on quit" in result.stdout
                        break
                    assert result.returncode == 20
                assert plistlib.loads((app / INFO).read_bytes()) == original
                run("codesign", "--verify", "--deep", "--strict", app)
            for _ in range(150):
                if (app / INFO).is_file() and plistlib.loads((app / INFO).read_bytes()) == info:
                    break
                time.sleep(0.2)
            else:
                raise RuntimeError("The installer did not replace the test app")
            for path in [EXE, "Contents/MacOS/notchscribe-engine", "Contents/Frameworks/Sparkle.framework/Sparkle"]:
                assert hashlib.sha256((app / path).read_bytes()).digest() == hashlib.sha256((target / path).read_bytes()).digest()
            print("Automatic replacement verified", original["CFBundleVersion"], "->", info["CFBundleVersion"])
        finally:
            server.shutdown()
            thread.join()
        run("codesign", "--verify", "--deep", "--strict", app)
        if launch:
            output = work / "screens"
            subprocess.run([app / EXE, "--showcase", output, app / "Contents/Resources/example"],
                           env=env, timeout=150, check=True)
            assert (output / "panel-light.png").stat().st_size > 0
            print("Updated application launched with fictional data", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Ad hoc bundle staged by build-app.sh --distribution.")
    parser.add_argument("--launch", action="store_true", help="Run the installed copy in offline showcase mode.")
    args = parser.parse_args()
    source = args.app.resolve()
    run("codesign", "--verify", "--deep", "--strict", source)
    sdk = sparkle.tools(ROOT)
    # Pass the throwaway signing seed only over anonymous pipes. Never use a release Keychain item.
    seed, key = subprocess.check_output(["swift", "-e", """
        import CryptoKit
        import Foundation
        let key = Curve25519.Signing.PrivateKey()
        print(key.rawRepresentation.base64EncodedString())
        print(key.publicKey.rawRepresentation.base64EncodedString())
    """], text=True).splitlines()

    def sign(*args):
        return subprocess.check_output([sdk / "sign_update", "--ed-key-file", "-", *args],
                                       input=seed + "\n", text=True).strip()

    folder = ROOT / "tmp"
    folder.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder, prefix="update-test-") as tmp:
        host = Path(tmp) / "host"
        run("swiftc", "-parse-as-library", "-F", ".build/release", "-Xlinker", "-rpath", "-Xlinker",
            "@executable_path/../Frameworks", "src/macos/app/updates/SparkleUpdates.swift",
            "scripts/test-sparkle.swift", "-o", host)
        identifier = "test.notchscribe." + uuid.uuid4().hex
        try:
            exercise(Path(tmp), source, host, key, sign, identifier, args.launch)
        finally:
            clear_test_data(identifier)


if __name__ == "__main__":
    main()
