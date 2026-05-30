#!/bin/bash
set -euo pipefail

LABEL=com.pokstad.mousechords
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN=/usr/local/bin/mousechords

launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true

[ -f "$PLIST" ] && rm "$PLIST"
sudo rm -f "$BIN"

echo "Uninstalled. Config (~/.mousey.json) was not removed."
