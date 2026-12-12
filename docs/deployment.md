# Deploying SignalCraft with Docker Compose

This guide builds and runs SignalCraft from `deploy/compose.yaml`, and covers
which host directories become volumes and how to add, update or remove
plugins (addons). For the settings themselves see [variables.md](variables.md);
for how the parts fit together see
[Configuration, deployment and health](features/configuration-and-deployment.md).

## What runs

One image (`signalcraft`, built from `Dockerfile`) runs four roles. Compose adds
PostgreSQL, the media fingerprint worker and the FFmpeg service.

| Service | What it does | Port (host) | Networks |
|---|---|---|---|
| `postgres` | PostgreSQL 16 | none | `database` |
| `migrate` | Runs migrations and records the installed plugins, then exits | none | `database` |
| `web` | The application | `127.0.0.1:3000` | `frontend`, `database`, `outbound` |
| `media` | Uploads, media files, fetch links and relay long-polling | `127.0.0.1:3001` | `frontend`, `database` |
| `worker` | Background jobs: publishing, metrics, store syncs | none | `database`, `media_processing`, `outbound`, `fingerprinting` |
| `fingerprint` | Media fingerprints for duplicate detection | none | `fingerprinting` |
| `ffmpeg` | Media checks and conversion | none | `media_processing` |

`web`, `media` and `worker` start only after `migrate` finishes successfully.
`database`, `media_processing` and `fingerprinting` are internal networks with
no internet access; only `web` and `worker` reach outside, through `outbound`.

## Requirements

- Docker Engine with the Compose plugin (`docker compose`).
- Ruby 3.4 on the host to run `bin/setup-deploy` once, or run it in a Ruby
  container (shown below).
- A TLS reverse proxy (Caddy, nginx, Traefik) on the host for the public
  address.
- The FFmpeg service source: by default Compose builds it from
  `https://github.com/Rionquosue/FFMPEG_container.git#main`. That repository
  is private, so either let Docker use your GitHub credentials or clone it
  next to SignalCraft and set `FFMPEG_BUILD_CONTEXT` (below).

## 1. Create the configuration and secrets

Run once, from the repository root:

```bash
bin/setup-deploy --public-url https://social.example.org
# optional: --media-url https://media.example.org   (needed for Instagram)
```

Without Ruby on the host:

```bash
docker run --rm -v "$PWD":/src -w /src -e SIGNALCRAFT_MEDIA_LIBRARY ruby:3.4-slim \
  bin/setup-deploy --public-url https://social.example.org
```

It writes these files and never overwrites one that exists:

| Path | Contents |
|---|---|
| `deploy/config/signalcraft.yml` | Operator settings: public address, database, FFmpeg, quotas |
| `deploy/config/secrets/database_password` | Password of `signalcraft_app`, the runtime database role |
| `deploy/config/secrets/database_migrator_password` | Password of `signalcraft_migrator`, which owns the schema |
| `deploy/config/secrets/secret_key_base` | Rails session and cookie key |
| `deploy/config/secrets/encryption_primary_keys` | Key that encrypts stored sign-ins and secret settings |
| `deploy/config/secrets/encryption_key_derivation_salt` | Salt for that key |
| `deploy/config/secrets/ffmpeg_api_key` | Key SignalCraft sends to the FFmpeg service |
| `deploy/secrets/ffmpeg_api_keys.json` | The FFmpeg service's list of accepted keys (the same key) |
| `deploy/medialibrary/` | The media library folder, unless `SIGNALCRAFT_MEDIA_LIBRARY` is set |

Edit `deploy/config/signalcraft.yml` for anything else, such as provider app
credentials. Secrets are only read from files (`<key>_file`); a secret written
inline stops the boot. Keep `deploy/config/` and `deploy/secrets/` out of
version control.

The media library must be writable by UID 10001, the user the containers run
as. `bin/setup-deploy` sets that when run as root; otherwise run:

```bash
sudo chown 10001:10001 deploy/medialibrary
```

## 2. Build and start

```bash
docker compose -f deploy/compose.yaml up -d --build
```

The build context is the repository root (`..` from `deploy/`). The build:

1. installs the gems, including every plugin under `plugins/`;
2. precompiles the assets with throwaway settings that are deleted afterwards,
   so no configuration or secret is baked into the image;
3. writes `plugins/.lock.json`, a fingerprint of the plugins folder.

Check it:

```bash
docker compose -f deploy/compose.yaml ps            # migrate: Exited (0); the rest healthy
docker compose -f deploy/compose.yaml logs migrate  # migrations and plugin records
curl -fsS http://127.0.0.1:3000/health/ready
```

Environment variables read by the compose file:

| Variable | Default | Use |
|---|---|---|
| `SIGNALCRAFT_VERSION` | `latest` | Tag of the `signalcraft` image |
| `SIGNALCRAFT_MEDIA_LIBRARY` | `./medialibrary` (that is, `deploy/medialibrary`) | Host folder of the media library |
| `FFMPEG_BUILD_CONTEXT` | the FFmpeg GitHub repository | A local clone, such as `../../FFMPEG_container` |
| `FFMPEG_VERSION` | `latest` | Tag of the `ffmpeg-service` image |

Put them in `deploy/.env` or export them before running `docker compose`.

## 3. Volumes and mounts

### Host directories

| Host path (relative to `deploy/`) | Container path | Services | Mode | Back up |
|---|---|---|---|---|
| `config/signalcraft.yml` | `/var/www/signalcraft/config/signalcraft.yml` | migrate, web, media, worker | read-only | yes |
| `config/secrets/` | `/var/www/signalcraft/config/secrets` | migrate, web, media, worker | read-only | yes, needed to restore |
| `${SIGNALCRAFT_MEDIA_LIBRARY:-./medialibrary}` | `/var/www/signalcraft/medialibrary` | migrate, web, media, worker | read-write, UID 10001 | yes |
| the same media library | `/library` | fingerprint | read-only | (same folder) |
| `postgres-init/` | `/docker-entrypoint-initdb.d` | postgres | read-only | no, part of the repository |

### Named volumes

| Volume | Container path | Back up |
|---|---|---|
| `postgres_data` | `/var/lib/postgresql/data` (postgres) | yes, with `pg_dump` (below) |

### Compose secrets

| Secret | From | Service |
|---|---|---|
| `database_password` | `config/secrets/database_password` | postgres (creates `signalcraft_app`) |
| `database_migrator_password` | `config/secrets/database_migrator_password` | postgres |
| `ffmpeg_api_keys` | `secrets/ffmpeg_api_keys.json` | ffmpeg |

### Not volumes

- **`tmp/`, `log/` and `/tmp`** are tmpfs mounts, because the application
  containers have a read-only root filesystem. Nothing in them survives a
  restart; logs go to `docker compose logs`.
- **`plugins/`** is baked into the image at build time. It does not need a
  volume. You may mount it read-only so the host can see what is installed,
  but it must be the same folder the image was built from:

  ```yaml
  # under x-signalcraft volumes:, optional
  - ../plugins:/var/www/signalcraft/plugins:ro
  ```

  If the mounted folder differs from the build, the containers refuse to
  start ("plugins directory differs from the image build"). Plugin code is
  only ever loaded from what was bundled when the image was built.
- **The application code** (`/var/www/signalcraft`) is never mounted in
  production.

The PostgreSQL data lives in `postgres_data`. `deploy/postgres-init/` runs only
the first time that volume is created, to make the `signalcraft_app` role.
Changing the passwords afterwards means changing them in PostgreSQL too.

## 4. Reverse proxy

Send the public address to `127.0.0.1:3000` (web), except these paths, which go
to `127.0.0.1:3001` (media):

- `/uploads/*`
- `/media/*`
- `/fetch/*`
- `/integrations/*/relay/v1/deliveries` (relay long-polling)

A Caddy example:

```caddyfile
social.example.org {
	@media path /uploads/* /media/* /fetch/* /integrations/*/relay/v1/deliveries
	reverse_proxy @media 127.0.0.1:3001
	reverse_proxy 127.0.0.1:3000
}
```

Allow large request bodies on the media routes (uploads are sent in chunks)
and long read timeouts on the relay route.

## 5. Adding a plugin

Each plugin (addon) is a Ruby gem in its own folder under `plugins/`, named
after its id:

```
plugins/
  deviantart/
    signalcraft_plugin.yml   manifest: id, kind, auth, hosts, endpoints, settings
    deviantart.gemspec
    lib/...
```

Packaging is described in [plugins/README.md](../plugins/README.md), and the
manifest, credential and settings format in
[docs/for_agents/plugin_standard.md](for_agents/plugin_standard.md).

To install it:

1. **Copy the plugin folder** into `plugins/<id>/`. Review the code first: it
   runs inside the application.
2. **Update `Gemfile.lock`.** The `Gemfile` loads every `plugins/*/*.gemspec`,
   and the image installs in deployment mode, which refuses a lockfile that
   doesn't match. From the repository root:

   ```bash
   docker run --rm -v "$PWD":/src -w /src ruby:3.4-slim bundle lock
   ```

   Commit the plugin folder and `Gemfile.lock` together.
3. **Rebuild and restart:**

   ```bash
   docker compose -f deploy/compose.yaml up -d --build
   ```

   The rebuild bundles the plugin and writes a new `plugins/.lock.json`. The
   `migrate` service then runs `bin/rails signalcraft:plugins:sync`, which
   checks the plugin's manifest and records it. A manifest problem is shown in
   Settings → Plugins rather than stopping the deployment.
4. **Add its settings.** If the plugin uses an operator app (OAuth client ID
   and secret), add it under `provider_app_credentials` in
   `deploy/config/signalcraft.yml`, with the secret in its own file under
   `deploy/config/secrets/`, then restart:
   `docker compose -f deploy/compose.yaml up -d`.
   If its provider is on a private network, list the host in
   `outbound_private_hosts`.
5. **Enable it.** A workspace owner, or a member with the Plugins permission,
   enables it per workspace in Settings → Plugins, then connects accounts on
   the Accounts page.

Nothing is installed at runtime: there is no upload or download of plugins
from the web interface. Every change to `plugins/` is a rebuild.

### Updating or removing a plugin

- **Update:** replace the folder, run `bundle lock`, rebuild. The `migrate`
  run records the new version.
- **Remove:** first disable it in every workspace in Settings → Plugins (the
  page shows the affected accounts and pending publications), then delete
  the folder, run `bundle lock` and rebuild. Its accounts stay in the database
  but can't publish until a plugin with the same id is installed again.

## Updating SignalCraft

```bash
git pull
docker compose -f deploy/compose.yaml up -d --build
```

`migrate` runs the new migrations before the other roles start. Before a
release, `bin/rollback-check <previous-release-ref>` checks that the previous
image still runs against the migrated database.

## Backups

Back up these three together; a restore needs all of them from the same time:

1. **The database:**

   ```bash
   docker compose -f deploy/compose.yaml exec -T postgres \
     pg_dump -U signalcraft_migrator -d signalcraft -Fc > signalcraft.dump
   ```

2. **`deploy/config/`**, including `secrets/`. Without
   `encryption_primary_keys` and `encryption_key_derivation_salt`, the
   stored sign-ins and secret settings in the database can't be read.
3. **The media library** folder.

`deploy/secrets/ffmpeg_api_keys.json` can be regenerated from
`deploy/config/secrets/ffmpeg_api_key`, but it is simplest to keep it too.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Containers exit with "plugins directory differs from the image build" | A mounted `plugins/` folder changed after the build. Rebuild, or remove the mount. |
| Build fails at `bundle install` with a frozen or changed lockfile | A plugin was added, changed or removed without `bundle lock`. Run it and rebuild. |
| Containers exit listing configuration problems | `signalcraft.yml` or a secret file is missing or invalid. Every problem is printed at once in `docker compose logs`. |
| Uploads fail with permission errors | The media library isn't owned by UID 10001: `sudo chown -R 10001:10001 <folder>`. |
| `migrate` fails on the first start | PostgreSQL wasn't ready or the init script failed. If the passwords changed after `postgres_data` was created, update them in PostgreSQL or recreate the volume. |
| `ffmpeg` fails to build | The FFmpeg repository is private. Clone it and set `FFMPEG_BUILD_CONTEXT`. |

Print the loaded settings, with secrets redacted:

```bash
docker compose -f deploy/compose.yaml exec web bin/rails signalcraft:check_config
```
