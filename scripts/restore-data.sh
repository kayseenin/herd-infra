#!/usr/bin/env bash
# =============================================================================
# restore-data.sh — bring ~/homelab/data back from the Mac Mini
#
# Uses restic directly (the tool underneath Backrest), so it works on a new
# machine before Backrest exists. It brings back everything, including
# Backrest's own settings and schedule.
#
# Usage (as moose, NOT with sudo):
#   ./scripts/restore-data.sh --drill   practice: restores into ~/restore-drill
#                                       and never touches your real data
#   ./scripts/restore-data.sh           the real thing, on a new machine
#
# It asks for the restic repo password (in Apple Passwords).
# The real restore refuses to run if data/ already has files in it.
# =============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA_DIR="$REPO_DIR/data"
BACKUP_KEY="$HOME/.ssh/backup-to-mini"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
RESTIC_REPO="${RESTIC_REPO:-sftp:christopher@100.115.30.18:/Users/christopher/Backups/moose-eq}"

if [[ $EUID -eq 0 ]]; then
  echo "Run this as moose, not with sudo. It will ask for sudo when needed."
  exit 1
fi

case "${1:-}" in
  --drill) MODE=drill; WORK_DIR="$HOME/restore-drill" ;;
  "")      MODE=real;  WORK_DIR="$HOME/restore-tmp" ;;
  *)       echo "Unknown option: $1 (the only one is --drill)"; exit 1 ;;
esac

# --- Safety checks -----------------------------------------------------------
if [[ $MODE == real && -d "$DATA_DIR" ]] && [[ -n "$(sudo find "$DATA_DIR" -type f -print -quit)" ]]; then
  echo "STOP: $DATA_DIR already has files in it. Nothing was changed."
  echo "This script is for a new machine. To practice, use --drill."
  exit 1
fi
if [[ -e "$WORK_DIR" ]]; then
  echo "STOP: $WORK_DIR is left over from an earlier run. Nothing was changed."
  echo "Look inside, and delete it if you don't need it:  sudo rm -r $WORK_DIR"
  exit 1
fi
if [[ ! -f "$BACKUP_KEY" ]]; then
  echo "STOP: no Mac Mini key at $BACKUP_KEY. Do step 3 of docs/REBUILD.md first."
  exit 1
fi
command -v restic >/dev/null 2>&1 || { sudo apt-get update -qq; sudo apt-get install -y -qq restic; }

# --- Restore -----------------------------------------------------------------
# 700 = only you can open it. The restored files include your vault.
mkdir -m 700 "$WORK_DIR"

# sudo keeps each file's original owner. sudo means ssh runs as root, so it
# has to be told where moose's key and known_hosts are.
# '--path /userdata' is what Backrest calls ~/homelab/data.
# '--no-lock' = only read; leave nothing behind on the Mini.
echo "Restoring the newest backup. Type the restic repo password when asked."
if ! sudo restic -r "$RESTIC_REPO" \
  -o sftp.args="-i $BACKUP_KEY -o UserKnownHostsFile=$KNOWN_HOSTS -o BatchMode=yes" \
  --no-lock restore latest --path /userdata --target "$WORK_DIR"; then
  echo
  echo "The restore FAILED. Your data folder wasn't touched."
  echo "Clean up before trying again:  sudo rm -r $WORK_DIR"
  exit 1
fi

# --- Did we get what matters? ------------------------------------------------
missing=no
for f in vaultwarden/db.sqlite3 uptime-kuma/kuma.db backrest/config/config.json backup-health.env; do
  if sudo test -s "$WORK_DIR/userdata/$f"; then echo "  found    $f"
  else echo "  MISSING  $f"; missing=yes; fi
done
if [[ $missing == yes ]]; then
  echo "STOP: the backup is missing something important. It's in $WORK_DIR to look at."
  exit 1
fi

if [[ $MODE == drill ]]; then
  sudo du -sh "$WORK_DIR/userdata"
  echo
  echo "DRILL PASSED. Your real data wasn't touched."
  echo "It's a full copy of your vault and settings, so delete it now:"
  echo "  sudo rm -r $WORK_DIR"
  exit 0
fi

# --- Put it in place ---------------------------------------------------------
# data/ has no files (checked above). Move it aside rather than delete it.
if [[ -d "$DATA_DIR" ]]; then sudo mv "$DATA_DIR" "$WORK_DIR/old-empty-data"; fi
sudo mv "$WORK_DIR/userdata" "$DATA_DIR"
sudo chown "$(id -u):$(id -g)" "$DATA_DIR"
sudo chmod 755 "$DATA_DIR"
# rmdir only removes an EMPTY folder, so it can't delete anything that matters.
rmdir "$WORK_DIR" 2>/dev/null || echo "Leftover empty folders are in $WORK_DIR; you can delete it."
echo
echo "Restored. Now start everything:  ./scripts/setup.sh"
