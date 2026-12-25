#!/bin/bash
# Builds build/Flit.app. Signs with your Apple Development certificate if you have one,
# so macOS keeps the permissions you granted when you rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
# CI sets BUILD_NUMBER, so each release gets its own version: 1.0.1, 1.0.2 and so on.
version="1.0${BUILD_NUMBER:+.$BUILD_NUMBER}"
# Stamp the current SDK version. Without this SwiftPM records the minimum macOS version instead,
# and macOS falls back to its old look: no blur, no Liquid Glass controls.
sdk="$(xcrun --sdk macosx --show-sdk-version)"
flags=(-c release -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk")
# SELFTEST=1 adds a check that presses the real shortcuts on this Mac. Never ship that build.
if [ -n "${SELFTEST:-}" ]; then flags+=(-Xswiftc -DFLIT_SELFTEST --scratch-path .build-selftest); fi
swift build "${flags[@]}" --product Flit
swift build "${flags[@]}" --product FlitSettings
bin="$(swift build "${flags[@]}" --show-bin-path)"
app="build/Flit.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Flit" "$bin/FlitSettings" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/Flit" "$app/Contents/MacOS/FlitSettings"
if [ ! -f build/Flit.icns ] || [ scripts/icon.swift -nt build/Flit.icns ]; then
    swift scripts/icon.swift build/Flit.iconset
    iconutil -c icns build/Flit.iconset -o build/Flit.icns
    rm -rf build/Flit.iconset
fi
cp build/Flit.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.flit.switcher</string>
<key>CFBundleName</key><string>Flit</string>
<key>CFBundleExecutable</key><string>Flit</string>
<key>CFBundleIconFile</key><string>Flit</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER:-1}</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
identity="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/{print $2; exit}')}"
sign=(codesign --force --options runtime --sign "${identity:--}")
if [ -n "${TIMESTAMP:-}" ]; then sign+=(--timestamp); fi
"${sign[@]}" "$app/Contents/MacOS/FlitSettings"
"${sign[@]}" "$app"
codesign --verify --strict "$app"
echo "Built $app ($(du -sh "$app" | cut -f1 | tr -d ' '))"
