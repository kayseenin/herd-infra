#!/bin/bash
# =============================================================================
# watch-beelink.sh — runs on the MAC MINI every 5 minutes
#
# Uptime Kuma and ntfy both live on the Beelink, so they can't tell you when
# the Beelink itself is down. This does, from the Mini, through the public
# ntfy.sh service (a path that doesn't touch the Beelink at all).
#
# Two misses in a row before it alerts, so a quick reboot stays quiet.
# One alert when it goes down, one when it's back.
#
# Can't catch: the whole case losing power or internet (the Mini is in there
# too, so it can't send anything either).
# =============================================================================
set -u

DIR="$HOME/beelink-watch"
HOST="${HOST:-moose-eq.tail915b56.ts.net}"
ALERT_BASE="${ALERT_BASE:-https://ntfy.sh}"
STATE="$DIR/state"
. "$DIR/topic.env"        # TOPIC=... (private, never in git)

up() { curl -fsS -m 15 -o /dev/null "$1" 2>/dev/null; }

send() {  # title, message, tag
  curl -fsS -m 20 -o /dev/null -H "Title: $1" -H "Priority: high" -H "Tags: $3" \
    -d "$2" "$ALERT_BASE/$TOPIC"
}

# --- Look --------------------------------------------------------------------
kuma=ok; up "https://$HOST:3001/" || kuma=down
ntfy=ok; up "https://$HOST:2586/v1/health" || ntfy=down

problem=""
if [ $kuma = down ] && [ $ntfy = down ]; then
  problem="The Mini can't reach the Beelink. It may be off, frozen, or off the network."
elif [ $ntfy = down ]; then
  problem="The Beelink is up, but ntfy isn't answering, so its phone alerts won't arrive."
elif [ $kuma = down ]; then
  problem="The Beelink is up, but Uptime Kuma isn't answering, so nothing is being watched."
fi

# --- Remember and report -----------------------------------------------------
misses=0; told=no
[ -f "$STATE" ] && read -r misses told < "$STATE"

if [ -z "$problem" ]; then
  # If the "back" message can't be sent, stay in 'told' and try next time.
  if [ "$told" = yes ]; then send "Beelink is back" "Everything is answering again." white_check_mark && told=no; fi
  misses=0
  echo "$(date '+%F %T') ok"
else
  misses=$((misses + 1))
  if [ "$misses" -ge 2 ] && [ "$told" = no ]; then send "Beelink problem" "$problem" warning && told=yes; fi
  echo "$(date '+%F %T') miss $misses: $problem"
fi
echo "$misses $told" > "$STATE"
