# Testing and signing Sparkle updates

Sparkle is confined to the macOS app. The shared modules and the recording engine do not load it.
The public channel uses a signed `appcast.xml` attached to each stable GitHub release. The app
looks up [the latest feed](https://github.com/frabatx/notchscribe/releases/latest/download/appcast.xml)
and uses its versioned DMG URL. This URL will work once the first signed release is published.
Local source builds keep their original certificate and use the GitHub download checker.

## Test on a Mac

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

## Publish a stable build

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
