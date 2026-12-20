#!/usr/bin/env bash
# =============================================================================
# setup.sh — rebuild moose-eq (Beelink) from a fresh Linux Mint install
#
# What it does, in order:
#   1. Base packages (curl, git, ufw)
#   2. Tailscale + Tailscale SSH
#   3. Firewall: deny everything incoming except Tailscale
#   4. Docker Engine + Compose (via scripts/install-docker.sh)
#   5. ~/homelab folder layout
#   6. Dockge, published to the tailnet only
#
# Safe to rerun: every step checks first and skips what's already done.
#
# NOT covered (hardware-specific, see docs/REBUILD.md):
#   - RustDesk + the EDID headless-display fix
#   - Timeshift schedule
#   - The GitHub deploy key (needed to push, not to clone)
#
# Usage (as moose, NOT with sudo — it asks for sudo when it needs it):
#   git clone https://github.com/kayseenin/herd-infra.git ~/homelab
#   cd ~/homelab && ./scripts/setup.sh
# =============================================================================

# Stop on any error (-e), on unset variables (-u), and on failures inside
# pipes (-o pipefail). A rebuild script should stop loudly, not limp on.
set -euo pipefail

# --- Settings you might change ---------------------------------------------
DOCKGE_PORT=5001            # must match the port in infra/dockge/compose.yaml
TAILSCALE_UDP_PORT=41641    # Tailscale's port for direct (non-relayed) connections

# Work out where the repo is from where this script lives (scripts/ -> repo root),
# so it works no matter which folder you run it from.
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- Small helpers -----------------------------------------------------------
step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }   # blue heading
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }      # green check
skip() { printf '    \033[90m- %s (already done)\033[0m\n' "$*"; }

# --- Safety checks -----------------------------------------------------------
if [[ $EUID -eq 0 ]]; then
  echo "Run this as moose, not with sudo. It will ask for sudo when needed."
  exit 1
fi

if [[ ! -f "$REPO_DIR/infra/dockge/compose.yaml" ]]; then
  echo "Can't find infra/dockge/compose.yaml under $REPO_DIR."
  echo "Run this from inside the cloned herd-infra repo."
  exit 1
fi

# Ask for the sudo password once, up front, instead of in the middle.
sudo -v

# =============================================================================
step "1/6  Base packages"
# =============================================================================
sudo apt-get update -qq
sudo apt-get install -y -qq curl git ufw
ok "curl, git, ufw installed"

# =============================================================================
step "2/6  Tailscale"
# =============================================================================
if command -v tailscale >/dev/null 2>&1; then
  skip "Tailscale installed"
else
  # Tailscale's official installer: adds their apt repo and installs the package.
  curl -fsSL https://tailscale.com/install.sh | sh
  ok "Tailscale installed"
fi

# 'tailscale status' succeeds only when this machine is logged in to the tailnet.
if tailscale status >/dev/null 2>&1; then
  skip "Logged in to tailnet"
  # Make sure Tailscale SSH is on (after the last reinstall it wasn't, and
  # SSH was refused until this ran).
  sudo tailscale set --ssh
  ok "Tailscale SSH on"
else
  echo "    A login link will appear below. Open it in a browser and sign in."
  sudo tailscale up --ssh --hostname=moose-eq
  ok "Logged in, Tailscale SSH on"
fi

# =============================================================================
step "3/6  Firewall (ufw): Tailscale only"
# =============================================================================
# Order matters: add the 'allow' rules BEFORE turning ufw on, so an SSH
# session over Tailscale doesn't cut itself off.
sudo ufw default deny incoming  >/dev/null
sudo ufw default allow outgoing >/dev/null
sudo ufw allow in on tailscale0 >/dev/null          # anything arriving over Tailscale
sudo ufw allow "${TAILSCALE_UDP_PORT}/udp" >/dev/null  # lets Tailscale connect directly instead of via relay
# --force skips the "this may disrupt SSH, continue? (y|n)" prompt.
sudo ufw --force enable >/dev/null
ok "ufw on: deny incoming, allow tailscale0 + ${TAILSCALE_UDP_PORT}/udp"
echo "    Reminder: Docker-published ports BYPASS ufw. Always bind containers"
echo "    to 127.0.0.1 and share them with 'tailscale serve'."

# =============================================================================
step "4/6  Docker Engine + Compose"
# =============================================================================
if command -v docker >/dev/null 2>&1; then
  skip "Docker installed ($(docker --version 2>/dev/null | cut -d, -f1))"
else
  sudo bash "$REPO_DIR/scripts/install-docker.sh"
  ok "Docker installed"
fi

# Being in the 'docker' group lets moose run docker without sudo.
# (Takes effect at next login, so this script itself uses sudo for docker.)
if grep -qw docker <<< "$(id -nG "$USER")"; then
  skip "$USER in docker group"
else
  sudo usermod -aG docker "$USER"
  ok "$USER added to docker group (log out and back in for it to apply)"
fi

# =============================================================================
step "5/6  ~/homelab folder layout"
# =============================================================================
#   infra/   lab tools (Dockge)              -> in git
#   stacks/  apps Dockge manages             -> in git
#   data/    app data (the backup target)    -> NOT in git (.gitignore)
# Creating data/dockge ourselves means it's owned by moose, not root
# (Docker creates missing bind-mount folders as root).
mkdir -p "$REPO_DIR"/infra "$REPO_DIR"/stacks "$REPO_DIR"/data/dockge
ok "infra/, stacks/, data/ present in $REPO_DIR"

# =============================================================================
step "6/6  Dockge"
# =============================================================================
# 'up -d' starts it in the background. If it's already running with the same
# config, Docker leaves it alone, so this is safe to repeat.
sudo docker compose -f "$REPO_DIR/infra/dockge/compose.yaml" up -d
ok "Dockge container up"

# Share Dockge to the tailnet only, over HTTPS with a real certificate.
# Turn off later with:  tailscale serve --https=${DOCKGE_PORT} off
sudo tailscale serve --bg --https="${DOCKGE_PORT}" "http://127.0.0.1:${DOCKGE_PORT}" >/dev/null
TS_NAME="$(tailscale status --json 2>/dev/null | sed -n 's/.*"DNSName": *"\([^"]*\)\.".*/\1/p;' | awk 'NR==1')"
ok "Dockge at https://${TS_NAME:-moose-eq.<tailnet>.ts.net}:${DOCKGE_PORT}/"

# =============================================================================
step "Done"
# =============================================================================
echo "    Next by hand (see docs/REBUILD.md):"
echo "      - Timeshift schedule + a 'baseline' snapshot"
echo "      - RustDesk + EDID fix, if you want headless remote desktop"
echo "      - Deploy key, if this machine needs to push to GitHub"
echo "      - Restore ~/homelab/data from backup (once Backrest exists)"
