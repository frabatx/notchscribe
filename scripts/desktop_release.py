"""Validate and optionally publish one prepared Desktop draft without moving the Mac feed."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

REPO = "frabatx/notchscribe"


def api(endpoint, **fields):
    command = ["gh", "api", f"repos/{REPO}/{endpoint}"]
    if fields:
        command += ["--method", "PATCH", "--input", "-"]
    return json.loads(subprocess.check_output(command, input=json.dumps(fields).encode() if fields else None))


def feed(release):
    # Sparkle 1.1.3 and the older native download checker both follow GitHub's Latest.
    items = [a for a in release["assets"] if a["name"] == "appcast.xml" and a["state"] == "uploaded"]
    if release["prerelease"] or release["draft"] or len(items) != 1 or not items[0].get("digest"):
        raise ValueError("Latest is missing the original Mac appcast. Stop and check the Sparkle channel.")
    return release["id"], items[0]["digest"]


def check(release, tag, beta, folder):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag) or tag != release["tag_name"]:
        raise ValueError("Unexpected Desktop release tag.")
    if not release["draft"] or release["prerelease"] != beta:
        raise ValueError("Expected a draft already marked for the requested channel.")
    installers = [f"Notchscribe-Desktop-{tag[1:]}-{suffix}" for suffix in ("mac-arm64.dmg", "win-x64-Setup.exe")]
    expected = installers + [name + ".sha256" for name in installers] + ["notchscribe-source.zip", "SHA256SUMS"]
    if sorted(a["name"] for a in release["assets"]) != sorted(expected):
        raise ValueError("Expected exactly the two Desktop installers, source ZIP and three checksum files.")
    hashes = {}
    for asset in release["assets"]:
        name = asset["name"]
        file = folder / name
        digest = hashlib.sha256()
        with file.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        hashes[name] = digest.hexdigest()
        if (asset["state"] != "uploaded" or not asset["size"] or asset["size"] != file.stat().st_size
                or asset.get("digest") != "sha256:" + hashes[name]):
            raise ValueError(f"Unverified upload: {name}")
    for name in installers:
        if (folder / (name + ".sha256")).read_text().split() != [hashes[name], name]:
            raise ValueError(f"Incorrect checksum file: {name}")
    lines = sorted(f"{digest}  {name}" for name, digest in hashes.items() if name != "SHA256SUMS")
    if sorted((folder / "SHA256SUMS").read_text().splitlines()) != lines:
        raise ValueError("Invalid checksum manifest.")


def run(draft_id, tag, beta, folder, publish=False):
    before = feed(api("releases/latest"))
    endpoint = f"releases/{draft_id}"
    draft = api(endpoint)
    check(draft, tag, beta, folder)
    commit = api(f"commits/{tag}")["sha"]
    if draft["target_commitish"] != commit:
        raise ValueError("Prepare the draft with the exact commit SHA and push the matching tag first.")
    if not publish:
        print("Draft verified. Nothing published.")
        return
    public = api(endpoint, draft=False, prerelease=beta, make_latest="false")
    if feed(api("releases/latest")) != before:
        raise ValueError("Latest or the original Mac appcast changed after publication.")
    if public["draft"] or public["prerelease"] != beta or public["tag_name"] != tag:
        raise ValueError("Check the published release state.")
    print(public["html_url"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("draft_id", type=int)
    parser.add_argument("tag")
    parser.add_argument("folder", type=Path)
    parser.add_argument("--channel", choices=("stable", "beta"), required=True)
    parser.add_argument("--publish", action="store_true", help="Publish after all checks pass")
    args = parser.parse_args()
    run(args.draft_id, args.tag, args.channel == "beta", args.folder, args.publish)
