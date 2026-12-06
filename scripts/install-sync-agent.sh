#!/bin/sh
# Keep "LimitBar Sync" running: a per-user LaunchAgent that starts it at login and restarts it whenever it exits.
# Usage: scripts/install-sync-agent.sh [--uninstall]
set -eu

label=local.limitbar.sync.agent
app="${LIMITBAR_SYNC_APP:-/Applications/LimitBar Sync.app}"
bin="$app/Contents/MacOS/LimitBarSync"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/LimitBarSync.log"
domain="gui/$(id -u)"

launchctl bootout "$domain/$label" 2>/dev/null || true
if [ "${1:-}" = "--uninstall" ]; then
    rm -f "$plist"
    echo "removed $label"
    exit 0
fi
[ -x "$bin" ] || { echo "not found: $bin" >&2; exit 1; }

# A copy started by hand would publish alongside the supervised one.
pkill -x LimitBarSync 2>/dev/null || true

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$label</string>
    <key>ProgramArguments</key><array><string>$bin</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>30</integer>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardErrorPath</key><string>$log</string>
</dict>
</plist>
EOF
plutil -lint "$plist" >/dev/null
launchctl bootstrap "$domain" "$plist"
echo "installed $label -> $bin (log: $log)"
