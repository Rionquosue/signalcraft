# Developing SignalCraft

This is the Rails application described in `design specifications/02_Rails_Container_Design.md`, with all ten addons (sheets 02-1 to 02-10).

## Documentation

| Where | What |
|---|---|
| [`docs/features/`](docs/features/README.md) | One document per built feature: what it does, how to use it, how it works, code, settings, tests, what's missing |
| [`design specifications/11_Remaining_Features.md`](design%20specifications/11_Remaining_Features.md) | Spec sheets 11-1 to 11-11 for everything not built yet, with a suggested order |
| [`docs/for_agents/`](docs/for_agents/for_agents.md) | Rules for AI agents and coding tools |
| [`docs/filestructure.md`](docs/filestructure.md), [`docs/variables.md`](docs/variables.md), [`docs/classes.md`](docs/classes.md) | Indexes of folders, settings and other variables, and classes |
| [`ACCEPTANCE.md`](ACCEPTANCE.md) | Acceptance criteria of sheets 02 and 05 and how each is verified |

## What exists so far

| Area | Status |
|---|---|
| Rails 8.1 application skeleton (Hotwire, Propshaft, import maps, Solid Queue in the app database) | Done |
| Operator configuration: `config/signalcraft.yml`, environment variables and secret files, validated at boot | Done, tested |
| Addon discovery: manifest validation, plugins directory scanning, build lock, database sync | Done, tested |
| Database: full schema from sheet 08 as the first migration, plus Solid Queue tables | Done |
| Core models: users, sessions, login throttling, workspaces, memberships, invitations, addons, social accounts, queues, posts, targets, media assets, publishing intents and attempts, audit and outbox | Done |
| Composer: shared draft, one target per account, schedule table (Queue / Fixed time / Now), "schedule ready only", publish-now confirmation (sheet 05) | Done, tested |
| Per-platform editing: account tabs, "Edited for {platform}", Reset to shared, Copy to new draft for in-flight targets | Done, tested (text only; media and addon options wait for uploads and addon settings) |
| Queue slots with DST rules (`Scheduling::SlotCalendar`, `Scheduling::WallClock`), slot editor with ten-occurrence preview | Done, tested |
| Slot assignment, reorder with preview and version check, Move up/down, pause and resume with preview (`Scheduling::QueueAllocator`, `ChannelQueue`) | Done, tested |
| Grace window and missed schedules (`Scheduling::Lateness`) | Done, tested |
| Dispatcher: outbox drain, claims with leases and fencing tokens, publish intents and snapshots, result mapping, retries, throttles, stale-lease recovery, reconciliation (`app/services/publishing`, `DispatchJob` every `DISPATCH_INTERVAL_SECONDS`) | Done, tested against a fake addon |
| Sign-in and sign-out with digest-only session tokens, login throttling and auditing | Done |
| Queue page: account columns, queue cards with sheet 05 status language | Done, tested |
| Health endpoints `/health/live` and `/health/ready` | Done |
| Docker image, entrypoint and the single-unit deployment (`deploy/compose.yaml`: PostgreSQL, migrate, web, media, worker and the FFmpeg service on internal networks; `bin/setup-deploy` generates config and secrets with matching FFmpeg keys) | Built and tested end to end with `bin/deploy-smoke` |
| FFmpeg client: streamed multipart uploads from library files, polling, resumable verified downloads, retries, restart recovery, remote cleanup (`SignalCraft::FfmpegClient`, `app/services/media`, `MediaProcessingJob` every 2 seconds) | Done, tested against a fake service and the real FFmpeg service |
| Chunked, resumable uploads (`/uploads`, `Media::Uploads`, upload Stimulus controller) with size, per-user and workspace quota limits, 24-hour expiry and automatic validation; Media page; ranged previews of validated media with safety headers (`/media/:id`, `Media::Preview`) | Done, tested (including a browser upload) |
| Media library (02, Media library; schema 1.4): every original and modified version is a plain file in `/var/www/signalcraft/medialibrary` with a readable name (`tortilla_modified_webp_1920x1080.webp`); per-workspace index; platforms each version was made for (`media_asset_targets`); versions reused across workspaces; scan every 10 minutes imports new files from all subfolders, links hand-placed versions to their source, marks missing files and follows moves (`Media::Library`, `Media::LibraryScan`) | Done, tested, including the deployment smoke test |
| Shared media in the composer: pick ready uploads, order and alt text; shown in the per-account preview | Done, tested |
| Accounts page; connecting through addons with host-owned OAuth state (single-use, session-bound, 10 minutes) and PKCE, or a declarative credential form for app passwords and API keys; reconnect must match the same provider account; disconnect deletes the stored sign-in (`Accounts::Connection`, `/integrations/{plugin_id}/…`) | Done, tested against a fake addon |
| Credential refresh under the account lease with a version check, before expiry and after `AuthenticationExpired` (`Accounts::CredentialRefresh`); re-encryption after key rotation (`bin/rails signalcraft:reencrypt`) | Done, tested |
| Host HTTP client for addons (`SignalCraft::HttpClient`): HTTPS, checked destinations without DNS rebinding, revalidated redirects, size and time limits; `outbound_private_hosts` allowlist | Done, tested |
| Bluesky addon (`plugins/bluesky`, 02-5): app-password sign-in with session refresh and app-password fallback, text posts with link facets and grapheme limits, rate limits, reconciliation after a lost response | Done, tested end to end against a fake PDS, including images, video (11-9) and metrics; atproto OAuth (11-9) tested against a fake authorization server |
| Settings → Plugins (owner-only): version, compatibility and load problems, affected accounts and pending publications, enable/disable with impact and audit, declarative addon settings with encrypted secrets | Done, tested |
| Mastodon addon (`plugins/mastodon`, 02-6): one OAuth app per server registered on first connection, PKCE sign-in, per-server character limits, visibility and content-warning settings, idempotent statuses, reconciliation, revocation | Done, tested end to end against a fake server, including media |
| Checkpoints carried to the next attempt of the same intent when the previous one sent nothing, so retried resumable uploads continue | Done, tested with TikTok and YouTube |
| Media preparation before publishing (`Publishing::MediaPreparation`): addon-requested adjusted copies made with the FFmpeg service, protected images blocked instead of altered, provider uploads through `prepare_media` with encrypted, reused handles and pending polling; waiting is not counted as a retry | Done, tested with Bluesky images and Mastodon images (including 202 processing) |
| Signed provider-fetch URLs (`/fetch/{token}`, `SignedMediaUrl`, `context.media_signed_url`): only with `public_media_base_url`, one asset each, digest-only tokens, expiry (`signed_media_url_ttl_seconds`), revocation, fetch counters, daily cleanup; fetch-only providers are blocked as `fetch_url_unavailable` without a public origin | Done, tested |
| X addon (`plugins/x`, 02-4): operator-registered app (`credentials` in `config/plugins/x.yml`), PKCE with rotating refresh tokens, weighted 280-character limit, images and resumable chunked video with processing polls, alt text, reconciliation | Done, tested end to end against a fake API |
| Instagram addon (`plugins/instagram`, 02-1): Instagram Login with 60-day tokens, JPEG and MP4 copies, containers from signed URLs (single, reel, story, carousel) created at publish time, status polling through reconciliation, `media_publish`, daily publishing limit | Done, tested end to end against a fake Graph API |
| TikTok addon (`plugins/tiktok`, 02-2): PKCE through the operator's app, creator-info checks, private-only until the app is audited, FILE_UPLOAD in Content-Range chunks with progress checkpoints, fresh upload after an expired URL, publish status polling | Done, tested end to end against a fake API, including photo posts (11-10) |
| YouTube addon (`plugins/youtube`, 02-3): PKCE with offline access through the operator's Google project, title from the setting or the first line, resumable uploads that resume from YouTube's confirmed offset, shared daily quota as a provider-app rate limit until midnight Pacific, reconciliation from the uploads playlist | Done, tested end to end against a fake API |
| Relay protocol, push mode (`SignalCraft::RelayAddon`, sheet 10): connect with relay URL, destination and token; destination limits and options as capabilities; idempotent deliveries with single-delivery media URLs (`/integrations/{plugin_id}/relay/media/{token}`, `relay_media_base_url`); polling queued deliveries; relay error shape mapped to delivery states | Done, tested against a fake relay |
| Discord (`plugins/discord_yagpdb`, 02-9) and Telegram (`plugins/telegram_bot`, 02-10) addons on the relay base, push mode | Done |
| Relay pull mode (`Publishing::RelayPull`, `RelayPullController`, `/integrations/{plugin_id}/relay/v1`): link tokens shown once and stored as digests, destinations reported by the relay become accounts, 120-second leases with extend, idempotent results, expired leases become unknown and are never reissued | Done, tested with Telegram; long-polling (waiting up to 25 s when nothing is due) not yet |
| Paid-API budgets (`Publishing::Budget`, `provider_usage`): estimate reserved under the month's lock before sending, committed after, released when nothing was sent; no budget or not enough left blocks as `budget_exhausted`; composer shows the price | Done, tested with X |
| History (outcomes with attempt details and service links), Calendar (week and month, display timezone, agenda on narrow screens) and Drafts pages | Done, tested; calendar drag-to-reschedule not yet |
| Tracked links (09): approved destinations in each target's text replaced with its own `/r/{code}` link when the snapshot is taken (not on profile-only platforms, not when `tracked_links` is off); redirect with UTM tags and `no-store`; clicks classified as human or bot (known agents, non-browser requests, publish bursts) with a daily-rotating visitor digest, referrer host only, daily totals; raw clicks and old secrets cleaned up; Settings → Tracked links for approved sites | Done, tested; composer "Track clicks" toggle and profile links not yet |
| Post metrics (09): schedule from publish time (1 h, 6 h, 24 h, 3 d, 7 d, 30 d; X at 24 h and 7 d; capped by `metrics_max_age_days`), `MetricsPollingJob` every 5 minutes, up to 100 posts per account per call, snapshots and poll costs (X reads count toward the budget), failures delay without touching publish state; `fetch_metrics` in Bluesky, Mastodon, X, YouTube, Instagram and TikTok | Done, tested against each fake service |
| Insights page, Post performance: latest metric per key under the provider's names, "not reported" rather than zero, tracked-link clicks per post | Done, tested |
| Stores (04 commerce contract, 09): Accounts → Stores to connect, set fee estimates and import; `StoreImportJob` imports products every 6 hours and orders every `store_poll_minutes`, deduplicated with refunds updated, estimated fees marked, import problems listed; links to store product pages are tracked and tied to the product | Done, tested with itch.io |
| itch.io addon (`plugins/itch_io`, 02-7): API key with an unscoped-key warning, games as products, purchases with price parsing per currency, quantity, buyer email (and itch.io account when present) kept as a customer, per-game cursor with a one-hour overlap | Done, tested against a fake API |
| Jinxxy addon (`plugins/jinxxy`, 02-8, Creator API 1.2.2): API key, products, orders polled with details fetched only for new or changed orders, at most 25 per import and stopping near the rate limit, refunds and partial refunds from the payment status, codes used from discount items, buyer, checkout answers and license keys kept as a customer, discount attribution codes linked to a social account | Done, tested against a fake API built from the reference; amount units, refunded amounts and order currency are inferred and still to check with a real key |
| Revenue by source (09): ECB reference rates (nightly, converted through EUR, up to 7 days stale, otherwise excluded and flagged); attribution model v1 per order line (code 100%, click share by age with the workspace's half-life and window, or unattributed; shares sum to 1), recomputed nightly and when orders arrive; per platform and account posts, human clicks, orders, net revenue in the reporting currency, costs (paid API usage and manual monthly costs), profit and profit per post; "Not enough data" and "Where to focus" | Done, tested |
| Customers (11-12; schema 1.7): buyers kept from store orders, matched across stores by email or the store's customer ID; checkout answers (such as Discord or VRChat usernames) per order and latest per customer; license keys; all encrypted. Accounts → Customers lists and searches them (email, name, username, answer), shows each customer's stores, answers, orders and license keys; owners export CSV and forget a customer (both audited) | Done, tested |

## What's left

Each item has a spec sheet; the index (`design specifications/11_Remaining_Features.md`) suggests an order.

| Sheet | Feature |
|---|---|
| 11-1 | Done |
| 11-2 | Done |
| 11-3 | Done (mouse, keyboard and long-press on touch screens) |
| 11-4 | Done |
| 11-5 | Done |
| 11-6 | Done |
| 11-7 | Done (accent-insensitive only where the `unaccent` extension is installed) |
| 11-8 | Done |
| 11-9 | Done; atproto OAuth is tested against a fake authorization server and still to verify with Bluesky |
| 11-10 | Done; photo limits and the init endpoint still to verify against TikTok's documentation |
| 11-11 | Done: the CI smoke job passes, `bin/rollback-check` rehearsed, Jinxxy checked against its API reference (inferred points in 02-8 still to check with a real key) |
| 11-12 | Customers and the Customers page done; the mailing-list module is planned only |

### Media processing

`Media.validate!(asset)` queues a `metadata` request for an uploaded original; the result sets its verified content type, media kind and probe data, or rejects it. `Media.request!(asset, operation:, output_format:, variant_key:, parameters:)` queues a variant. `MediaProcessingJob` claims due `processing_requests` with SKIP LOCKED and a lease that also fences every later write, then:

- streams the source file from the media library to `POST /v1/jobs` under the request's idempotency key;
- polls every 2 seconds with jitter;
- streams the result into the library's hidden `.incoming` folder, resuming an interrupted download with a byte range after the bytes already received;
- verifies the size and SHA-256, moves the file beside its source under its modified-version name, commits the asset, and only then deletes the remote job.

When another workspace already has the same version of the same file, `Media.request!` indexes that file instead of processing again.

Retryable failures (network, 429/503, `processing_timeout`, `resource_limit`, `processing_failed`, a job lost in a processor restart) resubmit under a new idempotency key with capped backoff, up to five attempts. Validation errors fail at once. Finished jobs whose remote copy was not confirmed deleted are retried by `Media::RemoteCleanup` on every pass.

Point `ffmpeg_base_url` and `ffmpeg_api_key_file` (in `config/signalcraft.yml`) at a running FFmpeg service. Without a key, media requests wait and nothing else is affected.

Jobs still active after `media_processing_deadline_minutes` are abandoned. An upload with the same bytes as a ready original links to that original (sheet 11-5).

### Known limits of the publishing path

- Addons that only fetch media by URL (Instagram, TikTok) need `public_media_base_url`, served by the media role.
- An addon only publishes when its workspace has enabled it in Settings → Plugins.
- The composer has no autosave; "Save draft" saves text and schedule choices (sheet 11-2).

## Deployment

`deploy/compose.yaml` runs everything as one unit:

| Service | Networks | Notes |
|---|---|---|
| postgres | database (internal) | PostgreSQL 16; the migrator owns the schema, `signalcraft_app` can only read and write data |
| migrate | database | runs migrations and syncs addons, then exits |
| web | frontend, database, outbound | `127.0.0.1:3000` |
| media | frontend, database | `127.0.0.1:3001`; uploads, previews and signed fetches |
| worker | database, media_processing (internal), outbound | jobs, publishing, media processing |
| ffmpeg | media_processing | built from `Rionquosue/FFMPEG_container`, or a local clone with `FFMPEG_BUILD_CONTEXT` |

```bash
bin/setup-deploy --public-url https://social.example.org   # once; never overwrites
docker compose -f deploy/compose.yaml up -d --build
```

Put a TLS reverse proxy in front of `127.0.0.1:3000`, routing `/uploads/*`, `/media/*`, `/fetch/*` and `/integrations/*/relay/v1/deliveries` to `127.0.0.1:3001`; the app only answers its public host name.

The media library is mounted at `/var/www/signalcraft/medialibrary` in the web, media and worker roles, from `deploy/medialibrary` by default (`SIGNALCRAFT_MEDIA_LIBRARY` to use another folder). `bin/setup-deploy` creates it; the containers write as UID 10001, so run the `chown` it prints if it isn't run as root.

Back up three things together: the database, `deploy/config/` (it holds the encryption keys) and the media library.

`bin/deploy-smoke` brings up a throwaway copy with prebuilt images (`signalcraft:latest`, `ffmpeg-service:latest`) and checks that every role is ready, that the web role cannot reach FFmpeg, that PostgreSQL and FFmpeg publish no ports, that the application role cannot change the schema, that an image uploaded through the media role lands in the media library under its own name and is validated by the FFmpeg service, and that a restored database backup still indexes it.

## Directory layout

In a deployment the application lives at `/var/www/signalcraft`:

| Path | Contents |
|---|---|
| `/var/www/signalcraft` | The application (this repository's root) |
| `/var/www/signalcraft/web` | Everything that draws the web UI: templates, view helpers, stylesheets and browser JavaScript |
| `/var/www/signalcraft/plugins` | Addon gems, one directory each, baked into the image at build time. See `plugins/README.md`. |
| `/var/www/signalcraft/config/signalcraft.yml` | Operator configuration, mounted read-only. Template: `config/signalcraft.example.yml`. |
| `/var/www/signalcraft/config/secrets/` | Secret files, mounted read-only. |
| `/var/www/signalcraft/medialibrary` | The pooled media library: originals and modified versions as plain files, in any subfolders. Development uses `storage/medialibrary`. |

The rest of `config/` is the application's own Rails configuration, so only `signalcraft.yml` and `secrets/` are mounted, not the whole directory.

## Configuration

Settings come from built-in defaults, then `config/signalcraft.yml`, then upper-case environment variables. Secrets are only ever read from files, named by `<key>_file` in the YAML file or `<KEY>_FILE` in the environment. An inline secret is an error. All problems are reported together and stop the boot.

```bash
bin/rails signalcraft:check_config   # validate and print settings with secrets redacted
```

The full list of settings, with types and limits, is in `lib/signal_craft/settings.rb`.

## Local setup

Requirements: Ruby 3.3 or later, PostgreSQL 13 or later with a role that can create databases.

```bash
bundle install
bin/dev-config --database-host localhost --database-user "$USER"   # throwaway config and secrets
bin/rails db:create db:migrate
bin/rails server
```

`bin/dev-config` refuses to run in production and never overwrites existing files.

Create a first user and workspace from the console:

```ruby
user = User.create!(email: "you@example.com", display_name: "You", password: "a long passphrase here")
workspace = Workspace.create!(name: "Studio")
Membership.create!(workspace: workspace, user: user, role: "owner")
```

## Tests

| Command | What it covers | Needs |
|---|---|---|
| `bin/rails test:lib` (or `ruby -Ilib -Itest test/lib/settings_test.rb`) | Settings, addon manifests, plugins directory and lock | Ruby only |
| `bin/check-schema-sync` | The migration SQL matches `design specifications/08_schema.sql` | Ruby only |
| `bin/rails test` | Models, controllers, addon sync, enum and database agreement | Gems and PostgreSQL |
| `psql -f "design specifications/08_schema_tests.sql"` | Database constraints | PostgreSQL |
| `bin/deploy-smoke` | The whole deployment, end to end | Docker and prebuilt images; runs in CI on pushes (needs the `FFMPEG_REPO_TOKEN` secret) |
| `bin/rollback-check <previous-ref>` | The previous release against this release's schema | Docker, `ffmpeg-service:latest` and `signalcraft:latest` |

CI (`.github/workflows/ci.yml`) runs the first four on every push to `main` and `dev`; all pass on `dev`. Test failures are also reported as check-run annotations (`bin/ci-annotate-failures`), grouped by cause.

## Lockfile and structure dump

- **`Gemfile.lock`** is committed for `x86_64-linux` and `aarch64-linux` (Rails 8.1.4). Add platforms with `bundle lock --add-platform`.
- **`db/structure.sql`** is committed and regenerated by `bin/rails db:migrate`. A rake hook strips `SET transaction_timeout`, which pg_dump 17 writes but PostgreSQL 16 and older reject. Production sets `schema_dump: false`: the image has no `psql`, and the migrations build the schema on an empty database.

## Database notes

- The first migration executes `db/sql/0001_core_schema.sql`, a copy of the specification's reference DDL. `bin/check-schema-sync` fails if they differ. Schema changes are made in both places, as a new migration plus an update to the specification. Because `0001` always holds the current schema, a fresh database already has each change; write later migrations so they are no-ops in that case (see `20261023000001_relax_queue_entry_slot_check.rb`).
- Lock order: a queue's `channel_queues` row is locked before any of its targets, by allocation, scheduling, claims and sends alike, so they never deadlock.
- Solid Queue's tables are created by the second migration, following Solid Queue's single-database setup (copied from solid_queue v1.7.0).
- Enum values in models must match the database's check constraints; `test/models/enum_consistency_test.rb` enforces this.
- Primary keys are UUIDv7 values generated in `ApplicationRecord`.
- Schema 1.3 added `approved_link_domains` and `visitor_digest_secrets` (sheet 08, Changes in 1.3).
- Schema 1.6 added `oauth_states.addon_state` (11-9).
- Schema 1.5 added `post_targets.track_links` (11-1) and `users.time_format` (11-6).
- Schema 1.4 added `media_assets.library_path` and `missing_at` and the `media_asset_targets` table, and moved media out of the database; `media_chunks` now holds only uploads in progress (sheet 08, Changes in 1.4).

## Passwords

Rails 8.1's `has_secure_password` supports only bcrypt, so passwords use bcrypt at the configured cost (default 12), as sheet 02 specifies for this case. Hashes are upgraded at login when the cost increases. Argon2id follows when Rails ships the `algorithm:` option.
