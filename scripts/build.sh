#!/bin/bash
# Builds a universal, ad-hoc signed "dist/OpenLookAway.app" and dist/OpenLookAway.zip.
# Usage: scripts/build.sh (version from the latest v* tag), or VERSION=1.2.3 scripts/build.sh
# Builds against the newest installed macOS SDK. To use a different one, set SDKROOT to its path.
set -euo pipefail
cd "$(dirname "$0")/.."
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
echo "Using SDK $(xcrun --sdk "$SDKROOT" --show-sdk-version 2>/dev/null || basename "$SDKROOT") at $SDKROOT" >&2
# Default to the newest git tag (v1.2.3 -> 1.2.3) so local builds aren't older than the latest release.
tag="$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)"
VERSION="${VERSION:-${tag:-v0.0.0-dev}}"
VERSION="${VERSION#v}"
APP="dist/OpenLookAway.app"

# One universal build with SwiftPM's default build system. The linker gets the SDK
# as -isysroot because the build system doesn't pass SDKROOT on, and without it the
# binary records macOS 14 as its SDK, which makes macOS treat it as an older app.
args=(--package-path app -c release --arch arm64 --arch x86_64
      -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDKROOT")
swift build "${args[@]}"
bin="$(swift build "${args[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$bin/OpenLookAway" "$APP/Contents/MacOS/OpenLookAway"
cp app/AppIcon.icns site/assets/wall-blue.jpg "$APP/Contents/Resources/"
cp app/Sounds/*.m4a "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>OpenLookAway</string>
  <key>CFBundleDisplayName</key><string>OpenLookAway</string>
  <key>CFBundleIdentifier</key><string>com.yoelgal.openlookaway</string>
  <key>CFBundleExecutable</key><string>OpenLookAway</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.healthcare-fitness</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with SIGN_IDENTITY or a local "OpenLookAway Dev" certificate when available so macOS
# preserves Screen Recording permission across rebuilds; fall back to ad-hoc signing otherwise.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(OpenLookAway Dev\)".*/\1/p' | head -1)}"
codesign --force --sign "${IDENTITY:--}" "$APP"
(cd dist && ditto -c -k --keepParent "OpenLookAway.app" OpenLookAway.zip)
echo "Built $APP ($VERSION)"
