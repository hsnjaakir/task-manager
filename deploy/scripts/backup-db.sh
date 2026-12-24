#!/usr/bin/env bash
# Nightly MySQL backup for the Task Manager.
# Runs from /etc/cron.d/task-manager at 02:30. Run it by hand any time:
#   sudo /var/www/task-manager/deploy/scripts/backup-db.sh
#
# Keeps 14 days of compressed dumps in /var/backups/task-manager.
# If RCLONE_REMOTE is set in /etc/task-manager-backup.env (for example
# RCLONE_REMOTE=b2:my-bucket/task-manager), each dump is also copied off the server.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
ENV_FILE="$APP_DIR/task-manager-backend/.env"
BACKUP_DIR="/var/backups/task-manager"
KEEP_DAYS=14

[ -f /etc/task-manager-backup.env ] && source /etc/task-manager-backup.env

env_value() {
  grep -E "^$1=" "$ENV_FILE" | tail -n1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}

DB_HOST="$(env_value DB_HOST)"
DB_PORT="$(env_value DB_PORT)"
DB_DATABASE="$(env_value DB_DATABASE)"
DB_USERNAME="$(env_value DB_USERNAME)"
DB_PASSWORD="$(env_value DB_PASSWORD)"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

STAMP="$(date +%Y-%m-%d_%H%M)"
FILE="$BACKUP_DIR/${DB_DATABASE}_${STAMP}.sql.gz"

# Password goes through a temporary options file so it never shows in `ps`.
CNF="$(mktemp)"
trap 'rm -f "$CNF"' EXIT
printf '[client]\nuser=%s\npassword=%s\nhost=%s\nport=%s\n' \
  "$DB_USERNAME" "$DB_PASSWORD" "${DB_HOST:-127.0.0.1}" "${DB_PORT:-3306}" > "$CNF"

mysqldump --defaults-extra-file="$CNF" --single-transaction --no-tablespaces --routines \
  "$DB_DATABASE" | gzip > "$FILE"
chmod 600 "$FILE"
echo "$(date -Is) backup written: $FILE ($(du -h "$FILE" | cut -f1))"

find "$BACKUP_DIR" -name "*.sql.gz" -mtime +"$KEEP_DAYS" -delete

if [ -n "${RCLONE_REMOTE:-}" ]; then
  rclone copy "$FILE" "$RCLONE_REMOTE"
  echo "$(date -Is) copied to $RCLONE_REMOTE"
fi
