# Addons and Settings → Plugins

## What it does

Each platform or store is an addon: a Ruby gem in `plugins/<id>/` behind the
common contract of sheet 04. Owners see every addon in Settings → Plugins
and enable or disable it per workspace.

## How to use it

Settings → Plugins (`/settings/plugins`, owners only) shows each addon's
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

## Code

| Part | Where |
|---|---|
| Contract types and errors | `lib/signal_craft/social_publisher.rb` |
| Manifests, registry, lock | `lib/signal_craft/plugins/` |
| Loading | `app/services/publishing/addons.rb`, `PluginRegistrySync` |
| HTTP client | `lib/signal_craft/http_client.rb` |
| Settings page | `Settings::PluginsController`, `WorkspacePlugin` |
| Packaging guide | `plugins/README.md` |

## Settings

`outbound_private_hosts`, `provider_app_credentials`.

## Tests

`test/lib/plugin_manifest_test.rb`, `test/lib/plugin_registry_test.rb`,
`plugin_registry_sync_test`, `http_client_test`,
`test/controllers/settings/plugins_controller_test.rb`.
