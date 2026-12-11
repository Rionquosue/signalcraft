# plugins

Addon directory. In a deployment this is `/var/www/signalcraft/plugins`.

Each addon is one Ruby gem in its own subdirectory, named after the addon id:

```
plugins/
  bluesky/
    signalcraft_plugin.yml   manifest (design specifications/04, Manifest and discovery)
    config.defaults.yml      API defaults: endpoints, credential names, rate limits (no secrets)
    bluesky.gemspec
    lib/...
```

How addons are installed:

1. Place the reviewed, pinned addon gem directory here. First-party addons
   (sheets 02-1 to 02-10) are kept in this repository; `bundle install`
   records each one in `Gemfile.lock`, so adding or removing an addon is a
   lockfile change that is committed with it.
2. Rebuild the image. The `Gemfile` loads every `plugins/*/*.gemspec`, Bundler
   resolves them, and `bin/plugin-lock` records a fingerprint of this
   directory in `.lock.json`.
3. Deploy. The migrate role runs `bin/rails signalcraft:plugins:config`, which
   writes each addon's `config/plugins/<id>.yml` from its defaults (set app
   credentials there with `signalcraft:plugins:credential`), then
   `bin/rails signalcraft:plugins:sync`, which records each addon and any
   manifest problems in the database.
4. A workspace owner enables the addon in Settings → Plugins.

The directory may be mounted read-only from the host so operators can see
what is installed. If its contents no longer match the image build, the
container refuses to start (`bin/docker-entrypoint`), because addon code is
only ever loaded from what was bundled at build time. Nothing is installed at
runtime.

Writing an addon: `docs/plugins/writing-a-plugin.md` (with a worked
DeviantArt example); config format: `docs/plugins/configuration.md`.

Addon specifications: sheets 02-1 to 02-10 in `design specifications/`.
Implemented: `bluesky` (02-5; text and images), `mastodon` (02-6; text, images, video, audio), `x` (02-4; text, images, video), `instagram` (02-1; images, video, carousels, stories), `tiktok` (02-2; video), `youtube` (02-3; video), and the relay addons `discord_yagpdb` (02-9) and `telegram_bot` (02-10, push or pull mode); store addons `itch_io` (02-7) and `jinxxy` (02-8).
