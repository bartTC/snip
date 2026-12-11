#!/bin/sh
# Builds build/Snip.app (release binary, icon, Info.plist).
set -e
cd "$(dirname "$0")/.."
swift build -c release >&2
app=build/Snip.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Snip "$app/Contents/MacOS/Snip"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app" >/dev/null 2>&1 || true
echo "$app"
