#!/bin/bash
# =============================================================================
# install-beszel-agent.sh: sets up the Beszel agent on the MAC MINI, so the
# Machines page in Glance can show it. Safe to rerun (also how you update it:
# change VERSION and SHA256 together).
# Run as christopher, NOT with sudo (it asks for your password when needed).
#
# The agent only sends numbers to the Beelink. It opens no port on the Mini.
# =============================================================================
set -eu

VERSION=0.21.2      # keep the same as stacks/beszel/compose.yaml
SHA256=34de4108db8e9d9f30094d4c887e8b46d33444709abff09bd2c7d83bc17ff385
FILE=beszel-agent_darwin_arm64.tar.gz

DIR="$HOME/beszel-agent"
LABEL=local.beszel-agent
PLIST="/Library/LaunchDaemons/$LABEL.plist"

[ "$(uname)" = Darwin ] || { echo "This is for the Mac Mini. You're on another machine."; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo."; exit 1; }
mkdir -p "$DIR/data"
chmod 700 "$DIR"

echo "==> Getting this machine's settings from the Beelink"
(umask 077; ssh moose@moose-eq cat homelab/data/beszel/mini.env > "$DIR/agent.env.new")
grep -q '^TOKEN=' "$DIR/agent.env.new" || { echo "Didn't get the settings. Run setup.sh on the Beelink first."; exit 1; }
mv "$DIR/agent.env.new" "$DIR/agent.env"

echo "==> Downloading the agent and checking it's the real one"
curl -fsSL -o "$DIR/$FILE" "https://github.com/henrygd/beszel/releases/download/v$VERSION/$FILE"
echo "$SHA256  $DIR/$FILE" | shasum -a 256 -c -
tar -xzf "$DIR/$FILE" -C "$DIR" beszel-agent
rm "$DIR/$FILE"

# Loads the settings, then becomes the agent.
cat > "$DIR/run.sh" <<'EOF'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
set -a
. ./agent.env
DISABLE_SSH=true
NICS='en*'                # real network ports only, so tailnet traffic isn't counted twice
DATA_DIR="$PWD/data"
set +a
exec ./beszel-agent
EOF
chmod 755 "$DIR/run.sh"

echo "==> Starting it, now and at every boot (your Mac password)"
sudo tee "$PLIST" >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>UserName</key><string>$(id -un)</string>
  <key>EnvironmentVariables</key><dict><key>HOME</key><string>$HOME</string></dict>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DIR/run.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>$DIR/agent.log</string>
  <key>StandardErrorPath</key><string>$DIR/agent.log</string>
</dict>
</plist>
EOF
sudo chown root:wheel "$PLIST"
sudo chmod 644 "$PLIST"
plutil -lint "$PLIST"
: > "$DIR/agent.log"
sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sleep 1
sudo launchctl bootstrap system "$PLIST"

sleep 10
echo
if grep -q "WebSocket connected" "$DIR/agent.log"; then
  echo "Connected. The Mini shows up on the Machines page within two minutes."
else
  echo "Not connected yet. The last lines of its log:"
  tail -5 "$DIR/agent.log"
fi
