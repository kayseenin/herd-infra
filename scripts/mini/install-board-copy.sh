#!/bin/bash
# =============================================================================
# install-board-copy.sh: keeps a copy of the My 2027 board on the MAC MINI.
# Safe to rerun. Run as christopher, NOT with sudo.
#
# Why: Claude's Sunday review can't reach the Beelink, but it can read a file
# on the Mini. Every hour this fetches the board over Tailscale. It only reads,
# so it can't change the board. If the Beelink is off or sends something
# broken, the last good copy stays.
#
#   The copy:  ~/claude-tasks/my-2027-board.json
#   The log:   ~/board-copy/board-copy.log  (only written when something fails)
# =============================================================================
set -eu

DIR="$HOME/board-copy"
OUT="$HOME/claude-tasks"
LABEL=local.board-copy
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

[ "$(uname)" = Darwin ] || { echo "This is for the Mac Mini. You're on another machine."; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo."; exit 1; }
command -v jq >/dev/null || { echo "jq is missing (it comes with macOS 15 and later). Nothing was installed."; exit 1; }
mkdir -p "$DIR" "$OUT" "$HOME/Library/LaunchAgents"
chmod 700 "$DIR" "$OUT"          # the board is personal: only this user can read it

cat > "$DIR/copy-board.sh" <<'EOF'
#!/bin/bash
# Fetches the My 2027 board from the Beelink. Runs at login and every hour.
set -u
umask 077                        # new files are readable by this user only
# since=0 asks for everything. (/api/board is a short version made for other
# assistants: it leaves out finished steps, finished projects and notes.)
URL="${BOARD_URL:-https://moose-eq.tail915b56.ts.net:8027/api/changes?since=0}"
COPY="$HOME/claude-tasks/my-2027-board.json"
LOG="$HOME/board-copy/board-copy.log"
RAW="$HOME/board-copy/raw.json"
NEW="$HOME/claude-tasks/.my-2027-board.new"

fail() {
  echo "$(date '+%F %T') $1. Kept the last good copy." | tee -a "$LOG"
  rm -f "$RAW" "$NEW"
  exit 1
}

# Right after a power cut the network may need a moment, so try a few times.
curl -fsS --max-time 20 --retry 4 --retry-delay 15 --retry-all-errors -o "$RAW" "$URL" 2>/dev/null \
  || fail "Couldn't reach the board"

# Every project has a list of steps. No projects means this isn't a real board.
count=$(jq '[.. | objects | select(has("steps"))] | length' "$RAW" 2>/dev/null) \
  || fail "The answer wasn't readable"
[ "${count:-0}" -gt 0 ] \
  || fail "No projects in the answer (it holds: $(jq -c 'if type=="object" then keys else type end' "$RAW" | cut -c1-120))"

# Add when it was fetched, then swap it in with one move, so nobody ever
# reads a half-written file.
jq --arg at "$(date '+%Y-%m-%dT%H:%M:%S%z')" --argjson n "$count" \
  '{fetchedAt: $at, source: "Beelink (moose-eq), the main copy", projectCount: $n, board: .}' \
  "$RAW" > "$NEW" && mv "$NEW" "$COPY" || fail "Couldn't save the copy"
rm -f "$RAW"
echo "Copied $count projects to $COPY"
EOF

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DIR/copy-board.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>3600</integer>
</dict>
</plist>
EOF
plutil -lint "$PLIST"

# Try it once before scheduling it, so a problem shows up now.
echo "Fetching the board once to test it..."
bash "$DIR/copy-board.sh" || { echo "Not scheduled. Fix the problem above, then run this again."; exit 1; }

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo
echo "Installed. It runs every hour and at login."
