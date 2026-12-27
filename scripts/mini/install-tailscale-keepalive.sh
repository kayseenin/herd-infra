#!/bin/bash
# =============================================================================
# install-tailscale-keepalive.sh: keeps Tailscale connected on the MAC MINI.
# Safe to rerun. Run as christopher, NOT with sudo.
#
# Why: after a power cut, the Mini starts and logs in by itself, but Tailscale
# opens switched off, so nothing can reach the Mini (Dec 27, 2026).
# This checks at login and every 2 minutes, and reconnects it.
#
# It also means Tailscale comes back within 2 minutes if you switch it off.
# =============================================================================
set -eu

DIR="$HOME/tailscale-keepalive"
LABEL=local.tailscale-keepalive
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

[ "$(uname)" = Darwin ] || { echo "This is for the Mac Mini. You're on another machine."; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo."; exit 1; }
mkdir -p "$DIR" "$HOME/Library/LaunchAgents"

cat > "$DIR/keepalive.sh" <<'EOF'
#!/bin/sh
# Keeps Tailscale open and connected. Runs at login and every 2 minutes.
export TAILSCALE_BE_CLI=1   # act as the command-line tool, not the app
TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
LOG=$HOME/tailscale-keepalive/keepalive.log
say() { echo "$(date '+%F %T') $1" >> "$LOG"; }

if ! pgrep -xq Tailscale; then
  say "app not running: opening it"
  open -ga Tailscale
  exit 0
fi

status=$("$TS" status --json --peers=false 2>/dev/null)
state=$(echo "$status" | sed -n 's/.*"BackendState": "\([A-Za-z]*\)".*/\1/p' | head -1)
online=$(echo "$status" | sed -n 's/.*"Online": \([a-z]*\).*/\1/p' | head -1)

if [ "$state" = "Stopped" ]; then
  say "switched off: connecting"
  "$TS" up >> "$LOG" 2>&1
elif [ "$state" = "Running" ] && [ "$online" = "false" ]; then
  # Only reset the connection if the internet itself works
  if curl -s -o /dev/null --max-time 5 https://controlplane.tailscale.com/; then
    say "on but offline: reconnecting"
    "$TS" down >> "$LOG" 2>&1
    "$TS" up >> "$LOG" 2>&1
  else
    say "no internet: waiting"
  fi
elif [ "$state" != "Running" ]; then
  say "state is '${state:-unknown}': waiting"
fi
EOF

# A LaunchAgent, not a LaunchDaemon like the other two jobs: the Tailscale app
# only runs inside a logged-in session, so this has to as well.
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/sh</string><string>$DIR/keepalive.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>120</integer>
</dict>
</plist>
EOF
plutil -lint "$PLIST"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo
echo "Installed. It only writes to $DIR/keepalive.log when it has to step in."
