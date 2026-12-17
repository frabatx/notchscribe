#!/bin/bash
# Makes the README's pictures and animations (docs/readme/) from an invented world: Sara Neri, the Alfa project,
# the guide's example call, a small board. The app runs from a temporary bundle of its own (another identifier, so it
# never meets the installed app) with a fake home (CFFIXED_USER_HOME): it never reads or writes the real settings,
# voices, board or recordings, and nothing appears on screen.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-docs/readme}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
swift build -c release --product Notchscribe
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Showcase.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$WORK/home"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp .build/release/Notchscribe "$APP/Contents/MacOS/Notchscribe"
cp -R resources/example "$APP/Contents/Resources/example"
cp -R plugin "$APP/Contents/Resources/plugin"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>it.frabatx.notchscribe.showcase</string>
    <key>CFBundleName</key><string>Showcase</string>
    <key>CFBundleExecutable</key><string>Notchscribe</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1
# The variables that point the app and the engine somewhere else (NOTCHSCRIBE_VOICES to a voice library,
# NOTCHSCRIBE_TASKS to a board…) would win over the fake home: none of them reaches the showcase. Nor do the
# assistants' own folders (CLAUDE_CONFIG_DIR, CODEX_HOME), which would lead outside it too.
for name in $(compgen -e); do
    case "$name" in NOTCHSCRIBE_*|CLAUDE_CONFIG_DIR|CODEX_HOME) unset "$name" ;; esac
done
# HOME too: the commands the app runs (claude, codex) must not see the real settings either
HOME="$WORK/home" CFFIXED_USER_HOME="$WORK/home" "$APP/Contents/MacOS/Notchscribe" --showcase "$OUT" "$APP/Contents/Resources/example"
# The cover is drawn at twice its size: half is plenty for a README, and a quarter of the weight
sips -Z 1720 "$OUT/cover.png" >/dev/null
echo "Pictures in $OUT"
