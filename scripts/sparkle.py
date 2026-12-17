"""Configure and sign the macOS update channel with the tools pinned in Package.swift."""
import base64
import plistlib
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

RELEASES = "https://github.com/frabatx/notchscribe/releases"
ACCOUNT = "notchscribe-releases"
FEED = RELEASES + "/latest/download/appcast.xml"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)


def tools(root):
    paths = list((root / ".build/artifacts").glob("*/Sparkle/bin"))
    if len(paths) != 1:
        raise SystemExit("Expected one Sparkle SDK. Resolve the macOS Swift package first.")
    return paths[0]


def public_key(sdk):
    # Lookup only. Creating a new key here would strand existing installations.
    return subprocess.check_output([sdk / "generate_keys", "--account", ACCOUNT, "-p"], text=True).strip()


def configure(info, key, feed=FEED):
    if len(base64.b64decode(key, validate=True)) != 32 or info.get("NotchscribeSourceBuild"):
        raise ValueError("Expected a release build and an Ed25519 public key.")
    info.update(
        SUFeedURL=feed, SUPublicEDKey=key,
        SUEnableAutomaticChecks=True, SUScheduledCheckInterval=86400, SUAutomaticallyUpdate=False,
        SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True, SUSignedFeedFailureExpirationInterval=0,
        SUVerifyUpdateBeforeExtraction=True, SUAllowsKeyRotationBeforeExtraction=False,
        SUAllowsPackageUpdates=False, SUEnableJavaScript=False, SUEnableSystemProfiling=False,
    )


def signed_feed(info, image, sign, url=None):
    """Produce one signed entry for the latest stable build. Verify both signatures."""
    version = info["CFBundleShortVersionString"]
    tag = "v" + version
    xml = image.parent / "appcast.xml"
    signature = sign("-p", image)
    sign("--verify", image, signature)
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "notchscribe"
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = info["CFBundleIdentifier"]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "notchscribe " + version
    ET.SubElement(item, "link").text = f"{RELEASES}/tag/{tag}"
    for field, key in [("version", "CFBundleVersion"), ("shortVersionString", "CFBundleShortVersionString"),
                       ("minimumSystemVersion", "LSMinimumSystemVersion")]:
        ET.SubElement(item, f"{{{NS}}}{field}").text = info[key]
    ET.SubElement(item, "enclosure", {
        "url": url or f"{RELEASES}/download/{tag}/{image.name}",
        "type": "application/octet-stream", "length": str(image.stat().st_size), f"{{{NS}}}edSignature": signature,
    })
    ET.ElementTree(rss).write(xml, encoding="utf-8", xml_declaration=True)
    sign(xml)
    sign("--verify", xml)
    return xml


def release_feed(root, info, image):
    sdk = tools(root)
    expected = info.copy()
    configure(expected, public_key(sdk))
    if info != expected or info["CFBundleIdentifier"] != "it.frabatx.notchscribe":
        raise SystemExit("Mismatched Sparkle configuration or signing key.")

    def sign(*args):
        return subprocess.check_output([sdk / "sign_update", "--account", ACCOUNT, *args], text=True).strip()

    return signed_feed(info, image, sign)


if __name__ == "__main__":
    path = Path(sys.argv[1])
    metadata = plistlib.loads(path.read_bytes())
    configure(metadata, public_key(tools(Path(__file__).resolve().parents[1])))
    path.write_bytes(plistlib.dumps(metadata))
