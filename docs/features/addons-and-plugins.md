# Addons and Settings → Plugins

## What it does

Each platform or store is an addon: a Ruby gem in `plugins/<id>/` behind the
common contract of sheet 04. Owners, and members with the Plugins permission,
see every addon in Settings → Plugins and enable or disable it per workspace.

## How to use it

Settings → Plugins (`/settings/plugins`, Plugins permission) shows each addon's
version, compatibility, load problems, affected accounts and pending
publications. Enable or disable it (with the impact shown first), and edit
its declared settings; secret settings are encrypted.

## How it works

- At image build, `bin/plugin-lock` writes `plugins/.lock.json`; the
  entrypoint refuses to start if the folder changed since.
- On migrate, `PluginRegistrySync` validates each manifest
  (`signalcraft_plugin.yml`) and records it in `plugins`.
- `Publishing::Addons.publisher_for` / `commerce_for` load an addon's
  entrypoint class. An addon publishes only where its workspace enabled it.
- Addons make HTTP calls only through `SignalCraft::HttpClient.for_addons`:
  HTTPS, destinations checked without DNS rebinding, redirects revalidated,
  size and time limits; large uploads can be streamed (`multipart:` or
  `stream:`) without holding the file in memory. Private hosts must be listed in
  `outbound_private_hosts`.
- Addons return `SignalCraft::SocialPublisher` types and raise its
  normalized errors.
- Every addon finds its provider the same way. The manifest's `endpoints`
  names each base URL by purpose (`api`, `authorize`, `token`, `video`, ...)
  as an https URL on one of its `hosts`, or `instance` for the server the
  account was connected to (Mastodon, the Bluesky entryway). Code asks for
  `context.endpoint(:api)` (`AddonEndpoints`) and keeps no provider URLs of
  its own, and credentials never store a base URL. The deployment can replace
  any endpoint with `provider_endpoints` (a proxy, or a test server).
- Every addon uses the same names for its keys. Operator apps in
  `provider_app_credentials` use `client_id` and `client_secret` (TikTok sends
  `client_id` as its `client_key`; an older `client_key` entry is still read).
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
| Settings page | `Settings::PluginsController`, `WorkspacePlugin` |
| Packaging guide | `plugins/README.md` |
| Interface and settings standard | `docs/for_agents/plugin_standard.md` |

## Settings

`outbound_private_hosts`, `provider_app_credentials`, `provider_endpoints`.

## Tests

`test/lib/plugin_manifest_test.rb`, `test/lib/plugin_standard_test.rb`, `test/lib/plugin_registry_test.rb`,
`test/lib/settings_test.rb`, `plugin_registry_sync_test`, `http_client_test`, `addon_endpoints_test`,
`test/controllers/settings/plugins_controller_test.rb`.
