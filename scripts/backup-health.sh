#!/usr/bin/env bash
# Checks that backups are recent, then reports to Uptime Kuma.
# Push URLs live in data/backup-health.env (never in git).
set -u
. /home/moose/homelab/data/backup-health.env
MAX_AGE_MIN="${MAX_AGE_MIN:-1560}"   # 26 hours

report() {  # push URL, up or down, message
  local token="${1%%\?*}"; token="${token##*/}"
  echo "$2: $3"
  curl -fsS -m 10 -G -o /dev/null \
    --data-urlencode "status=$2" --data-urlencode "msg=$3" \
    "http://127.0.0.1:3001/api/push/$token"
}

# 1. Did a backup reach the Mini, and is there a fresh vault copy?
problem=""
recent=$(ssh -n -i /home/moose/.ssh/backup-to-mini -o BatchMode=yes -o ConnectTimeout=15 \
  christopher@100.115.30.18 \
  "find /Users/christopher/Backups/moose-eq/snapshots -type f -mmin -$MAX_AGE_MIN")
if [ $? -ne 0 ]; then problem="Could not check the Mac Mini. "
elif [ -z "$recent" ]; then problem="No recent backup on the Mac Mini. "; fi

if [ -z "$(find /home/moose/homelab/data/vaultwarden -maxdepth 1 -name 'db_*.sqlite3' -size +0 -mmin "-$MAX_AGE_MIN")" ]; then
  problem="${problem}No recent Vaultwarden copy."
fi

if [ -z "$problem" ]; then report "$BACKUP_URL" up "Backup and vault copy are recent"
else report "$BACKUP_URL" down "$problem"; fi

# 2. Did Timeshift take a snapshot?
if [ -n "$(find /timeshift/snapshots -mindepth 2 -maxdepth 2 -name info.json -mmin "-$MAX_AGE_MIN")" ]; then
  report "$TIMESHIFT_URL" up "Snapshot is recent"
else
  report "$TIMESHIFT_URL" down "No recent Timeshift snapshot"
fi
