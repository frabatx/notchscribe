#!/usr/bin/env python3
"""Build a self-contained walkthrough and a source ZIP from a reviewed Git tree, without publishing."""
import base64
import hashlib
import html
import re
import subprocess
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode().strip()


def standalone():
    page = (ROOT / "docs/demo.html").read_text(encoding="utf-8")

    def embed(match):
        data = (ROOT / "docs/readme" / match[1]).read_bytes()
        return 'src="data:image/png;base64,' + base64.b64encode(data).decode("ascii") + '"'

    page = re.sub(r'src="readme/([a-z0-9-]+\.png)"', embed, page)
    terms = html.escape((ROOT / "LICENSE.md").read_text(encoding="utf-8"))
    dialog = ('<dialog id="terms" aria-label="License"><div class="row"><strong>License</strong>'
              '<button>Close</button></div><pre>' + terms + '</pre></dialog>')
    page = page.replace('href="../LICENSE.md"', 'href="#terms"').replace("<script>", dialog + "\n<script>")
    if re.search(r'(?:src|href)="(?!data:|#)', page):
        raise SystemExit("The standalone demo still references an external file.")
    return page


def main():
    if git("status", "--porcelain"):
        raise SystemExit("Review and commit the files before packaging.")
    tree = git("rev-parse", "HEAD^{tree}")
    out = ROOT / "tmp" / ("demo-" + tree[:10])
    out.mkdir(parents=True, exist_ok=True)
    source = out / "notchscribe-source.zip"
    demo = out / "notchscribe-demo.html"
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
    demo.write_text(standalone(), encoding="utf-8")
    (out / "SHA256SUMS").write_text("".join(
        hashlib.sha256(f.read_bytes()).hexdigest() + "  " + f.name + "\n" for f in (demo, source)
    ), encoding="ascii")
    print(out)


if __name__ == "__main__":
    main()
