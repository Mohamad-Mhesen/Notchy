#!/bin/bash
# Builds Notchy.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/Notchy.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Notchy "$APP/Contents/MacOS/Notchy"
strip -S -x "$APP/Contents/MacOS/Notchy"   # drop debug symbols, which contain local paths
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force -s - "$APP" >/dev/null
echo "✅ $APP"
