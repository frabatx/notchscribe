#!/usr/bin/env python3
"""Package a reviewed source tree and its GitHub walkthrough, without publishing."""
import hashlib
import subprocess
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode().strip()


def main():
    if git("status", "--porcelain"):
        raise SystemExit("Review and commit the files before packaging.")
    tree = git("rev-parse", "HEAD^{tree}")
    out = ROOT / "tmp" / ("demo-" + tree[:10])
    out.mkdir(parents=True, exist_ok=True)
    source = out / "notchscribe-source.zip"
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
    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    (out / "SHA256SUMS").write_text(f"{digest}  {source.name}\n", encoding="ascii")
    print(out)


if __name__ == "__main__":
    main()
