#!/bin/bash
# Builds Notchy, installs it in /Applications and keeps it running (starts at login, restarts after a crash).
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

AGENT="$HOME/Library/LaunchAgents/com.local.notchy.plist"
DOMAIN="gui/$(id -u)"

# Stop the running copy (remove the agent first, otherwise it restarts the app)
launchctl bootout "$DOMAIN/com.local.notchy" 2>/dev/null || true
pkill -x Notchy 2>/dev/null || true
sleep 0.5

rm -rf /Applications/Notchy.app
cp -R build/Notchy.app /Applications/Notchy.app

mkdir -p "$HOME/Library/LaunchAgents"
cp Resources/com.local.notchy.plist "$AGENT"
launchctl bootstrap "$DOMAIN" "$AGENT"

echo "✅ Notchy installed in /Applications and running (always on)"
