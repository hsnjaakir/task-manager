#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu 24.04 server for the Task Manager.
#
# Run as root on the new server:
#   curl -fsSL https://raw.githubusercontent.com/hsnjaakir/task-manager/main/deploy/scripts/provision-server.sh -o provision.sh
#   sudo DOMAIN=tasks.example.com bash provision.sh
#
# Optional variables:
#   REPO_URL   git URL to clone (default: https://github.com/hsnjaakir/task-manager.git)
#   APP_DIR    where the app lives (default: /var/www/task-manager)
#   DEPLOY_USER  user GitHub Actions logs in as (default: deployer)
#
# Safe to run again: steps that are already done are skipped.
set -euo pipefail

DOMAIN="${DOMAIN:?Set DOMAIN, e.g. sudo DOMAIN=tasks.example.com bash provision.sh}"
REPO_URL="${REPO_URL:-https://github.com/hsnjaakir/task-manager.git}"
APP_DIR="${APP_DIR:-/var/www/task-manager}"
DEPLOY_USER="${DEPLOY_USER:-deployer}"
DB_NAME="task_manager"
DB_USER="taskuser"
PHP_VERSION="8.3"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this script as root (sudo)." >&2
  exit 1
fi

step() { echo; echo "==> $*"; }

step "1/11 Installing system packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y
apt-get install -y nginx mysql-server git unzip curl acl ufw certbot python3-certbot-nginx rclone \
  php${PHP_VERSION}-fpm php${PHP_VERSION}-cli php${PHP_VERSION}-mysql php${PHP_VERSION}-mbstring \
  php${PHP_VERSION}-xml php${PHP_VERSION}-bcmath php${PHP_VERSION}-curl php${PHP_VERSION}-zip \
  php${PHP_VERSION}-gd php${PHP_VERSION}-intl composer

step "2/11 Adding swap space if the server has none (helps Composer on small servers)"
if ! swapon --show | grep -q .; then
  fallocate -l 1G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
else
  echo "Swap already present."
fi

step "3/11 Turning on the firewall (SSH, HTTP, HTTPS only)"
ufw allow OpenSSH
ufw allow 'Nginx Full'
ufw --force enable

step "4/11 Creating the deploy user '$DEPLOY_USER'"
if ! id "$DEPLOY_USER" >/dev/null 2>&1; then
  adduser --disabled-password --gecos "" "$DEPLOY_USER"
fi
usermod -aG www-data "$DEPLOY_USER"
DEPLOY_HOME="$(getent passwd "$DEPLOY_USER" | cut -d: -f6)"
install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "$DEPLOY_HOME/.ssh"
KEY="$DEPLOY_HOME/.ssh/github_actions"
if [ ! -f "$KEY" ]; then
  sudo -u "$DEPLOY_USER" ssh-keygen -t ed25519 -N "" -C "github-actions-deploy" -f "$KEY"
  cat "$KEY.pub" >> "$DEPLOY_HOME/.ssh/authorized_keys"
fi
chown "$DEPLOY_USER:$DEPLOY_USER" "$DEPLOY_HOME/.ssh/authorized_keys"
chmod 600 "$DEPLOY_HOME/.ssh/authorized_keys"

step "5/11 Creating the MySQL database and user"
CRED_FILE="/root/task-manager-db-password"
if [ -f "$CRED_FILE" ]; then
  DB_PASSWORD="$(cat "$CRED_FILE")"
else
  DB_PASSWORD="$(openssl rand -hex 20)"
  echo "$DB_PASSWORD" > "$CRED_FILE"
  chmod 600 "$CRED_FILE"
fi
mysql <<SQL
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASSWORD';
ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
FLUSH PRIVILEGES;
SQL

step "6/11 Getting the code into $APP_DIR"
install -d "$(dirname "$APP_DIR")"
if [ ! -d "$APP_DIR/.git" ]; then
  install -d -o "$DEPLOY_USER" -g www-data "$APP_DIR"
  sudo -u "$DEPLOY_USER" git clone "$REPO_URL" "$APP_DIR"
else
  echo "Repository already cloned."
fi

step "7/11 Creating the Laravel .env file"
BACKEND="$APP_DIR/task-manager-backend"
ENV_FILE="$BACKEND/.env"
if [ ! -f "$ENV_FILE" ]; then
  cp "$BACKEND/.env.production.example" "$ENV_FILE"
  sed -i \
    -e "s|^APP_URL=.*|APP_URL=https://$DOMAIN|" \
    -e "s|^CORS_ALLOWED_ORIGINS=.*|CORS_ALLOWED_ORIGINS=https://$DOMAIN|" \
    -e "s|^DB_PASSWORD=.*|DB_PASSWORD=$DB_PASSWORD|" \
    -e "s|^MAIL_FROM_ADDRESS=.*|MAIL_FROM_ADDRESS=\"noreply@$DOMAIN\"|" \
    "$ENV_FILE"
  chown "$DEPLOY_USER:www-data" "$ENV_FILE"
  chmod 640 "$ENV_FILE"
else
  echo ".env already exists; not touching it."
fi

step "8/11 Giving PHP (www-data) and the deploy user write access to storage"
for dir in "$BACKEND/storage" "$BACKEND/bootstrap/cache"; do
  setfacl -R -m u:www-data:rwX -m u:"$DEPLOY_USER":rwX "$dir"
  setfacl -dR -m u:www-data:rwX -m u:"$DEPLOY_USER":rwX "$dir"
done
install -d -o "$DEPLOY_USER" -g www-data "$APP_DIR/task-manager-frontend/dist"

step "9/11 Installing PHP dependencies and setting up the database tables"
cd "$BACKEND"
sudo -u "$DEPLOY_USER" composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader
if ! grep -q '^APP_KEY=base64' "$ENV_FILE"; then
  sudo -u "$DEPLOY_USER" php artisan key:generate --force
fi
sudo -u "$DEPLOY_USER" php artisan migrate --force
sudo -u "$DEPLOY_USER" php artisan config:cache

step "10/11 Configuring Nginx, the queue worker and scheduled jobs"
sed -e "s|__DOMAIN__|$DOMAIN|g" -e "s|__APP_DIR__|$APP_DIR|g" \
  "$APP_DIR/deploy/nginx/task-manager.conf" > /etc/nginx/sites-available/task-manager
ln -sf /etc/nginx/sites-available/task-manager /etc/nginx/sites-enabled/task-manager
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx

sed -e "s|__APP_DIR__|$APP_DIR|g" \
  "$APP_DIR/deploy/systemd/task-manager-queue.service" > /etc/systemd/system/task-manager-queue.service
systemctl daemon-reload
systemctl enable --now task-manager-queue

sed -e "s|__APP_DIR__|$APP_DIR|g" "$APP_DIR/deploy/cron/task-manager" > /etc/cron.d/task-manager
chmod 644 /etc/cron.d/task-manager

step "11/11 Done. What to do next:"
cat <<EOF

  1. Point your domain at this server: an A record for $DOMAIN -> $(curl -fsS https://api.ipify.org || echo "<this server's IP>").
  2. When the domain resolves, turn on HTTPS:
       sudo certbot --nginx -d $DOMAIN --redirect -m you@example.com --agree-tos
  3. Put your SMTP details into $ENV_FILE (MAIL_HOST, MAIL_USERNAME, MAIL_PASSWORD), then:
       sudo -u $DEPLOY_USER php $BACKEND/artisan config:cache
       sudo systemctl restart task-manager-queue
  4. Add these GitHub secrets (repo Settings > Secrets and variables > Actions):
       SSH_HOST         this server's IP address
       SSH_PORT         22
       SSH_USER         $DEPLOY_USER
       APP_PATH         $APP_DIR
       SSH_PRIVATE_KEY  the whole output of:  sudo cat $KEY
  5. Push to main (or re-run the workflow) to build and deploy the frontend.
  6. Create your admin account:
       cd $BACKEND && sudo -u $DEPLOY_USER php artisan app:create-admin

  The database password is saved in $CRED_FILE and in $ENV_FILE.
EOF
