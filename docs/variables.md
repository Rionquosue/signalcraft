# Variables

Every setting, environment variable, secret file and recurring job, sorted
A–Z within each section. Update this file in the same commit as any change to
them.

## Settings

Declared in `lib/signal_craft/settings.rb`. Each can be set in
`config/signalcraft.yml` (lowercase key) or the environment (uppercase key);
the environment wins. Secrets are read only from files: `<key>_file` in the
YAML or `<KEY>_FILE` in the environment.

| Name (YAML / environment) | Type | Use | Used in |
|---|---|---|---|
| `bcrypt_cost` / `BCRYPT_COST` | integer | Default `12`. | `config/initializers/passwords.rb` |
| `bot_burst_threshold` / `BOT_BURST_THRESHOLD` | integer | Default `20`. | `app/services/links/clicks.rb` |
| `bot_user_agents` / `BOT_USER_AGENTS` | list | User-agent fragments of preview fetchers and crawlers (case-insensitive). | `app/services/links/clicks.rb` |
| `click_raw_retention_days` / `CLICK_RAW_RETENTION_DAYS` | integer | Default `90`. | `app/services/links/clicks.rb` |
| `database_host` / `DATABASE_HOST` | string | Required. | `config/database.yml` |
| `database_name` / `DATABASE_NAME` | string | Required. | `config/database.yml` |
| `database_password` / `DATABASE_PASSWORD` | string | Optional: local servers may use trust or peer authentication. Secret: read only from `database_password_file` / `DATABASE_PASSWORD_FILE`. | `config/database.yml` |
| `database_pool` / `DATABASE_POOL` | integer | Default `5`. | `config/database.yml` |
| `database_port` / `DATABASE_PORT` | integer | Default `5432`. | `config/database.yml` |
| `database_sslmode` / `DATABASE_SSLMODE` | enum | Required. | `config/database.yml` |
| `database_user` / `DATABASE_USER` | string | Required. | `config/database.yml` |
| `default_timezone` / `DEFAULT_TIMEZONE` | timezone | Default `"America/Toronto"`. | `web/helpers/application_helper.rb`, `app/controllers/calendar_controller.rb`, `web/views/queue_moves/new.html.erb`, `web/views/history/index.html.erb`, `web/views/posts/new.html.erb`, `web/views/channel_queues/resume_preview.html.erb`, `web/views/drafts/index.html.erb`, `web/views/accounts/_stores.html.erb`, `web/views/dashboard/show.html.erb`, `web/views/dashboard/_column.html.erb`, `web/views/calendar/show.html.erb`, `web/views/insights/show.html.erb`, `app/models/workspace.rb`, `app/models/social_account.rb`, `app/models/channel_queue.rb` |
| `dispatch_interval_seconds` / `DISPATCH_INTERVAL_SECONDS` | integer | Default `15`. | `config/recurring.yml` |
| `encryption_key_derivation_salt` / `ENCRYPTION_KEY_DERIVATION_SALT` | string | Required. Secret: read only from `encryption_key_derivation_salt_file` / `ENCRYPTION_KEY_DERIVATION_SALT_FILE`. | `config/application.rb` |
| `encryption_primary_keys` / `ENCRYPTION_PRIMARY_KEYS` | list | Several primary keys may be supplied (one per line) during key rotation; Rails encrypts with the last and decrypts with any. Required. Secret: read only from `encryption_primary_keys_file` / `ENCRYPTION_PRIMARY_KEYS_FILE`. | `config/application.rb` |
| `ffmpeg_api_key` / `FFMPEG_API_KEY` | string | Secret: read only from `ffmpeg_api_key_file` / `FFMPEG_API_KEY_FILE`. | `app/services/media.rb` |
| `ffmpeg_base_url` / `FFMPEG_BASE_URL` | url | Default `"http://ffmpeg:8080"`. | `app/services/media.rb` |
| `insights_min_orders` / `INSIGHTS_MIN_ORDERS` | integer | Default `5`. | `app/controllers/insights_controller.rb`, `web/views/insights/_revenue.html.erb` |
| `insights_min_posts` / `INSIGHTS_MIN_POSTS` | integer | Default `5`. | `app/controllers/insights_controller.rb`, `web/views/insights/_revenue.html.erb` |
| `max_range_response_bytes` / `MAX_RANGE_RESPONSE_BYTES` | integer | Default `8_388_608`. | `app/services/media/preview.rb` |
| `max_upload_bytes` / `MAX_UPLOAD_BYTES` | integer | Default `268_435_456`. | `app/services/media/uploads.rb` |
| `max_uploads_per_user` / `MAX_UPLOADS_PER_USER` | integer | Default `2`. | `app/services/media/uploads.rb` |
| `media_chunk_bytes` / `MEDIA_CHUNK_BYTES` | integer | Size of upload chunks, held in PostgreSQL until the upload completes. Default `2_097_152`. | `app/services/media/uploads.rb` |
| `media_library_path` / `MEDIA_LIBRARY_PATH` | string | The pooled media library (02, Media library); a relative path is taken from the app root. Default `/var/www/signalcraft/medialibrary`. | `app/services/media/library.rb`, `bin/dev-config` |
| `media_processing_deadline_minutes` / `MEDIA_PROCESSING_DEADLINE_MINUTES` | integer | Processing requests active longer than this are abandoned (11-5). Default `60`. | `app/services/media/processor.rb` |
| `missed_schedule_grace_seconds` / `MISSED_SCHEDULE_GRACE_SECONDS` | integer | Default `900`. | `app/services/scheduling/lateness.rb`, `app/models/channel_queue.rb` |
| `outbound_private_hosts` / `OUTBOUND_PRIVATE_HOSTS` | list | Private hosts addons may reach, such as a LAN-only Mastodon instance (02, Security and operations), and the only hosts outside a manifest's `hosts` that an addon config's endpoints may name (a proxy, a test server). Everything private is blocked otherwise. | `lib/signal_craft/http_client.rb`, `lib/signal_craft/plugins/config.rb` |
| `password_hash_algorithm` / `PASSWORD_HASH_ALGORITHM` | enum | Default `"bcrypt"`. | `config/initializers/passwords.rb` |
| `provider_app_credentials` / `PROVIDER_APP_CREDENTIALS` | string | **Superseded** by `credentials` in `config/plugins/<id>.yml`. Read once by `signalcraft:plugins:config` to fill a config file it creates for the first time (an older TikTok `client_key` becomes `client_id`), then encrypted there; nothing else reads it. JSON: { "x": { "client_id": "...", "client_secret": "..." } }. Secret: read only from `provider_app_credentials_file` / `PROVIDER_APP_CREDENTIALS_FILE`. | `lib/signal_craft/plugins/config.rb` |
| `provider_budgets` / `PROVIDER_BUDGETS` | budget_map | **Superseded** by `monthly_budget_usd` in `config/plugins/<id>.yml`; read once, the same way. US dollars per addon, e.g. { "x" => 25 }. Default `{}`. | `lib/signal_craft/plugins/config.rb` |
| `provider_endpoints` / `PROVIDER_ENDPOINTS` | endpoint_map | **Superseded** by `endpoints` in `config/plugins/<id>.yml`; read once, the same way. { "x": { "api": "https://proxy.example.org/x" } }. Default `{}`. | `lib/signal_craft/plugins/config.rb` |
| `provider_pending_timeout_seconds` / `PROVIDER_PENDING_TIMEOUT_SECONDS` | integer | Default `3600`. | `app/services/publishing/claimer.rb` |
| `public_base_url` / `PUBLIC_BASE_URL` | url | Required. | `app/controllers/relay_pull_controller.rb`, `app/controllers/integrations_controller.rb`, `app/services/accounts/connection.rb`, `app/models/tracked_link.rb`, `app/models/relay_media_grant.rb`, `config/application.rb`, `config/environments/production.rb` |
| `public_media_base_url` / `PUBLIC_MEDIA_BASE_URL` | url | — | `app/models/signed_media_url.rb` |
| `relay_long_poll_max` / `RELAY_LONG_POLL_MAX` | integer | Relay pull requests that may wait for a delivery at once, per process (11-8). Default `8`. | `app/services/publishing/relay_pull.rb` |
| `publish_concurrency` / `PUBLISH_CONCURRENCY` | integer | Default `2`. | `config/queue.yml` |
| `rails_max_threads` / `RAILS_MAX_THREADS` | integer | Default `3`. | `config/puma.rb`, `config/database.yml` |
| `relay_media_base_url` / `RELAY_MEDIA_BASE_URL` | url | Where relays fetch delivery media (10); defaults to PUBLIC_BASE_URL. May be a private address such as http://web:3000 on a shared Docker network. | `app/models/relay_media_grant.rb` |
| `secret_key_base` / `SECRET_KEY_BASE` | string | Required. Secret: read only from `secret_key_base_file` / `SECRET_KEY_BASE_FILE`. | `config/application.rb` |
| `signed_media_url_ttl_seconds` / `SIGNED_MEDIA_URL_TTL_SECONDS` | integer | How long a signed provider-fetch URL stays valid (02, Signed provider fetches). Default `3600`. | `app/models/signed_media_url.rb` |
| `store_poll_minutes` / `STORE_POLL_MINUTES` | integer | Default `15`. | `app/services/stores/importer.rb` |
| `tracked_links` / `TRACKED_LINKS` | enum | Off on LAN-only deployments, where PUBLIC_BASE_URL is not reachable from the internet. Default `"on"`. | `app/services/links/tracker.rb` |
| `web_concurrency` / `WEB_CONCURRENCY` | integer | Default `1`. | `config/puma.rb` |
| `workspace_media_quota_bytes` / `WORKSPACE_MEDIA_QUOTA_BYTES` | integer | Required. The quota new workspaces start with (`workspaces.media_quota_bytes`). | `app/services/media/uploads.rb`, `web/views/media_assets/index.html.erb`, `app/models/workspace.rb` |

## Other environment variables

| Name | Use | Used in |
|---|---|---|
| `BUNDLE_GEMFILE` | Gemfile to load (Bundler default otherwise). | `config/boot.rb` |
| `CI` | Set in CI: stricter test settings and no development secrets. | `config/environments/test.rb`, `bin/dev-config`, `bin/check-schema-sync` |
| `FFMPEG_BUILD_CONTEXT` | Compose only: where to build the FFmpeg service image from. | `deploy/compose.yaml` |
| `FFMPEG_VERSION` | Compose only: FFmpeg service image tag. | `deploy/compose.yaml` |
| `JOB_CONCURRENCY` | Number of Solid Queue worker processes. | `config/queue.yml` |
| `MEDIA_MAX_THREADS` | Puma threads for the media role. | `config/puma_media.rb` |
| `PIDFILE` | Puma PID file. | `config/puma.rb`, `config/puma_media.rb` |
| `PORT` | Puma listen port. | `config/puma.rb`, `config/puma_media.rb` |
| `RAILS_ENV` | Rails environment. | `Dockerfile`, `bin/dev-config`, `test/test_helper.rb` |
| `RAILS_LOG_LEVEL` | Production log level. | `config/environments/production.rb` |
| `SIGNALCRAFT_FINGERPRINT_URL` | Worker-only private fingerprint service URL. | `app/jobs/fingerprint_job.rb`, `deploy/compose.yaml` |
| `SIGNALCRAFT_MEDIA_LIBRARY` | Compose only: host folder mounted as the media library (default `deploy/medialibrary`). | `deploy/compose.yaml`, `bin/setup-deploy` |
| `SIGNALCRAFT_RELEASE` | Release label recorded with process heartbeats. | `app/models/process_heartbeat.rb` |
| `SIGNALCRAFT_ROOT` | Application root outside Rails. | `lib/signal_craft.rb`, `Dockerfile` |
| `SIGNALCRAFT_VERSION` | Compose only: SignalCraft image tag. | `deploy/compose.yaml` |
| `USER` | Current user, for development database defaults and the image user. | `bin/dev-config`, `Dockerfile` |

Test-only variables: `SC_TEST_COMPOSE` selects the Rails test Compose file. `SC_REAL_CROP_DIR` and `SC_CROP_FIXTURES` belong to the automatic publishing test. `SC_FIXTURE_PIXEL_LIMIT`, `SC_FIXTURE_ENCODERS` and `SC_FIXTURE_QUEUE` are used by its disposable media test stacks.

## Secret files

Development secrets are written to `config/secrets/` by `bin/dev-config`;
deployment secrets by `bin/setup-deploy`. None are committed.

| File | Use | Used in |
|---|---|---|
| `config/secrets/database_migrator_password` | Password of the migrating database role (owner of the schema). | `deploy/compose.yaml`, `bin/setup-deploy` |
| `config/secrets/database_password` | `database_password` setting: the application database role. | `deploy/compose.yaml`, `bin/dev-config`, `bin/setup-deploy` |
| `config/secrets/encryption_key_derivation_salt` | `encryption_key_derivation_salt` setting. | `bin/dev-config`, `bin/setup-deploy` |
| `config/secrets/encryption_primary_keys` | `encryption_primary_keys` setting (one key per line during rotation). | `bin/dev-config`, `bin/setup-deploy` |
| `config/secrets/ffmpeg_api_key` | `ffmpeg_api_key` setting: this app's key for the FFmpeg service. | `bin/setup-deploy` |
| `config/secrets/provider_app_credentials` | `provider_app_credentials` setting (JSON); superseded, read once to fill new addon config files. Delete it once `config/plugins/` holds the credentials. | Operator-supplied |
| `config/secrets/secret_key_base` | `secret_key_base` setting. | `bin/dev-config`, `bin/setup-deploy` |
| `deploy/secrets/ffmpeg_api_keys.json` | The FFmpeg service's accepted consumer keys. | `deploy/compose.yaml`, `bin/setup-deploy` |

## Addon config files

One per addon that makes HTTP requests, in `config/plugins/` (development) or
`deploy/config/plugins/` (Compose, mounted at `/var/www/signalcraft/config/plugins`,
writable only by the migrate role). Gitignored. Format and every key:
`docs/plugins/configuration.md`.

| File | Use | Written by |
|---|---|---|
| `plugins/<id>/config.defaults.yml` | The addon's shipped defaults: `endpoints`, credential names, `rate_limits`, `metrics_poll_after`, `monthly_budget_usd`. No secrets. Committed with the addon. | The addon's author |
| `config/plugins/<id>.yml` | The deployment's copy, mode 0600. Values set here are kept when it is regenerated; `credentials` values are encrypted (`enc:v1:`, AES-256-GCM, a random salt per value, key derived from `encryption_primary_keys`). | `bin/rails signalcraft:plugins:config` (migrate role), `bin/rails "signalcraft:plugins:credential[<id>,<key>]"` |

## Recurring jobs

Defined in `config/recurring.yml` (Solid Queue). Overlapping runs are harmless.

| Name | Schedule | Job |
|---|---|---|
| `clear_solid_queue_finished_jobs` | Every hour at minute 12 (production only) | Solid Queue cleanup |
| `dispatch` | Every `dispatch_interval_seconds` | `DispatchJob` |
| `fingerprint_index` | Every minute | `FingerprintJob` |
| `insights_nightly` | Every day at 2:41am | `InsightsJob` |
| `media_cleanup` | Every day at 3:17am | `MediaCleanupJob` |
| `media_library_scan` | Every 10 minutes | `MediaLibraryScanJob` |
| `media_processing` | Every 2 seconds | `MediaProcessingJob` |
| `metrics_polling` | Every 5 minutes | `MetricsPollingJob` |
| `store_import` | Every minute | `StoreImportJob` |
