#!/usr/bin/env bash
# =============================================================================
# vaultwarden-db-backup.sh — make a clean copy of the Vaultwarden database
# before Backrest's 3 a.m. run.
#
# Why: copying a live SQLite file can catch it mid-write and give you a
# corrupt backup. Vaultwarden's built-in "backup" command makes a safe,
# consistent copy (db_YYYYMMDD_HHMMSS.sqlite3) inside its data folder,
# which Backrest then picks up.
#
# Runs from moose's crontab at 2:45 a.m.:
#   45 2 * * * /home/moose/homelab/scripts/vaultwarden-db-backup.sh >> /home/moose/homelab/data/vaultwarden-db-backup.log 2>&1
# =============================================================================
set -euo pipefail

echo "--- $(date '+%F %T') ---"

# Make the clean copy (runs inside the container, as the app itself).
docker exec vaultwarden /vaultwarden backup

# Keep 7 days of copies on the Beelink; Backrest keeps the long history.
docker exec vaultwarden find /data -maxdepth 1 -name 'db_*.sqlite3' -mtime +7 -delete

echo "ok"
