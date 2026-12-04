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

# Build each slice separately and ask SwiftPM for its product directory.
build_slice() {
    local arch="$1"
    local args=(--package-path app -c release --build-system native --triple "${arch}-apple-macosx14.0")
    swift build "${args[@]}" >&2 || return $?
    swift build "${args[@]}" --show-bin-path
}

arm_bin="$(build_slice arm64)"
intel_bin="$(build_slice x86_64)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$arm_bin/OpenLookAway" "$intel_bin/OpenLookAway" -output "$APP/Contents/MacOS/OpenLookAway"
cp app/AppIcon.icns site/assets/wall-blue.jpg "$APP/Contents/Resources/"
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

# Ad-hoc signature: required to run on Apple Silicon. No Apple Developer account needed.
codesign --force --sign - "$APP"
(cd dist && ditto -c -k --keepParent "OpenLookAway.app" OpenLookAway.zip)
echo "Built $APP ($VERSION)"
