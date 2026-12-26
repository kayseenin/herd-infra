#!/usr/bin/env bash
# =============================================================================
# beszel-setup.sh: makes the keys and settings Beszel needs, once.
# Safe to rerun: it only creates what's missing. setup.sh runs it for you.
#
# Everything lands in data/beszel (never in git, backed up nightly):
#   hub.env          first sign-in for the website
#   hub/config.yml   the list of machines, with a token for each
#   hub/id_ed25519   the key that proves to the agents it's really your hub
#   agent.env        settings for the Beelink's agent
#   mini.env         settings for the Mini's agent (its installer copies this)
# =============================================================================
set -euo pipefail
umask 077      # everything made here is readable by you only

REPO_DIR="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
DIR="${BESZEL_DIR:-$REPO_DIR/data/beszel}"
HUB=https://moose-eq.tail915b56.ts.net:8085
mkdir -p "$DIR/hub" "$DIR/agent"

if [[ ! -f "$DIR/hub.env" ]]; then
  printf 'USER_EMAIL=moose@moose-eq.lan\nUSER_PASSWORD=%s\n' "$(openssl rand -hex 16)" > "$DIR/hub.env"
fi

[[ -f "$DIR/hub/id_ed25519" ]] || ssh-keygen -q -t ed25519 -N "" -C beszel-hub -f "$DIR/hub/id_ed25519"
KEY="$(ssh-keygen -y -f "$DIR/hub/id_ed25519" | cut -d' ' -f1,2)"

if [[ ! -f "$DIR/hub/config.yml" ]]; then
  cat > "$DIR/hub/config.yml" <<EOF
# The machines Beszel watches. Removing one here deletes its history.
systems:
  - name: Beelink
    host: moose-eq
    token: $(cat /proc/sys/kernel/random/uuid)
  - name: Mac Mini
    host: mac-mini
    token: $(cat /proc/sys/kernel/random/uuid)
EOF
fi

# The token on the lines after "name: <machine>"
token_for() { awk -v want="name: $1" 'index($0, want) {found=1} found && $1 == "token:" {print $2; exit}' "$DIR/hub/config.yml"; }

agent_env() {  # file, machine, hub address
  local token; token="$(token_for "$2")"
  [[ -n "$token" ]] || { echo "No token for $2 in $DIR/hub/config.yml"; exit 1; }
  printf 'HUB_URL=%s\nTOKEN=%s\nKEY="%s"\n' "$3" "$token" "$KEY" > "$DIR/$1"
}
agent_env agent.env "Beelink"  http://127.0.0.1:8085
agent_env mini.env  "Mac Mini" "$HUB"
echo "ok"
