# Addons and Settings → Plugins

## What it does

Each platform or store is an addon: a Ruby gem in `plugins/<id>/` behind the
common contract of sheet 04. Owners, and members with the Plugins permission,
see every addon in Settings → Plugins and enable or disable it per workspace.

## How to use it

Settings → Plugins (`/settings/plugins`, Plugins permission) shows each addon's
version, compatibility, load problems, affected accounts and pending
publications. Enable or disable it (with the impact shown first), and edit
its declared settings; secret settings are encrypted. An addon's settings page
also shows the deployment's API settings for it (endpoints, rate limits,
metrics polling, monthly budget, and whether each app credential is set),
read-only: the operator changes them in `config/plugins/<id>.yml`.

To write a new addon, follow `docs/plugins/writing-a-plugin.md`.

## How it works

- At image build, `bin/plugin-lock` writes `plugins/.lock.json`; the
  entrypoint refuses to start if the folder changed since.
- On migrate, `PluginRegistrySync` validates each manifest
  (`signalcraft_plugin.yml`) and records it in `plugins`.
- `Publishing::Addons.publisher_for` / `commerce_for` load an addon's
  entrypoint class. An addon publishes only where its workspace enabled it.
- Each addon ships `config.defaults.yml` (endpoints, the names of its app
  credentials, rate limits, metrics polling, budget; no secrets). On migrate,
  `bin/rails signalcraft:plugins:config` writes `config/plugins/<id>.yml`
  from it, keeping the deployment's values and adding new keys, and encrypts
  app credentials with a random salt per value under the deployment's
  encryption key. The files are gitignored, so deployment values never enter
  the repository (`docs/plugins/configuration.md`).
- Addons make HTTP calls only through `SignalCraft::HttpClient.for_addons`:
  HTTPS, destinations checked without DNS rebinding, redirects revalidated,
  size and time limits; large uploads can be streamed (`multipart:` or
  `stream:`) without holding the file in memory. Private hosts must be listed in
  `outbound_private_hosts`.
- Before each request, `ProviderRateLimit` counts it against the addon's
  `rate_limits` (per account or per provider app, sliding window, shared by
  every process through PostgreSQL). A request over a limit is not sent: it
  raises `RateLimited` (not submitted) and publishing, metrics and store
  imports wait until the window allows it. Metrics polling also skips
  accounts the provider throttled, and stops retrying a poll after three
  failures (1, 2, 4 hours apart).
- Addons return `SignalCraft::SocialPublisher` types and raise its
  normalized errors.
- Every addon finds its provider the same way. Its config's `endpoints`
  names each base URL by purpose (`api`, `authorize`, `token`, `video`, ...)
  as an https URL on one of the manifest's `hosts`, or `instance` for the
  server the account was connected to (Mastodon, the Bluesky entryway). Code
  asks for `context.endpoint(:api)` (`AddonEndpoints`) and keeps no provider
  URLs of its own, and credentials never store a base URL. The deployment can
  change any endpoint in its config file (a proxy or test server must be
  listed in `outbound_private_hosts`).
- Every addon uses the same names for its keys. Operator apps in the config's
  `credentials` use `client_id` and `client_secret` (TikTok sends `client_id`
  as its `client_key`; an older `client_key` is renamed when the file is first
  generated).
  Account credentials use `access_token` and `refresh_token` (Bluesky accounts
  saved as `access_jwt` / `refresh_jwt` are still read), and pasted keys use
  `api_key`. Clients are built as `Client.new(http, base_url, token:)`.
- `docs/for_agents/plugin_standard.md` sets these names and the format of
  manifests, credentials and settings for every addon;
  `test/lib/plugin_standard_test.rb` checks the manifest rules on each one.
  Every boolean, number and fixed-choice setting has a default.

## Code

| Part | Where |
|---|---|
| Contract types and errors | `lib/signal_craft/social_publisher.rb` |
| Manifests, registry, lock | `lib/signal_craft/plugins/` |
| Loading | `app/services/publishing/addons.rb`, `PluginRegistrySync` |
| HTTP client | `lib/signal_craft/http_client.rb` |
| Endpoints | `app/services/addon_endpoints.rb` |
| API config and encryption | `lib/signal_craft/plugins/config.rb`, `lib/signal_craft/plugins/secret_box.rb`, `plugins/<id>/config.defaults.yml` |
| Rate limits | `app/services/provider_rate_limit.rb`, `ProviderRequestWindow`, `ProviderThrottle` |
| Authoring guide | `docs/plugins/writing-a-plugin.md`, `docs/plugins/configuration.md` |
| Settings page | `Settings::PluginsController`, `WorkspacePlugin` |
| Packaging guide | `plugins/README.md` |
| Interface and settings standard | `docs/for_agents/plugin_standard.md` |

## Settings

`outbound_private_hosts`; per addon, `config/plugins/<id>.yml`
(`docs/plugins/configuration.md`). `provider_app_credentials`,
`provider_endpoints` and `provider_budgets` are read once, to fill a new
config file.

## Tests

`test/lib/plugin_manifest_test.rb`, `test/lib/plugin_standard_test.rb`, `test/lib/plugin_registry_test.rb`,
`test/lib/plugin_config_test.rb`, `test/lib/settings_test.rb`, `plugin_registry_sync_test`, `http_client_test`,
`addon_endpoints_test`, `provider_rate_limit_test`, `metrics/poller_test`,
`test/controllers/settings/plugins_controller_test.rb`.
