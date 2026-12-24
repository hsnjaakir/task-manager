# Deployment files

Everything needed to run the Task Manager on one Ubuntu 24.04 server.
For the full walkthrough, read [DEPLOYMENT-GUIDE.md](DEPLOYMENT-GUIDE.md).

| File | Purpose |
| --- | --- |
| `scripts/provision-server.sh` | One-time server setup: packages, firewall, deploy user, MySQL, `.env`, Nginx, queue worker, cron |
| `scripts/deploy.sh` | Runs on the server for every deploy: Composer, migrations, caches, frontend swap, queue restart |
| `scripts/backup-db.sh` | Nightly MySQL dump to `/var/backups/task-manager`, kept 14 days, optional off-server copy with rclone |
| `nginx/task-manager.conf` | Serves the Vue build at `/` and Laravel at `/api` |
| `systemd/task-manager-queue.service` | Background worker that sends task emails |
| `cron/task-manager` | Laravel scheduler every minute + backup at 02:30 |
| `../.github/workflows/deploy.yml` | GitHub Actions: tests, frontend build, deploy on push to `main` |

## Quick start

```bash
# On a fresh Ubuntu 24.04 server, as root:
curl -fsSL https://raw.githubusercontent.com/hsnjaakir/task-manager/main/deploy/scripts/provision-server.sh -o provision.sh
sudo DOMAIN=tasks.example.com bash provision.sh
```

The script prints the remaining steps at the end: DNS, HTTPS with Certbot,
SMTP settings, GitHub secrets and creating the admin account.

## Everyday commands (on the server)

```bash
cd /var/www/task-manager/task-manager-backend
sudo -u deployer php artisan app:create-admin           # create or promote an admin
sudo systemctl status task-manager-queue                # is the email worker running?
sudo journalctl -u task-manager-queue -f                # worker output
tail -f storage/logs/laravel-$(date +%F).log             # application errors
sudo bash /var/www/task-manager/deploy/scripts/backup-db.sh   # backup now
```
