#!/bin/bash
# =============================================================================
# install.sh — sets up watch-beelink.sh on the MAC MINI. Safe to rerun.
# Run as christopher, NOT with sudo (it asks for your password when needed):
#   bash ~/beelink-watch/install.sh
# =============================================================================
set -eu

DIR="$HOME/beelink-watch"
LABEL=local.beelink-watch
PLIST="/Library/LaunchDaemons/$LABEL.plist"

[ "$(uname)" = Darwin ] || { echo "This is for the Mac Mini. You're on another machine."; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo."; exit 1; }
[ -f "$DIR/watch-beelink.sh" ] || { echo "Can't find $DIR/watch-beelink.sh"; exit 1; }
chmod 755 "$DIR/watch-beelink.sh"

# A random topic name. On ntfy.sh, knowing the name is all it takes to read
# the alerts, so it stays in this file and out of git.
if [ ! -f "$DIR/topic.env" ]; then
  echo "TOPIC=beelink-$(openssl rand -hex 10)" > "$DIR/topic.env"
  chmod 600 "$DIR/topic.env"
fi
. "$DIR/topic.env"

# A LaunchDaemon is macOS's version of a cron job. It starts with the Mini,
# even before anyone logs in, and runs the check every 300 seconds.
sudo tee "$PLIST" >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>UserName</key><string>$(id -un)</string>
  <key>EnvironmentVariables</key><dict><key>HOME</key><string>$HOME</string></dict>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DIR/watch-beelink.sh</string></array>
  <key>StartInterval</key><integer>300</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$DIR/last-check.log</string>
  <key>StandardErrorPath</key><string>$DIR/last-check.log</string>
</dict>
</plist>
EOF
sudo chown root:wheel "$PLIST"
sudo chmod 644 "$PLIST"
plutil -lint "$PLIST"

sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sleep 1
sudo launchctl bootstrap system "$PLIST"

echo
echo "Installed. In the ntfy app on your phone, subscribe to this topic on ntfy.sh:"
echo
echo "    $TOPIC"
echo
