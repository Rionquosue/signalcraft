# Configuration, deployment and health

## What it does

Runs SignalCraft as one self-hosted unit: PostgreSQL, the Rails roles (migrate,
web, media, worker) and the FFmpeg service, with configuration checked before
anything starts.

## How to use it

```bash
bin/setup-deploy --public-url https://social.example.org   # once; never overwrites
docker compose -f deploy/compose.yaml up -d --build
bin/rails signalcraft:check_config                          # print settings, secrets redacted
```

Put a TLS reverse proxy in front of `127.0.0.1:3000` (web) and route
`/uploads/*`, `/media/*` and `/fetch/*` to `127.0.0.1:3001` (media role).
Back up the database, `deploy/config/` (encryption keys) and the media
library together.

## How it works

- **Settings** come from defaults, then `config/signalcraft.yml`, then
  upper-case environment variables. Secrets are read only from files
  (`<key>_file` or `<KEY>_FILE`); an inline secret stops the boot. All
  problems are reported together.
- **Roles** share one image. Networks keep PostgreSQL and FFmpeg private;
  only the worker and web reach the internet. Containers run as UID 10001
  on a read-only root filesystem with tmpfs for `tmp/` and `log/`.
- **Media library** is mounted at `/var/www/signalcraft/medialibrary`
  (default host folder `deploy/medialibrary`, or `SIGNALCRAFT_MEDIA_LIBRARY`).
- **Health:** `/health/live` (process up) and `/health/ready` (database and
  migrations ready).

## Code

| Part | Where |
|---|---|
| Settings definitions and validation | `lib/signal_craft/settings.rb` |
| Compose file | `deploy/compose.yaml`, `deploy/postgres-init/` |
| Setup, smoke test, dev config | `bin/setup-deploy`, `bin/deploy-smoke`, `bin/dev-config` |
| Image | `Dockerfile`, `bin/docker-entrypoint` |
| Health | `HealthController`, `ProcessHeartbeat` |

## Settings

All settings are listed in `docs/variables.md`.

## Tests

- `test/lib/settings_test.rb` (plain Ruby): parsing, secrets from files, errors.
- `bin/deploy-smoke`: every role ready, isolation rules, an upload stored in
  the media library and validated by FFmpeg, backup and restore.
- `test/controllers/health_controller_test.rb`.

## Not built yet

- `bin/deploy-smoke` doesn't run in CI (it needs the private FFmpeg
  repository).
- Rollback is documented in sheet 02 but not exercised.
