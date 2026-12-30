#!/bin/sh
# Build a separate, locally signed preview. Never install it or stop the Mac app.
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -sm)" != "Darwin arm64" ]; then
    echo "This bundle requires Apple Silicon and macOS 26." >&2
    exit 1
fi
project=src/desktop/app
mkdir -p tmp
work=$(mktemp -d "$PWD/tmp/desktop-XXXXXXXX")
app="$work/Notchscribe Desktop.app"
bin="$app/Contents/MacOS"
assets="$app/Contents/Resources"
mkdir -p "$bin" "$assets"

# Keep the platform-specific dependency lock and intermediates separate from normal builds.
dotnet restore "$project" --locked-mode
dotnet publish "$project" -c Release -r osx-arm64 --self-contained true \
    -p:PublishSingleFile=true -p:EnableSingleFileAnalyzer=false -p:DebugType=None \
    -p:DebugSymbols=false -p:NuGetLockFilePath="$work/macos.lock.json" \
    -p:BaseIntermediateOutputPath="$work/obj/" -p:BaseOutputPath="$work/bin/" \
    -o "$work/publish"
cp "$work/publish/Notchscribe.Desktop" "$work/publish/notchscribe-desktop-core" "$work/publish/notchscribe-engine" "$bin/"
for file in "$work/publish/"*.dylib; do
    # The Windows speech adapter is exercised in development builds only on Mac.
    case "${file##*/}" in libonnxruntime*.dylib|libsherpa-onnx*.dylib) continue ;; esac
    cp "$file" "$bin/"
done
cp "$project/platform/Info.plist" "$app/Contents/"
version=$(dotnet msbuild "$project/Notchscribe.Desktop.csproj" -getProperty:VersionPrefix)
test "$version" = "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" || {
    echo "Desktop and macOS versions differ." >&2
    exit 1
}
mkdir "$assets/licenses"
cp LICENSE.md "$assets/licenses/notchscribe.md"
cp .build/checkouts/FluidAudio/LICENSE "$assets/licenses/FluidAudio.txt"
cp -R .build/checkouts/FluidAudio/ThirdPartyLicenses "$assets/licenses/"

cp -R plugin "$assets/plugin"
find "$assets/plugin" -name __pycache__ -type d -prune -exec rm -rf {} +
cp "$project/fonts/poppins/OFL.txt" "$assets/Poppins-OFL.txt"
# Render only synthetic content and generate the icon from the shared drawing.
"$work/publish/Notchscribe.Desktop" --render "$work/previews"
iconutil -c icns "$work/previews/Studio.iconset" -o "$assets/Studio.icns"
identity=${NOTCHSCRIBE_SIGN_IDENTITY:--}
for file in "$bin/"*.dylib "$bin/notchscribe-desktop-core" "$bin/notchscribe-engine"; do
    codesign --force --sign "$identity" "$file"
done
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
"$bin/Notchscribe.Desktop" --test-updates
"$bin/Notchscribe.Desktop" --test-placement
"$bin/Notchscribe.Desktop" --test-transcript
printf '%s\n' "$app"
