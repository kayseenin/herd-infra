#!/usr/bin/env bash
# =============================================================================
# open-webui-db-backup.sh — make a clean copy of the Open WebUI database
# before Backrest's 3 a.m. run (same idea as vaultwarden-db-backup.sh).
#
# To restore: stop the app, replace webui.db with webui-clean.db (delete any
# webui.db-wal and webui.db-shm files), then start it again.
#
# Runs from moose's crontab at 2:50 a.m.
# =============================================================================
set -euo pipefail
echo "--- $(date '+%F %T') ---"

# SQLite's own backup feature, run inside the container. It writes to a
# temporary name first, so a failure never damages the last good copy.
docker exec -i open-webui python3 - <<'PY'
import os, sqlite3
d = "/app/backend/data/"
tmp, final = d + "webui-clean.tmp", d + "webui-clean.db"
if os.path.exists(tmp):
    os.remove(tmp)
src = sqlite3.connect("file:" + d + "webui.db?mode=ro", uri=True)
dst = sqlite3.connect(tmp)
src.backup(dst)
result = dst.execute("PRAGMA integrity_check").fetchone()[0]
src.close()
dst.close()
if result != "ok":
    raise SystemExit("copy failed its check: " + result)
os.replace(tmp, final)
print("clean copy:", os.path.getsize(final), "bytes")
PY
echo "ok"
