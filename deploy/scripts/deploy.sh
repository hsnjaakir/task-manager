#!/usr/bin/env bash
# Runs on the server during each deploy (called by GitHub Actions, or by hand).
# By the time this runs, the latest code is already checked out and the new
# Vue build has been uploaded to task-manager-frontend/dist-incoming.
#
# Manual use (as the deploy user):
#   cd /var/www/task-manager && git fetch origin main && git reset --hard origin/main
#   bash deploy/scripts/deploy.sh
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKEND="$APP_DIR/task-manager-backend"
FRONTEND="$APP_DIR/task-manager-frontend"

echo "==> Deploying $(git -C "$APP_DIR" rev-parse --short HEAD) in $APP_DIR"

cd "$BACKEND"

# Visitors get a short "be right back" response from the API while we update.
php artisan down --retry=15 || true

# If any step below fails, the API stays in maintenance mode on purpose.
# Fix the problem and deploy again; a successful deploy brings it back up.

echo "==> Installing PHP dependencies"
composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader

echo "==> Running database migrations"
php artisan migrate --force

echo "==> Rebuilding caches"
php artisan config:cache
php artisan route:cache
php artisan view:cache

if [ -d "$FRONTEND/dist-incoming" ]; then
  echo "==> Switching to the new frontend build"
  rm -rf "$FRONTEND/dist-old"
  [ -d "$FRONTEND/dist" ] && mv "$FRONTEND/dist" "$FRONTEND/dist-old"
  mv "$FRONTEND/dist-incoming" "$FRONTEND/dist"
  rm -rf "$FRONTEND/dist-old"
else
  echo "==> No new frontend build uploaded; keeping the current one"
fi

echo "==> Restarting the queue worker so it loads the new code"
php artisan queue:restart

php artisan up
echo "==> Deploy finished"
