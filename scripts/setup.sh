#!/usr/bin/env bash
# =============================================================================
# setup.sh — rebuild moose-eq (Beelink) from a fresh Linux Mint install
#
# What it does, in order:
#   1. Base packages (curl, git, ufw, cron, restic)
#   2. Tailscale + Tailscale SSH
#   3. Firewall: deny everything incoming except Tailscale
#   4. Docker Engine + Compose (via scripts/install-docker.sh)
#   5. Checks that the app data is there. If not, it STOPS and tells you to
#      restore, so no app ever starts empty and gets in the way of a restore.
#   6. Every service, each shared to the tailnet only
#   7. Scheduled jobs (vault copy, backup health check)
#
# Safe to rerun: every step checks first and skips what's already done.
#
# On a new machine you run it twice, with the restore in between:
#   ./scripts/setup.sh  ->  ./scripts/restore-data.sh  ->  ./scripts/setup.sh
#
# NOT covered (see docs/REBUILD.md):
#   - RustDesk + the EDID headless-display fix
#   - Timeshift schedule
#   - The key for reaching the Mac Mini, and the GitHub deploy key
#
# Usage (as moose, NOT with sudo; it asks for sudo when it needs it):
#   git clone https://github.com/kayseenin/herd-infra.git ~/homelab
#   cd ~/homelab && ./scripts/setup.sh
#
#   ./scripts/setup.sh --fresh    start the apps with NO data (brand-new lab
#                                 only; for a rebuild, restore instead)
# =============================================================================

# Stop on any error (-e), on unset variables (-u), and on failures inside
# pipes (-o pipefail). A rebuild script should stop loudly, not limp on.
set -euo pipefail

# --- Settings you might change ---------------------------------------------
TAILNET_NAME=moose-eq.tail915b56.ts.net   # Vaultwarden and ntfy have this address in their compose files
MINI_IP=100.115.30.18       # the Mac Mini (backup target)
BACKUP_KEY="$HOME/.ssh/backup-to-mini"
TAILSCALE_UDP_PORT=41641    # Tailscale's port for direct (non-relayed) connections

# Work out where the repo is from where this script lives (scripts/ -> repo root),
# so it works no matter which folder you run it from.
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- Small helpers -----------------------------------------------------------
step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }   # blue heading
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }      # green check
skip() { printf '    \033[90m- %s (already done)\033[0m\n' "$*"; }

warn() { printf '    \033[33m! %s\033[0m\n' "$*"; }     # yellow warning

# start_service FOLDER TAILNET_PORT LOCAL_PORT
# Starts one compose file, then shares it to the tailnet over HTTPS.
# 'up -d' leaves a running container alone if nothing changed.
start_service() {
  sudo docker compose -f "$REPO_DIR/$1/compose.yaml" up -d
  sudo tailscale serve --bg --https="$2" "http://127.0.0.1:$3" >/dev/null
  ok "${1##*/} up at https://${TAILNET_NAME}:$2/"
}

# add_cron SCRIPT_NAME "FULL CRON LINE"
# Adds the job only if no line mentions that script yet, so reruns don't
# create duplicates. ('|| true' because an empty crontab counts as an error.)
add_cron() {
  local current
  current="$(crontab -l 2>/dev/null || true)"
  if grep -qF "$1" <<< "$current"; then
    skip "cron job for $1"
  else
    printf '%s\n' "${current:+$current$'\n'}$2" | crontab -
    ok "cron job added for $1"
  fi
}

FRESH=no
case "${1:-}" in
  "")      ;;
  --fresh) FRESH=yes ;;
  *)       echo "Unknown option: $1 (the only one is --fresh)"; exit 1 ;;
esac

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

# The compose files use full paths under /home/moose/homelab.
if [[ "$REPO_DIR" != /home/moose/homelab ]]; then
  echo "The repo must live at /home/moose/homelab (it's at $REPO_DIR)."
  exit 1
fi

# Ask for the sudo password once, up front, instead of in the middle.
sudo -v

# =============================================================================
step "1/7  Base packages"
# =============================================================================
sudo apt-get update -qq
sudo apt-get install -y -qq curl git ufw cron restic
ok "curl, git, ufw, cron, restic installed"

# =============================================================================
step "2/7  Tailscale"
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

# If the old Beelink is still listed in Tailscale, this one gets a different
# name (moose-eq-1) and the Vaultwarden and ntfy addresses won't work.
TS_NAME="$(tailscale status --json 2>/dev/null | sed -n 's/.*"DNSName": *"\([^"]*\)\.".*/\1/p' | awk 'NR==1')"
if [[ "$TS_NAME" == "$TAILNET_NAME" ]]; then
  ok "Tailnet name is $TS_NAME"
else
  warn "Tailnet name is '${TS_NAME:-unknown}', expected '$TAILNET_NAME'."
  echo "    In the Tailscale admin page, remove the old moose-eq and rename this"
  echo "    machine to moose-eq. Then run this script again."
  exit 1
fi

# =============================================================================
step "3/7  Firewall (ufw): Tailscale only"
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
step "4/7  Docker Engine + Compose"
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
step "5/7  App data"
# =============================================================================
#   infra/   lab tools          -> in git
#   stacks/  apps               -> in git
#   data/    app data           -> NOT in git; backed up to the Mac Mini
# The vault database is the marker: if it's there, the data is there.
if [[ -f "$REPO_DIR/data/vaultwarden/db.sqlite3" ]]; then
  ok "App data found"
elif [[ $FRESH == yes ]]; then
  warn "--fresh: starting the apps with no data"
else
  warn "No app data yet, so no apps were started."
  echo "    Rebuilding? Restore your data, then run this script again:"
  echo "      1. Set up the Mac Mini key (docs/REBUILD.md, step 3)"
  echo "      2. ./scripts/restore-data.sh"
  echo "      3. ./scripts/setup.sh"
  echo "    Brand-new lab with nothing to restore?  ./scripts/setup.sh --fresh"
  exit 0
fi

# Make each data folder ourselves so moose owns it. Docker creates missing
# folders as root, which breaks apps that run as moose (ntfy).
mkdir -p "$REPO_DIR"/data/{dockge,vaultwarden,uptime-kuma,ntfy,open-webui,front-page,syncthing,obsidian} \
         "$REPO_DIR"/data/backrest/{data,config,cache}

# =============================================================================
step "6/7  Services"
# =============================================================================
#             folder               tailnet port  local port
start_service infra/dockge         5001          5001
start_service stacks/vaultwarden   443           8081
start_service stacks/uptime-kuma   3001          3001
start_service stacks/ntfy          2586          2586
start_service stacks/glance        8082          8082
start_service stacks/open-webui    8084          8084
"$REPO_DIR/scripts/beszel-setup.sh" >/dev/null     # makes its keys the first time
start_service stacks/beszel        8085          8085
start_service stacks/syncthing     8384          8384
# Syncthing also needs its sync port shared, as plain TCP (it does its own encryption).
sudo tailscale serve --bg --tcp=22000 tcp://127.0.0.1:22000 >/dev/null
ok "syncthing sync port shared on 22000"

# My 2027's program files live in data/ (not in git), so they only exist after
# a restore or after unpacking my-2027-lab.zip.
if [[ -f "$REPO_DIR/data/my-2027/server/server.js" ]]; then
  mkdir -p "$REPO_DIR/data/my-2027/board"
  "$REPO_DIR/scripts/my-2027-theme.py" >/dev/null || warn "My 2027 kept its original look (scripts/my-2027-theme.py)."
  start_service stacks/my-2027     8027          8027
else
  warn "My 2027 not started: its files aren't in data/my-2027."
fi

# Kiwix needs at least one library file in ~/zim (not backed up; re-download).
if compgen -G "$HOME/zim/*.zim" >/dev/null; then
  start_service stacks/kiwix       8083          8083
else
  warn "Kiwix not started: no .zim files in ~/zim (docs/REBUILD.md)."
fi

# Backrest mounts the Mini key and the known_hosts file. If either is missing,
# Docker would create a FOLDER with that name, so check first.
BACKREST_OK=no
if [[ -f "$BACKUP_KEY" ]] && ssh-keygen -F "$MINI_IP" -f "$HOME/.ssh/known_hosts" >/dev/null 2>&1; then
  start_service infra/backrest     9898          9898
  BACKREST_OK=yes
else
  warn "Backrest NOT started: the Mac Mini key isn't set up."
  echo "    Do step 3 of docs/REBUILD.md, then run this script again."
fi

# =============================================================================
step "7/7  Scheduled jobs"
# =============================================================================
# 2:45 AM: clean copy of the vault database, just before the 3 AM backup.
add_cron vaultwarden-db-backup.sh \
  "45 2 * * * $REPO_DIR/scripts/vaultwarden-db-backup.sh >> $REPO_DIR/data/vaultwarden-db-backup.log 2>&1"

# 2:50 AM: clean copy of the Open WebUI chats.
add_cron open-webui-db-backup.sh \
  "50 2 * * * $REPO_DIR/scripts/open-webui-db-backup.sh >> $REPO_DIR/data/open-webui-db-backup.log 2>&1"

# 6:10 and 6:20 AM: gather the front page's news, then check every app for
# updates and known security holes.
add_cron "front-page.py news" \
  "10 6 * * * $REPO_DIR/scripts/front-page.py news > $REPO_DIR/data/front-page/news.log 2>&1"
add_cron "front-page.py services" \
  "20 6 * * * $REPO_DIR/scripts/front-page.py services > $REPO_DIR/data/front-page/services.log 2>&1"
# Every minute: how busy each machine is, for the Machines page.
add_cron "front-page.py machines" \
  "* * * * * $REPO_DIR/scripts/front-page.py machines > $REPO_DIR/data/front-page/machines.log 2>&1"
# First time only: fill the page now instead of waiting for tomorrow morning.
for part in news services; do
  if [[ ! -f "$REPO_DIR/data/front-page/$part.json" ]]; then
    if "$REPO_DIR/scripts/front-page.py" "$part" > "$REPO_DIR/data/front-page/$part.log" 2>&1; then
      ok "front page: $part gathered"
    else
      warn "Front page $part failed. See data/front-page/$part.log."
    fi
  fi
done

# Hourly: are the backups recent? Needs the Uptime Kuma push addresses.
if [[ -f "$REPO_DIR/data/backup-health.env" ]]; then
  add_cron backup-health.sh \
    "15 * * * * $REPO_DIR/scripts/backup-health.sh > $REPO_DIR/data/backup-health.log 2>&1"
else
  warn "Backup health check NOT scheduled: data/backup-health.env is missing."
  echo "    It holds the two Uptime Kuma push addresses (docs/REBUILD.md, step 7)."
fi

# =============================================================================
step "Done"
# =============================================================================
sudo docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
echo
if [[ $BACKREST_OK == no ]]; then
  warn "BACKUPS ARE NOT RUNNING. See the Backrest message above."
fi
echo "    First time on this machine? Finish the by-hand steps in docs/REBUILD.md."
