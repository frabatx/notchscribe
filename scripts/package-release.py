#!/usr/bin/env python3
"""Build release assets from a clean Git tree, without installing or publishing."""
import argparse
import hashlib
import os
import platform
import plistlib
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile

import sparkle

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode().strip()


def archive_source(tree, source):
    # Archive the tree, not the commit. This also leaves the commit ID out of the ZIP comment.
    git("archive", "--format=zip", "--prefix=notchscribe/", "-o", str(source), tree)
    with ZipFile(source) as archive:
        files = {f.filename[len("notchscribe/"):] for f in archive.infolist() if not f.is_dir()}
        if archive.comment or files != set(git("ls-tree", "-r", "--name-only", tree).splitlines()):
            raise SystemExit("Unexpected ZIP contents.")
        if any(set(Path(p).parts) & {".git", ".build", "tmp", "privato", "__pycache__", ".DS_Store"} for p in files):
            raise SystemExit("Local files found in the ZIP.")
        if archive.testzip() is not None:
            raise SystemExit("ZIP integrity check failed.")


def verify_desktop(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "local.notchscribe.desktop-preview":
        raise SystemExit("Unexpected Desktop bundle ID.")
    assets = app / "Contents/Resources"
    for path in ["Studio.icns", "licenses/notchscribe.md", "licenses/FluidAudio.txt", "Poppins-OFL.txt",
                 "plugin/.claude-plugin/marketplace.json", "plugin/notchscribe/.codex-plugin/plugin.json",
                 *[f"plugin/notchscribe/skills/{name}/SKILL.md" for name in ("meetings", "note", "tasks")]]:
        if not (assets / path).is_file():
            raise SystemExit(f"Missing Desktop resource: {path}")
    for path in app.rglob("*"):
        if path.is_symlink() or path.name in {".git", ".DS_Store", "__pycache__", "preferences.json"}:
            raise SystemExit(f"Unexpected Desktop file: {path.name}")
        if path.is_file():
            data = path.read_bytes()
            if os.fsencode(Path.home()) in data or str(Path.home()).encode("utf-16le") in data:
                raise SystemExit(f"Personal path embedded in {path.name}.")
    for name in ("Notchscribe.Desktop", "notchscribe-engine", "notchscribe-desktop-core", "libStudioMenu.dylib"):
        binary = app / "Contents/MacOS" / name
        if b"/Users/" in binary.read_bytes():
            raise SystemExit(f"User path embedded in {name}.")
        if subprocess.check_output(["lipo", "-archs", binary]).strip() != b"arm64":
            raise SystemExit(f"Expected an Apple Silicon executable for {name}.")
        details = subprocess.run(["codesign", "-dv", binary], capture_output=True, check=True)
        if b"Signature=adhoc" not in details.stderr:
            raise SystemExit(f"Expected an ad hoc signature on {name}.")
    return info


def verify_image(image, mount, desktop=False):
    from ds_store import DSStore

    subprocess.run(["hdiutil", "verify", image], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image], check=True)
    try:
        app = mount / ("Notchscribe Desktop.app" if desktop else "Notchscribe.app")
        if os.readlink(mount / "Applications") != "/Applications":
            raise SystemExit("Unexpected Applications shortcut.")
        with DSStore.open(str(mount / ".DS_Store"), "r") as store:
            view = store["."]["icvp"]
            # On macOS 26.2 a legacy pBBk bookmark hides the image even with a valid alias.
            if (not (mount / ".background.tiff").is_file() or view["backgroundType"] != 2
                    or not view.get("backgroundImageAlias") or any(entry.code == b"pBBk" for entry in store)):
                raise SystemExit("Invalid Finder background. Check scripts/dmg-requirements.txt.")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        if desktop:
            return verify_desktop(app)
        if not (app / "Contents/Resources/licenses/Sparkle.txt").is_file():
            raise SystemExit("Missing Sparkle license.")
        subprocess.run(["codesign", "--verify", "--deep", "--strict",
                        app / "Contents/Frameworks/Sparkle.framework"], check=True)
        binaries = [
            app / "Contents/MacOS/Notchscribe",
            app / "Contents/MacOS/notchscribe-engine",
            app / "Contents/PlugIns/NotchscribeWidget.appex/Contents/MacOS/NotchscribeWidget",
        ]
        # Inspect actual Mach-O bytes, including paths omitted by the strings tool.
        for binary in binaries:
            data = binary.read_bytes()
            if b"/Users/" in data or os.fsencode(Path.home()) in data:
                raise SystemExit(f"User path embedded in {binary.name}.")
            if subprocess.check_output(["lipo", "-archs", binary]).strip() != b"arm64":
                raise SystemExit(f"Expected an Apple Silicon executable for {binary.name}.")
            details = subprocess.run(["codesign", "-dv", binary], capture_output=True, check=True)
            if b"Signature=adhoc" not in details.stderr:
                raise SystemExit(f"Expected an ad hoc signature on {binary.name}.")
        return plistlib.loads((app / "Contents/Info.plist").read_bytes())
    finally:
        subprocess.run(["hdiutil", "detach", mount], check=True)


def build_image(source, with_updates, desktop=False):
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("Build the disk image on an Apple Silicon Mac.")
    try:
        import dmgbuild
    except ImportError:
        raise SystemExit("Install scripts/dmg-requirements.txt in the release environment first.")
    # SwiftPM can embed absolute resource paths. Build only the archived files,
    # under a fresh directory outside the developer's home folder.
    with tempfile.TemporaryDirectory(prefix="notchscribe-", dir=os.environ.get("NOTCHSCRIBE_RELEASE_TMP", "/private/tmp")) as tmp:
        work = Path(tmp).resolve()
        if work.is_relative_to(Path.home()):
            raise SystemExit("Choose a neutral temporary folder outside the user home.")
        subprocess.run(["ditto", "-x", "-k", source, work], check=True)
        staged = work / "staged"
        root = work / "notchscribe"
        if desktop:
            # Never embed the developer's signing identity in a public beta.
            subprocess.run(["./scripts/build-desktop.sh"], cwd=root, check=True,
                           env={**os.environ, "NOTCHSCRIBE_SIGN_IDENTITY": "-"})
            app, = (root / "tmp").glob("desktop-*/Notchscribe Desktop.app")
            verify_desktop(app)
            staged.mkdir()
            subprocess.run(["swift", "scripts/render-installer.swift", staged, "desktop"], cwd=root, check=True)
        else:
            command = ["./scripts/build-app.sh", "--distribution", staged]
            if with_updates:
                command.append("--sparkle")
            subprocess.run(command, cwd=root, check=True)
            app = staged / "Notchscribe.app"
        version = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
        filename = f"Notchscribe-Desktop-{version}-mac-arm64.dmg" if desktop else f"notchscribe-{version}-arm64.dmg"
        image = source.parent / filename
        icon = "Studio.icns" if desktop else "Notchscribe.icns"
        dmgbuild.build_dmg(str(image), "Notchscribe Desktop" if desktop else "notchscribe", settings={
            "format": "UDZO",
            "files": [str(app)],
            "symlinks": {"Applications": "/Applications"},
            "icon": str(app / "Contents/Resources" / icon),
            "background": str(staged / "background.png"),
            "window_rect": ((160, 140), (640, 420)),
            "icon_size": 112,
            "text_size": 14,
            "icon_locations": {app.name: (158, 194), "Applications": (482, 194)},
        })
        info = verify_image(image, work / "mounted", desktop)
        if info["CFBundleShortVersionString"] != version:
            raise SystemExit("Unexpected version in the mounted image.")
        if desktop:
            checksum = image.with_suffix(".dmg.sha256")
            checksum.write_text(f"{hashlib.sha256(image.read_bytes()).hexdigest()}  {image.name}\n", encoding="ascii")
            return [image, checksum]
        if with_updates:
            return [image, sparkle.release_feed(root, info, image)]
        return [image]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dmg", action="store_true", help="Also build and verify the macOS disk image.")
    parser.add_argument("--sparkle", action="store_true", help="Build a DMG and sign its update feed using Keychain.")
    parser.add_argument("--desktop", action="store_true", help="Build and verify the separate Desktop DMG.")
    args = parser.parse_args()
    if args.desktop and (args.dmg or args.sparkle):
        parser.error("Choose either Desktop or the original Mac app.")
    if git("status", "--porcelain"):
        raise SystemExit("Review and commit the files before packaging.")
    tree = git("rev-parse", "HEAD^{tree}")
    folder = ROOT / "tmp"
    folder.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"release-{tree[:10]}-", dir=folder))
    source = out / "notchscribe-source.zip"
    archive_source(tree, source)
    assets = [source]
    if args.dmg or args.sparkle or args.desktop:
        assets.extend(build_image(source, args.sparkle, args.desktop))
    checksums = "".join(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n" for f in assets)
    (out / "SHA256SUMS").write_text(checksums, encoding="ascii")
    print(out)


if __name__ == "__main__":
    main()
