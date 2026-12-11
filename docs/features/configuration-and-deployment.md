# Configuration, deployment and health

## What it does

Runs SignalCraft as one self-hosted unit: PostgreSQL, the Rails roles (migrate,
web, media, worker), the private media fingerprint worker and the FFmpeg service, with configuration checked before
anything starts.

## How to use it

```bash
bin/setup-deploy --public-url https://social.example.org   # once; never overwrites
docker compose -f deploy/compose.yaml up -d --build
bin/rails signalcraft:check_config                          # print settings, secrets redacted
# Provider apps (X, YouTube, TikTok, Instagram): set each credential, encrypted
docker compose -f deploy/compose.yaml run --rm migrate ./bin/rails "signalcraft:plugins:credential[x,client_id]"
```

Put a TLS reverse proxy in front of `127.0.0.1:3000` (web) and route
`/uploads/*`, `/media/*` and `/fetch/*` to `127.0.0.1:3001` (media role).
Back up the database, `deploy/config/` (encryption keys and addon config
files) and the media library together.

## How it works

- **Settings** come from defaults, then `config/signalcraft.yml`, then
  upper-case environment variables. Secrets are read only from files
  (`<key>_file` or `<KEY>_FILE`); an inline secret stops the boot. All
  problems are reported together.
- **Roles** share one image. Networks keep PostgreSQL and FFmpeg private;
  only the worker and web reach the internet. Containers run as UID 10001
  on a read-only root filesystem with tmpfs for `tmp/` and `log/`.
- **Database roles:** the shipped bootstrap creates `signalcraft_migrator` as the schema owner and `signalcraft_app` for runtime table access. Additional reporting and retention roles require explicit database configuration.
- **Addon config** (`docs/plugins/configuration.md`): on each deployment the
  migrate role writes `deploy/config/plugins/<id>.yml` for every addon that
  makes requests (endpoints, encrypted app credentials, rate limits, metrics
  polling, budget). The folder must belong to UID 10001; `bin/setup-deploy`
  creates it and says how. Web and worker mount it read-only.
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

- [Backend integration checks](../../tests/README.md) use disposable Compose projects and local provider doubles. Build compatible SignalCraft and FFmpeg images together for the crop checks. The 8K matrix changes the pixel limit only in its disposable service.

## Release checks

- **CI:** the "Deployment smoke test" job builds both images and runs
  `bin/deploy-smoke` on every push. The FFmpeg service is in a private
  repository, so the job needs a read-only token for it in the
  `FFMPEG_REPO_TOKEN` repository secret; without it the job is skipped with
  a notice. A failed run keeps the compose logs as an artifact.
- **Rollback rehearsal:** `bin/rollback-check <previous-release-ref>` builds
  the previous release's image, migrates a fresh database with the current
  image, then runs the smoke test with the previous image. Run it before
  each release.
- `bin/deploy-smoke` options: `SIGNALCRAFT_VERSION` (image tag),
  `SMOKE_MIGRATE_VERSION` (migrate first with another tag), `SMOKE_LOG_DIR`
  (keep the compose logs).

## Not built yet

Nothing; the CI job only needs the secret.

Server operators can assign global administrator access by user UUID from the Rails environment. See [Server administrators](user-management.md#server-administrators).
