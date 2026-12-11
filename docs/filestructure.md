# File structure

Where things go in SignalCraft, and what each folder holds. Code layout rules
are in `for_agents/script_structure.md`.

## Rules

1. **Design specifications** (`design specifications/`) are the source of truth. Code doesn't change them; agents report when they look out of date.
2. **One folder per area.** Services, views, tests and controllers for an area use the same name (`app/services/stores/`, `web/views/stores/`, `test/services/...`).
3. **Everything that draws UI goes in `web/`**: templates in `web/views/`, view helpers in `web/helpers/`, styles in `web/stylesheets/` (one file per area, design tokens in `tokens.css`) and browser JavaScript in `web/javascript/`. Shared UI pieces are partials in `web/views/ui/`. Controllers stay in `app/controllers/`; they handle requests but draw nothing.
4. **Services** go in `app/services/<area>/`. A new area needs the owner's agreement.
5. **Framework-independent code** goes in `lib/signal_craft/` and must load without Rails.
6. **Addons** go in `plugins/<id>/` with `signalcraft_plugin.yml`, `config.defaults.yml` (if it makes requests), `signalcraft_<id>.gemspec` and `lib/signalcraft_<id>/`. First-party addons are tracked in git; only `plugins/.lock.json` is ignored.
7. **Schema** changes go in `db/sql/0001_core_schema.sql`, `design specifications/08_schema.sql` and a new file in `db/migrate/`.
8. **Media files** live only in the pooled media library (`MEDIA_LIBRARY_PATH`, `/var/www/signalcraft/medialibrary` in the image; `storage/medialibrary` in development), never in the repository or the database.
9. **Settings** are declared in `lib/signal_craft/settings.rb`; `config/signalcraft.example.yml` shows them. Secrets go in files under `config/secrets/` (development) or Docker secrets (deployment), never in the repository.
10. **Executables** go in `bin/`, without an extension, and start with a comment saying what they do.
11. **Tests** mirror the file they test under `test/`; shared fakes and helpers go in `test/support/`.
12. **Docs** for agents go in `docs/for_agents/`; feature documents in `docs/features/`; indexes (`filestructure.md`, `variables.md`, `classes.md`) in `docs/`. Owner-facing docs stay at the root. Spec sheets for unbuilt features are the 11 series in `design specifications/`.
13. When a folder or important file is added, moved or removed, update the tree below in the same commit.

## Tree

```
signalcraft/
├── README.md                  What SignalCraft is, quick start, links to docs
├── DEVELOPMENT.md             Status table, local setup, deployment, database notes
├── ACCEPTANCE.md              Manual acceptance checklist
├── Dockerfile                 Production image (web, jobs and media roles)
├── design specifications/     Authoritative design sheets 01–10, the 11 series for unbuilt features, 08_schema.sql
├── docs/
│   ├── for_agents/            Rules for AI agents: for_agents, script_structure, bugcheck, plugin_standard
│   ├── features/              One document per built feature
│   ├── plugins/               Writing an addon (worked DeviantArt example) and the addon config format
│   ├── images/                Images used by the docs
│   ├── filestructure.md       This file
│   ├── variables.md           Settings, environment variables, secret files, recurring jobs
│   └── classes.md             Index of classes and modules
├── app/
│   ├── controllers/           Thin controllers, one per page area
│   │   ├── concerns/          Shared controller code (authentication, workspace access, media)
│   │   └── settings/          Settings pages (user management, workspace, plugins, link domains)
│   ├── jobs/                  Solid Queue jobs; each calls a service
│   ├── models/                Active Record models (design specifications/08)
│   │   └── concerns/          Shared model code (digested tokens)
│   └── services/
│       ├── access/            Permissions: workspace and account authorization, default permission groups
│       ├── accounts/          Connecting accounts and refreshing credentials
│       ├── customers/         Customer list, export and forgetting
│       ├── insights/          Insights reports: revenue, attribution, exchange rates, conversion rates
│       ├── links/             Tracked links and click counting
│       ├── media/             Media library and scan, uploads, processing, previews, remote cleanup
│       ├── metrics/           Post metric polling
│       ├── publishing/        Dispatch, publish attempts, reconciliation, addon loading
│       ├── scheduling/        Queues, slots and wall-clock times
│       └── stores/            Store connections, order imports and customer matching
├── web/                       Everything that draws the web UI
│   ├── views/                 Templates: one folder per controller; layouts/ and shared/ partials
│   │   └── ui/                The app shell and shared UI pieces (top bar, navigation)
│   ├── helpers/               View helpers: shell, queue, composer, status language
│   ├── stylesheets/           tokens, base, shell, queue, composer and pages CSS
│   └── javascript/            Browser JavaScript; controllers/ holds the Stimulus controllers
├── bin/
│   ├── check-schema-sync      Fails if the two schema files differ
│   ├── ci-annotate-failures   Turns test failures into CI annotations
│   ├── deploy-smoke           End-to-end test of the compose deployment
│   ├── dev-config             Writes config/signalcraft.yml and throwaway development secrets
│   ├── docker-entrypoint      Container entrypoint
│   ├── jobs                   Starts Solid Queue
│   ├── plugin-lock            Writes plugins/.lock.json at image build
│   ├── setup-deploy           Prepares secrets and config for deploy/compose.yaml
│   ├── test-javascript        Runs test/javascript with Node's test runner
│   └── rails, rake            Rails binstubs
├── config/
│   ├── signalcraft.example.yml Example settings file
│   ├── recurring.yml          Recurring jobs
│   ├── puma.rb, puma_media.rb Web and media server config
│   ├── brakeman.ignore        Reviewed Brakeman warnings
│   ├── secrets/               Development secret files (only README.md committed)
│   ├── plugins/               Generated addon config files, <id>.yml (not committed)
│   └── environments/, initializers/, locales/, routes.rb, database.yml, queue.yml
├── db/
│   ├── sql/0001_core_schema.sql The schema; identical to design specifications/08_schema.sql
│   └── migrate/               Migrations
├── deploy/
│   ├── compose.yaml           Production compose file
│   ├── config/plugins/        Generated addon config files (created by bin/setup-deploy, written by the migrate role, not committed)
│   ├── medialibrary/          Default host folder for the pooled media library (created by bin/setup-deploy, not committed)
│   └── postgres-init/         Database role setup on first start
├── fingerprint/               Private perceptual fingerprint service
├── lib/
│   ├── signal_craft/          Addon contract, HTTP and FFmpeg clients, settings, relay base
│   │   └── plugins/           Plugin manifest, registry, lock, API config and its encryption
│   └── tasks/                 Rake tasks
├── plugins/                   First-party addons, one folder each
│   ├── README.md              How addons are packaged and loaded
│   ├── bluesky/, mastodon/, x/, instagram/, tiktok/, youtube/   Social addons
│   ├── discord_yagpdb/, telegram_bot/                           Relay addons
│   └── itch_io/, jinxxy/                                        Commerce addons
├── tests/                     Disposable container suites, licensed media fixtures and Testresults.md
└── test/
    ├── addons/                Addon tests against fake providers
    ├── controllers/, jobs/, models/, services/   App tests, mirroring app/
    ├── javascript/            Browser script tests, mirroring web/javascript/; support/ holds the Stimulus stand-in
    ├── lib/                   Plain-Ruby tests for lib/signal_craft
    ├── support/               Fake providers and test helpers
    └── fixtures/
```
