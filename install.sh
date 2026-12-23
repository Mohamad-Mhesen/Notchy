#!/bin/bash
# يبني Notchy، يحطه بـ /Applications، ويشغّله دايماً (مع تسجيل الدخول، ويرجع لحاله إذا وقع).
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

AGENT="$HOME/Library/LaunchAgents/com.local.notchy.plist"
DOMAIN="gui/$(id -u)"

# وقّف النسخة الحالية (لازم نشيل الـ agent أول، وإلا بيرجّعها)
launchctl bootout "$DOMAIN/com.local.notchy" 2>/dev/null || true
pkill -x Notchy 2>/dev/null || true
sleep 0.5

rm -rf /Applications/Notchy.app
cp -R build/Notchy.app /Applications/Notchy.app

mkdir -p "$HOME/Library/LaunchAgents"
cp Resources/com.local.notchy.plist "$AGENT"
launchctl bootstrap "$DOMAIN" "$AGENT"

echo "✅ Notchy installed in /Applications and running (always on)"
