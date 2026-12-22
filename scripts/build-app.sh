#!/bin/bash
# Builds BlueClipboard.app. Optional settings, given as environment variables:
#   VERSION            version number (default 1.0.0)
#   UNIVERSAL=1        build for both Apple silicon and Intel
#   OUT_DIR            output folder (default build)
#   CODESIGN_IDENTITY  signing certificate (default: ad hoc)
set -euo pipefail
cd "$(dirname "$0")/.."
version="${VERSION:-1.0.0}"
out="${OUT_DIR:-build}"
flags=(-c release)
if [ "${UNIVERSAL:-}" = 1 ]; then flags+=(--arch arm64 --arch x86_64); fi
swift build "${flags[@]}" --product BlueClipboard
app="$out/BlueClipboard.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${flags[@]}" --show-bin-path)/BlueClipboard" "$app/Contents/MacOS/"
# SwiftPM records the minimum macOS version as the SDK version. macOS then shows standard controls
# in their old style, without Liquid Glass, so record the SDK that was really used.
binary="$app/Contents/MacOS/BlueClipboard"
vtool -set-build-version macos 14.0 "$(xcrun --show-sdk-version)" -replace -output "$binary" "$binary" 2>/dev/null
if [ ! -f "$out/AppIcon.icns" ]; then
  swift scripts/make-icon.swift "$out/AppIcon.iconset"
  iconutil -c icns "$out/AppIcon.iconset" -o "$out/AppIcon.icns"
fi
cp "$out/AppIcon.icns" "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.blueclipboard.app</string>
  <key>CFBundleName</key><string>BlueClipboard</string>
  <key>CFBundleExecutable</key><string>BlueClipboard</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Signs with a local identity if CODESIGN_IDENTITY is set. Otherwise the signature is ad hoc,
# and macOS asks for Accessibility access again after each rebuild.
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
