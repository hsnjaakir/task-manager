# Task Manager deployment guide

Last updated: 24 December 2026 · Live copy: [Claude Doc](https://claude.ai/artifact/JsyPQ6eMjFbZWYYUqhCMzq)

## Overview

The Task Manager runs on one Ubuntu server under one domain: Nginx serves the Vue app at `/` and hands `/api` to Laravel, so no CORS setup is needed.

The repo holds two apps:

- `task-manager-backend/` is a Laravel 10 API with Sanctum token login and a MySQL database.
- `task-manager-frontend/` is a Vue 3 + Vite single-page app that calls the API.

In production, five pieces run on the server:

| Piece | What it does | Runs as |
| --- | --- | --- |
| Nginx | Serves the Vue files and passes `/api` requests to PHP; handles HTTPS | system service |
| PHP-FPM 8.3 | Runs Laravel for each API request | system service |
| MySQL 8 | Stores users, projects, tasks, notifications and queued jobs | system service |
| Queue worker | Sends task emails in the background so requests stay fast | systemd service `task-manager-queue` |
| Scheduler | Runs the daily 08:00 due-soon reminder | cron entry, every minute |

How a request moves through the server:

```mermaid
flowchart LR
    B["Browser<br/>your users"] -- HTTPS --> N["Nginx<br/>HTTPS, routing"]
    N -- "/ pages" --> V["Vue app<br/>static files in dist/"]
    N -- "/api" --> L["Laravel API<br/>PHP-FPM 8.3"]
    L --> M[("MySQL 8<br/>data + email queue")]
    C["Cron<br/>08:00 reminder"] --> L
    M -- "queued emails" --> W["Queue worker<br/>systemd service"]
    W --> S["SMTP provider<br/>sends task emails"]
```

Emails never slow down a request: Laravel adds them to a queue in MySQL, and the worker sends them through your SMTP provider.

GitHub Actions tests every push to `main`, builds the Vue app, and deploys to the server only when tests pass.

Work through the sections in order: buy the services, read what changed in the code, set up the server once, connect GitHub Actions, then run the first deploy. The last section covers daily running.

## What to buy

You need three paid services: a server, a domain and an email-sending service. Off-server backup storage is strongly recommended. Everything else in this setup is free.

| Service | Required? | What to pick | Example providers | Rough cost (approximate, check current prices) |
| --- | --- | --- | --- | --- |
| VPS (virtual server) | Yes | Ubuntu 24.04 LTS, 2 GB RAM, 1 vCPU, 25 GB+ SSD | Hetzner Cloud, DigitalOcean, Vultr, Linode, or a Bangladeshi host offering VPS | about $5–12 per month |
| Domain name | Yes | Any name, e.g. `tasks.yourname.com`; you can use a subdomain of a domain you already own | Namecheap, Cloudflare Registrar, Porkbun; local registrars for `.com.bd` | about $10–15 per year for `.com` |
| Transactional email (SMTP) | Yes, for task emails | An account that gives SMTP host, port, username and password, and lets you verify your domain | Brevo, Mailgun, Amazon SES, Postmark, Resend | free tiers cover a small team (often 100–300 emails a day) |
| Backup storage | Recommended | S3-compatible bucket or storage box, kept separate from the server | Backblaze B2, Hetzner Storage Box, Amazon S3, Cloudflare R2 | under $1–4 per month at this size |

These cost nothing:

- HTTPS certificate: Let’s Encrypt through Certbot, renewed automatically.
- GitHub repository and GitHub Actions: free for this usage.
- Uptime monitoring: UptimeRobot or Better Stack free plans can check `/api/health` every few minutes.

Before you start the server setup, have these ready:

- [ ] Server IP address and root login from the VPS provider
- [ ] Domain bought, with access to its DNS settings
- [ ] SMTP host, port, username, password, and a verified sender address such as `noreply@yourdomain.com`
- [ ] (Optional) Backup bucket name and access keys

## Code changes made to the repo

All changes were made in one commit on the `deploy-ready` branch: 42 files changed. After the changes, all 11 backend tests pass and the frontend builds. The full stack was also tested through Nginx and PHP-FPM: health check, login, tasks, deep links, the deploy script and the email queue.

### Bugs that blocked deployment

The repo as pushed could not have run in production. These were fixed first.

| File(s) | Problem | Fix |
| --- | --- | --- |
| `TaskController.php`, `TaskRepository.php`, `Dashboard.vue`, `TaskCard.vue`, `AuthenticatedLayout.vue`, `DESIGN-CHANGES.md` | Unresolved git conflict markers (`<<<<<<< Updated upstream` / `>>>>>>> Stashed changes`) were committed. The task API would crash and the frontend would not build. | Kept the “Stashed changes” side everywhere: it is the Projects feature (project filter, project chips, notification bell), which the code around it already depends on. Removed one extra `</div>` left in the Dashboard edit dialog. |
| `src/Services/` folder | Imports use `@/services/...` (lowercase). This works on macOS but fails on Linux, which treats the names as different. | Renamed the folder to `src/services/`. |
| `routes/api.php` | `GET /api/tasks/{id}` was registered, but `TaskController` has no `show` method, so that URL returned a server error. | Registered the task routes without `show`. The frontend never used it. |
| `UserFactory.php` | Test users had a fixed password hash that fails Laravel’s hash check under the test settings. | The factory now hashes the password at run time. |

### Production changes: backend

| File(s) | Change | Why |
| --- | --- | --- |
| `TaskAssigned.php`, `TaskDueSoon.php`, new `create_jobs_table` migration | Notifications implement `ShouldQueue`, retry 3 times, and are skipped if the task was deleted | Email is sent by a background worker. Creating or assigning a task no longer waits for the mail server, and a mail outage cannot fail the request. |
| `routes/api.php` | New `GET /api/health` that checks the database connection | Used by the deploy workflow and by uptime monitors |
| `routes/api.php`, `RouteServiceProvider.php` | Login and register limited to 10 attempts per minute per email and IP | Slows down password guessing |
| `config/app.php`, `AuthController.php` | `ALLOW_REGISTRATION` setting; when false, `/api/register` returns 403 | Lets you close public sign-up |
| new `app/Console/Commands/CreateAdmin.php` | `php artisan app:create-admin` creates an admin or promotes an existing user | Previously there was no way to make the first admin |
| `config/cors.php` | Allowed origins come from `CORS_ALLOWED_ORIGINS` instead of a hard-coded `localhost:5173` | Only matters if the frontend is ever moved to another domain |
| `config/app.php`, `Console/Kernel.php` | `SCHEDULE_TIMEZONE` setting for the daily reminder | 08:00 now means 08:00 in your time zone (template default: `Asia/Dhaka`), not 08:00 UTC |
| new `.env.production.example` | Production settings template with every value explained | `APP_DEBUG=false`, daily log files, database queue, SMTP fields |
| `phpunit.xml`, new `tests/Feature/DeploymentReadinessTest.php` | Tests run on in-memory SQLite; 9 new tests | Covers health check, sign-up switch, rate limit, project filter, queued email and the admin command |
| root `composer.json`, `composer.lock` | Deleted | Stray files that only required Sanctum; they invited running Composer in the wrong folder |

### Production changes: frontend

| File(s) | Change | Why |
| --- | --- | --- |
| new `.env.production` | `VITE_API_URL=/api` | The built app calls the API on its own domain |
| `router/index.js`, `.env.example` | `VITE_ALLOW_REGISTRATION=false` sends `/register` to the login page | Matches the backend sign-up switch |
| `package.json`, `package-lock.json` | Vite pinned to `rolldown-vite@7.1.8` instead of `@latest` | A future install cannot silently pull a breaking version |

### New deployment files

| File | What it does |
| --- | --- |
| `deploy/scripts/provision-server.sh` | One-time server setup: packages, swap, firewall, deploy user and SSH key, MySQL database, `.env`, storage permissions, Nginx, queue worker, cron |
| `deploy/scripts/deploy.sh` | Runs on every deploy: maintenance mode, Composer, migrations, caches, frontend swap, queue restart, back online |
| `deploy/scripts/backup-db.sh` | Nightly compressed MySQL dump, 14 days kept, optional off-server copy |
| `deploy/nginx/task-manager.conf` | Vue at `/`, Laravel at `/api`, long cache for built assets, hidden files blocked |
| `deploy/systemd/task-manager-queue.service` | Keeps the email worker running and restarts it if it stops |
| `deploy/cron/task-manager` | Laravel scheduler every minute and the backup at 02:30 |
| `.github/workflows/deploy.yml` | Tests, build and deploy, followed by a health check |
| `deploy/README.md`, `README.md` | Short reference for the files and everyday commands |

## One-time server setup

One script does most of the server setup in about 10 minutes. You then point the domain, turn on HTTPS and add your email settings.

### Step 1. Put the changes on GitHub

The production setup clones from GitHub, so all the changes in this guide must be merged into `main` before you set up the server. If you are reading this file on the `main` branch, this step is done.

### Step 2. Log in to the new server

Create the VPS with **Ubuntu 24.04 LTS** and add your SSH key in the provider’s panel if it offers that. Then, from your computer:

```bash
ssh root@YOUR_SERVER_IP
```

### Step 3. Run the setup script

Replace the domain with yours:

```bash
curl -fsSL https://raw.githubusercontent.com/hsnjaakir/task-manager/main/deploy/scripts/provision-server.sh -o provision.sh
sudo DOMAIN=tasks.example.com bash provision.sh
```

What it does, in order:

1. Installs Nginx, MySQL 8, PHP 8.3 with the needed extensions, Composer, Certbot, rclone and git, and applies Ubuntu updates.
2. Adds 1 GB of swap if the server has none, so Composer does not run out of memory.
3. Turns on the firewall with only SSH (22), HTTP (80) and HTTPS (443) open.
4. Creates a `deployer` user for GitHub Actions and generates its SSH key.
5. Creates the `task_manager` database and a `taskuser` account with a random password, saved in `/root/task-manager-db-password`.
6. Clones the repo to `/var/www/task-manager`.
7. Creates `task-manager-backend/.env` from `.env.production.example`, filling in your domain and the database password.
8. Gives PHP and `deployer` write access to `storage/` and `bootstrap/cache/`.
9. Installs PHP packages, generates the app key and creates the database tables.
10. Installs the Nginx site, starts the queue worker service and adds the cron jobs.
11. Prints the next steps, which match steps 4–7 below.

The script is safe to run again; finished steps are skipped. If your provider uses an SSH port other than 22, open it with `sudo ufw allow PORT/tcp` before running the script.

### Step 4. Point the domain at the server

In your domain’s DNS settings, add an **A record**: name = `tasks` (or `@` for the bare domain), value = your server’s IP. DNS changes usually take a few minutes, sometimes up to a few hours. Check with `ping tasks.example.com`.

### Step 5. Turn on HTTPS

Once the domain points at the server:

```bash
sudo certbot --nginx -d tasks.example.com --redirect -m you@example.com --agree-tos
```

Certbot gets a free Let’s Encrypt certificate, adds HTTPS to the Nginx site, sends all HTTP traffic to HTTPS, and renews the certificate on its own.

### Step 6. Add your email (SMTP) settings

In your email provider, verify your domain (it gives you DNS records to add) and create SMTP credentials. Then edit the server’s `.env`:

```bash
sudo nano /var/www/task-manager/task-manager-backend/.env
```

Fill in `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD` and `MAIL_FROM_ADDRESS`. Check `SCHEDULE_TIMEZONE` and `ALLOW_REGISTRATION` while you are there. Then reload the settings:

```bash
cd /var/www/task-manager/task-manager-backend
sudo -u deployer php artisan config:cache
sudo systemctl restart task-manager-queue
```

Run `config:cache` again after every later `.env` edit, because Laravel reads the cached copy, not the file.

### Step 7. Create your admin account

```bash
cd /var/www/task-manager/task-manager-backend
sudo -u deployer php artisan app:create-admin
```

It asks for an email, name and password. If you already registered through the app, `php artisan app:create-admin you@example.com` promotes that account instead.

### Optional: copy backups off the server

Backups are written every night to `/var/backups/task-manager`. A backup kept only on the same server is lost if the server is lost. To copy each one to your backup storage:

1. Run `sudo rclone config` and add a remote for your provider (for example a Backblaze B2 remote named `b2`).
2. Create `/etc/task-manager-backup.env` containing `RCLONE_REMOTE=b2:your-bucket/task-manager`.
3. Test with `sudo bash /var/www/task-manager/deploy/scripts/backup-db.sh`.

### Optional: turn off password logins for SSH

Once you can log in with your SSH key, set `PasswordAuthentication no` in `/etc/ssh/sshd_config` and run `sudo systemctl reload ssh`. Test a key login in a second terminal before closing the first.

## GitHub Actions (CI/CD)

Every push to `main` is tested and built on GitHub’s machines, and it is deployed only if both the backend tests and the frontend build pass. Pull requests run the same checks but never deploy.

The workflow lives in `.github/workflows/deploy.yml` and has three jobs:

1. **Backend tests**: installs PHP 8.3 and Composer packages, then runs `php artisan test` against an in-memory SQLite database.
2. **Frontend build**: installs Node 22 and npm packages, then runs `npm run build` with `.env.production` (API at `/api`). These first two jobs run side by side.
3. **Deploy**, only after both pass and only for `main`:
   1. Logs in to the server over SSH and checks out the latest `main`.
   2. Uploads the new Vue build to `task-manager-frontend/dist-incoming`.
   3. Runs `deploy/scripts/deploy.sh`, which takes the API offline briefly, updates packages, runs migrations, rebuilds caches, swaps in the new frontend, restarts the email worker and brings the API back online.
   4. Calls `https://your-domain/api/health` and fails the run if the site does not answer.

### Add the secrets

On GitHub, open the repo, then **Settings > Secrets and variables > Actions > New repository secret**, and add these five:

| Secret | Value |
| --- | --- |
| `SSH_HOST` | Your server’s IP address |
| `SSH_PORT` | `22`, unless your provider uses another port |
| `SSH_USER` | `deployer` |
| `APP_PATH` | `/var/www/task-manager` |
| `SSH_PRIVATE_KEY` | The whole output of `sudo cat /home/deployer/.ssh/github_actions` on the server, from `-----BEGIN` to `-----END` |

That private key belongs only in GitHub Secrets. Never paste it into a file in the repo or into chat.

### If the repo is private

The setup script clones over HTTPS, which works without credentials only for a public repo. For a private repo, give the server read access first:

1. On the server, run `sudo -u deployer ssh-keygen -t ed25519 -f /home/deployer/.ssh/id_ed25519 -N ""` and print the public key with `sudo cat /home/deployer/.ssh/id_ed25519.pub`.
2. On GitHub, add it under **Settings > Deploy keys** (read-only).
3. Run the setup script with `REPO_URL=git@github.com:hsnjaakir/task-manager.git` added before `bash provision.sh`.

## First deployment and checks

The first deploy is what puts the Vue app on the server. Until then, the domain shows an empty page.

1. On GitHub, open **Actions > CI/CD > Run workflow** on `main`, or push any commit to `main`.
2. Watch the run: all three jobs should finish with a green tick in about 3–5 minutes.
3. Tick off each check below.

- [ ] `https://your-domain/api/health` shows `{"status":"ok"}`
- [ ] `https://your-domain` opens the login page with a padlock in the address bar
- [ ] `http://your-domain` (without the s) redirects to `https://`
- [ ] You can log in with the admin account from step 7
- [ ] You can create a project and a task, and filter tasks by project
- [ ] Refreshing the page on `/dashboard` stays on the dashboard instead of showing a 404
- [ ] Assigning a task to another user puts it in their notification bell and sends them an email within a minute
- [ ] `https://your-domain/.env` shows 403 Forbidden
- [ ] `sudo systemctl status task-manager-queue` shows **active (running)**
- [ ] `sudo bash /var/www/task-manager/deploy/scripts/backup-db.sh` writes a file to `/var/backups/task-manager`
- [ ] (Optional) An UptimeRobot monitor on `https://your-domain/api/health` is green

If the email check fails, the in-app notification still arrives, because only the email part goes through the mail server. See the troubleshooting table in the next section.

## Day-to-day running

To release a change, merge or push it to `main`; GitHub Actions does the rest. Most other tasks are one command on the server.

### Everyday commands

Run these on the server, from `/var/www/task-manager/task-manager-backend`:

| Task | Command |
| --- | --- |
| See application errors | `tail -f storage/logs/laravel-$(date +%F).log` |
| Check the email worker | `sudo systemctl status task-manager-queue` |
| Watch the email worker | `sudo journalctl -u task-manager-queue -f` |
| Retry emails that failed | `sudo -u deployer php artisan queue:retry all` |
| Reload after editing `.env` | `sudo -u deployer php artisan config:cache && sudo systemctl restart task-manager-queue` |
| Create or promote an admin | `sudo -u deployer php artisan app:create-admin` |
| Back up now | `sudo bash /var/www/task-manager/deploy/scripts/backup-db.sh` |
| Send due-soon reminders now | `sudo -u www-data php artisan tasks:notify-due-soon` |
| Deploy by hand | `cd /var/www/task-manager && sudo -u deployer git fetch origin main && sudo -u deployer git reset --hard origin/main && sudo -u deployer bash deploy/scripts/deploy.sh` (does not rebuild the frontend) |
| Install Ubuntu security updates | `sudo apt update && sudo apt upgrade` (monthly) |

### Restoring a backup

```bash
gunzip < /var/backups/task-manager/task_manager_YYYY-MM-DD_HHMM.sql.gz | sudo mysql task_manager
```

Try this on a copy at least once, so you know your backups work before you need them.

### Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Deploy job fails at the SSH step | Wrong secret, or the key was pasted without its first or last line | Re-copy `SSH_PRIVATE_KEY` in full; check `SSH_HOST`, `SSH_USER`, `SSH_PORT` |
| API shows “Service Unavailable” after a failed deploy | `deploy.sh` stopped partway and left maintenance mode on, on purpose | Read the failed step in the Actions log, fix it, push again. To come back online without deploying: `sudo -u deployer php artisan up` |
| Site loads but every request says 500 | Bad `.env` value, or `storage/` not writable | Read the latest log file; rerun step 8 of the setup script by running the script again |
| Emails never arrive | SMTP settings wrong, or domain not verified with the provider | Check the worker log; fix `.env`; run the reload command; then `queue:retry all` |
| Daily reminder never sends | Cron not running, or the wrong time zone | `sudo -u www-data php artisan schedule:list`; check `SCHEDULE_TIMEZONE` |
| HTTPS certificate expired | Automatic renewal failed | `sudo certbot renew --dry-run` shows why; port 80 must stay open |
| Login says “Too Many Attempts” | 10 tries a minute were used up | Wait one minute |

### Worth planning soon

- Laravel 10 no longer receives security fixes. Plan an upgrade to Laravel 11 or 12.
- Login tokens are stored in the browser’s `localStorage`. That is common for this kind of app, but a cross-site scripting bug could read them. Keep dependencies updated (`npm audit`, `composer audit`).
