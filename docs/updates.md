# Update channels

## Desktop for Mac and Windows

Starting with Desktop 1.2.2, **Stable** ignores drafts and prereleases. **Beta** accepts
prereleases and stable releases. Both use the version of the installer for the current platform
and refuse downgrades. The daily check is optional. The installer is downloaded on request and
verified before it appears in the Updates folder. The user runs the installer.

Desktop 1.2.0 and 1.2.1 also see prereleases until they are upgraded. A channel setting on a
newer version cannot change an older installed binary.

### Publish a Desktop release without moving Sparkle

The original Mac client follows GitHub's **Latest** release. Keep it pointing to the release
with the signed appcast. A stable Desktop release can be public without becoming Latest.
Desktop reads the releases list and still finds it. Never attach a Desktop DMG to the
original Sparkle feed.

Prepare a draft with the exact commit SHA as target, the matching annotated Git tag,
the two installers, both individual SHA-256 files, the source ZIP and the combined manifest.
Mark the draft as a prerelease for beta builds. Run the offline tests and check the draft
with GitHub CLI credentials for the repository.

```sh
python3 -B tests/desktop/test_release.py
python3 -B scripts/desktop_release.py "$draft_id" "$tag" "$assets_dir" --channel beta
```

The check is read-only. For an approved publication append `--publish`. Use `--channel stable`
only with a stable draft. The script compares the six uploads with the local files, checks the
tag, publishes with `make_latest=false`, and verifies that the original Mac release and feed digest
are unchanged. Verify public downloads and update discovery from a previous installation afterward.

## Testing and signing Sparkle updates

Sparkle is confined to the macOS app. The shared modules and the recording engine do not load it.
The public channel uses a signed `appcast.xml` attached to each stable GitHub release. The app
looks up [the latest feed](https://github.com/frabatx/notchscribe/releases/latest/download/appcast.xml)
and uses its versioned DMG URL.
Local source builds keep their original certificate and use the GitHub download checker.

### Test on a Mac

Finish recordings, processing and draft review first. From the repository root, use a fresh staging directory.

```bash
mkdir -p tmp
work="$(mktemp -d "$PWD/tmp/sparkle.XXXXXXXX")"
./scripts/build-app.sh --distribution "$work/staged"
python3 -B scripts/test-sparkle.py "$work/staged/Notchscribe.app" --launch
```

The test uses a throwaway Ed25519 key in memory and an HTTP server bound to the Mac's loopback
address. It copies the staged bundle into a temporary directory, removes the widget and URL handlers,
and uses a unique bundle identifier. A small AppKit host runs the same updater as the menu bar app.
It checks the previous opt-out, a simulated busy state, the default notification without downloading
and rejection of a modified feed and DMG.
For the valid update, Sparkle must replace the host on quit. The test checks the installed version,
code signature and executable hashes. `--launch` also runs the installed app with fictional data
in an isolated home directory. The staged build stays in `$work` for inspection.

This tests local installation in a writable folder. Before releasing, check a real download on a
separate Mac or user account. Keep Gatekeeper enabled and check microphone and screen permissions
after an upgrade. A Sparkle signature does not provide Apple notarization.

### Publish a stable original Mac build

1. Follow the [packaging prerequisites](../README.md#testing-and-packaging). Resolve the package
   with `swift package resolve`. Once, on the release Mac, create a dedicated signing key with
   `.build/artifacts/*/Sparkle/bin/generate_keys --account notchscribe-releases`. Back up the private
   key securely outside the checkout. Future releases must use that same Keychain item. Losing it
   requires a manual installation to establish a new key.
2. Increment both `CFBundleShortVersionString` and the integer `CFBundleVersion` in
   `scripts/build-app.sh`. Sparkle compares the build numbers. Update the public download links
   and version badge, run the tests and commit the reviewed changes.
3. Run `.build/dmg-tools/bin/python3 -B scripts/package-release.py --sparkle` from the clean checkout.
   The build looks up the existing public key. The signing tools verify the DMG and XML signatures.
   Run `shasum -a 256 -c SHA256SUMS` in the output directory.
4. Attach `appcast.xml`, the DMG, `notchscribe-source.zip` and `SHA256SUMS` together to the GitHub
   release tagged `v<version>`. Keep the signed bytes and filenames intact. Make it the latest stable
   release only when all assets are ready. Verify the feed and download from a previous test installation.

The first Sparkle-enabled version is a manual install for people on 1.1.2. Automatic installation
requires explicit opt-in. The app verifies the feed signature, bundle identifier and archive signature
before extraction. For details see [Sparkle's publishing guide](https://sparkle-project.org/documentation/publishing/)
and [security settings](https://sparkle-project.org/documentation/customization/).
