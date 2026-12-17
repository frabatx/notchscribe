#!/bin/bash
# Builds the engine and Notchscribe.app, installed in ~/Applications.
# Signing, in order: $NOTCHSCRIBE_SIGN_IDENTITY, the local certificate "Notchscribe Local Signing" (or the one of the
# first versions, "Notchscribe firma locale") if it is in the keychain, otherwise ad-hoc. A certificate keeps the microphone and screen permissions across builds;
# with ad-hoc signing macOS asks for them again after every build.
set -euo pipefail
cd "$(dirname "$0")/.."
MODE=install
FLAGS=(-c release)
IDENTITY="${NOTCHSCRIBE_SIGN_IDENTITY:-}"
if [[ $# == 1 && "$1" == --stage-only ]]; then
  MODE=stage
elif [[ "${1:-}" == --distribution && ( $# == 2 || ( $# == 3 && "${3:-}" == --sparkle ) ) ]]; then
  MODE=distribution
  # Never put a personal certificate or debug information in the free download.
  IDENTITY=-
  FLAGS+=(--force-resolved-versions -debug-info-format none)
  mkdir "$2"
elif [[ $# != 0 ]]; then
  echo "Usage: $0 [--stage-only | --distribution NEW_DIRECTORY [--sparkle]]" >&2
  exit 2
fi
for LOCAL_IDENTITY in "Notchscribe Local Signing" "Notchscribe firma locale"; do
  if [ -z "$IDENTITY" ] && security find-identity -p codesigning 2>/dev/null | grep -q "\"$LOCAL_IDENTITY\""; then
    IDENTITY="$LOCAL_IDENTITY"
  fi
done
for product in notchscribe-engine Notchscribe NotchscribeWidget; do
  swift build "${FLAGS[@]}" --product "$product"
done

APP="$HOME/Applications/Notchscribe.app"
if [[ $MODE == distribution ]]; then
  WORK="$2"
else
  WORK="$(mktemp -d)"
fi
STAGE="$WORK/Notchscribe.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
swift scripts/render-installer.swift "$WORK" "$MODE"
iconutil -c icns "$WORK/Notchscribe.iconset" -o "$STAGE/Contents/Resources/Notchscribe.icns"
rm -rf "$WORK/Notchscribe.iconset"
LICENSES="$STAGE/Contents/Resources/licenses"
mkdir "$LICENSES"
cp LICENSE.md "$LICENSES/notchscribe.md"
SPARKLE=(.build/artifacts/*/Sparkle)
if [[ ${#SPARKLE[@]} != 1 || ! -f "${SPARKLE[0]}/LICENSE" ]]; then
  echo "Expected a single Sparkle SDK from SwiftPM." >&2
  exit 1
fi
cp "${SPARKLE[0]}/LICENSE" "$LICENSES/Sparkle.txt"
# Preserve Sparkle's signed helpers, executable modes and framework links.
mkdir "$STAGE/Contents/Frameworks"
ditto .build/release/Sparkle.framework "$STAGE/Contents/Frameworks/Sparkle.framework"
codesign --verify --deep --strict "$STAGE/Contents/Frameworks/Sparkle.framework"
cp .build/checkouts/FluidAudio/LICENSE "$LICENSES/FluidAudio.txt"
cp -R .build/checkouts/FluidAudio/ThirdPartyLicenses "$LICENSES/"
cp .build/release/Notchscribe "$STAGE/Contents/MacOS/Notchscribe"
# The engine travels with the app: transcription, voices and the commands the skills run (the guide links it in
# ~/.local/bin as `notchscribe-engine` when there is none)
cp .build/release/notchscribe-engine "$STAGE/Contents/MacOS/notchscribe-engine"
cat > "$STAGE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>it.frabatx.notchscribe</string>
    <key>CFBundleName</key><string>Notchscribe</string>
    <key>CFBundleDisplayName</key><string>notchscribe</string>
    <key>CFBundleExecutable</key><string>Notchscribe</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>Notchscribe.icns</string>
    <key>CFBundleShortVersionString</key><string>1.1.3</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>it.frabatx.notchscribe</string>
            <key>CFBundleURLSchemes</key><array><string>notchscribe</string></array>
        </dict>
    </array>
    <key>NSMicrophoneUsageDescription</key>
    <string>notchscribe records your voice during calls, on a separate track, to transcribe it on this Mac.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>notchscribe shows live captions in the notch, recognizing speech on this Mac.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>notchscribe records the call's audio (for example Teams) to transcribe it on this Mac.</string>
</dict>
</plist>
PLIST

if [[ $MODE != distribution ]]; then
  plutil -insert NotchscribeSourceBuild -bool YES "$STAGE/Contents/Info.plist"
elif [[ ${3:-} == --sparkle ]]; then
  python3 -B scripts/sparkle.py "$STAGE/Contents/Info.plist"
fi
APP_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$STAGE/Contents/Info.plist")"

# A ZIP and any clone of the same commit must ship the same plugin version.
# Bump all three manifests together when publishing changes to the plugin.
PLUGIN_VERSION="$(plutil -extract version raw -o - plugin/notchscribe/.claude-plugin/plugin.json)"
CODEX_VERSION="$(plutil -extract version raw -o - plugin/notchscribe/.codex-plugin/plugin.json)"
MARKET_VERSION="$(plutil -extract plugins.0.version raw -o - plugin/.claude-plugin/marketplace.json)"
if [[ "$PLUGIN_VERSION" != "$CODEX_VERSION" || "$PLUGIN_VERSION" != "$MARKET_VERSION" ]]; then
  echo "Plugin versions disagree in the Claude, Codex and marketplace manifests." >&2
  exit 1
fi
cp -R plugin "$STAGE/Contents/Resources/plugin"
find "$STAGE/Contents/Resources/plugin" -name __pycache__ -type d -prune -exec rm -rf {} +
# The guide's example: a made-up call, transcribed, with one picture
cp -R resources/example "$STAGE/Contents/Resources/example"
echo "Skills: notchscribe plugin $PLUGIN_VERSION"

# The board widget, an extension inside the app. It lives in a sandbox: it may only read the folder where the app
# writes its list. The version changes at every build, so the widgets' daemon reads it again.
WIDGET="$STAGE/Contents/PlugIns/NotchscribeWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp .build/release/NotchscribeWidget "$WIDGET/Contents/MacOS/NotchscribeWidget"
cat > "$WIDGET/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>it.frabatx.notchscribe.widget</string>
    <key>CFBundleName</key><string>NotchscribeWidget</string>
    <key>CFBundleDisplayName</key><string>notchscribe</string>
    <key>CFBundleExecutable</key><string>NotchscribeWidget</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
    <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PLIST
ENTITLEMENTS="$(mktemp)"
cat > "$ENTITLEMENTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
    <array><string>/Library/Application Support/notchscribe/widget/</string></array>
</dict>
</plist>
PLIST
if [[ $MODE == distribution ]]; then
  strip -S -x "$STAGE/Contents/MacOS/Notchscribe" "$STAGE/Contents/MacOS/notchscribe-engine" \
    "$WIDGET/Contents/MacOS/NotchscribeWidget"
fi
codesign --force --sign "${IDENTITY:--}" --identifier it.frabatx.notchscribe.widget --entitlements "$ENTITLEMENTS" "$WIDGET"
rm -f "$ENTITLEMENTS"

codesign --force --sign "${IDENTITY:--}" --identifier it.frabatx.notchscribe.engine "$STAGE/Contents/MacOS/notchscribe-engine"
codesign --force --sign "${IDENTITY:--}" --identifier it.frabatx.notchscribe "$STAGE"
echo "Signed with: ${IDENTITY:-ad-hoc (macOS will ask for the permissions again)}"

codesign --verify --deep --strict "$STAGE"
if [[ $MODE != install ]]; then
  echo "Staged: $STAGE"
  exit 0
fi
mkdir -p "$HOME/Applications"
# Keep the existing app until its replacement has passed signature verification.
if [[ -e "$APP" || -L "$APP" ]]; then
  if [[ -L "$APP" || "$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")" != "it.frabatx.notchscribe" ]]; then
    echo "Unexpected item at $APP. Leaving it in place." >&2
    exit 1
  fi
  PREVIOUS="$(mktemp -d "$HOME/Applications/.notchscribe.XXXXXX")"
  mv "$APP" "$PREVIOUS/Notchscribe.app"
  if ! mv "$STAGE" "$APP"; then
    mv "$PREVIOUS/Notchscribe.app" "$APP"
    rmdir "$PREVIOUS"
    exit 1
  fi
  rm -rf "$PREVIOUS"
else
  mv "$STAGE" "$APP"
fi
rmdir "$(dirname "$STAGE")"
echo "Installed: $APP"
# The widget in the gallery ("Edit Widgets…"): macOS finds it through the app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
pluginkit -a "$APP/Contents/PlugIns/NotchscribeWidget.appex"
