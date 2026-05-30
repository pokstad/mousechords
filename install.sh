#!/bin/bash
# install.sh — build MouseChords and load it as a LaunchAgent.
# Run with: bash install.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin/mousechords
PLIST_SRC="$HERE/com.pokstad.mousechords.plist"
PLIST_DST="$HOME/Library/LaunchAgents/com.pokstad.mousechords.plist"
LABEL=com.pokstad.mousechords

mkdir -p tmp
echo "==> compiling MouseChords.swift -> tmp/mousechords"
swiftc -O MouseChords.swift -o tmp/mousechords

echo "==> installing binary -> $BIN  (will sudo)"
sudo install -m 755 tmp/mousechords "$BIN"

CONFIG_SRC="$HERE/mousey.json"
CONFIG_DST="$HOME/.mousey.json"
if [ ! -f "$CONFIG_DST" ]; then
    echo "==> installing starter config -> $CONFIG_DST"
    cp "$CONFIG_SRC" "$CONFIG_DST"
else
    echo "==> skipping config install (already exists at $CONFIG_DST)"
fi

echo "==> installing LaunchAgent plist -> $PLIST_DST"
mkdir -p "$HOME/Library/LaunchAgents"
cp "$PLIST_SRC" "$PLIST_DST"

# bootout is allowed to fail (agent might not be loaded yet)
launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID" "$PLIST_DST"
launchctl enable    "gui/$UID/$LABEL"
launchctl kickstart -k "gui/$UID/$LABEL"

open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

cat <<EOF

Installed. Grant Accessibility permission to $BIN in the Settings pane that just opened.

Logs:
  tail -f /tmp/mousechords.out.log /tmp/mousechords.err.log

Uninstall:
  launchctl bootout gui/\$UID/$LABEL
  rm "$PLIST_DST" "$BIN"
EOF
