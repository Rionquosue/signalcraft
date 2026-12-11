# Addon configuration files

Every addon that makes HTTP requests keeps its API settings in a config file:
where it sends requests, the deployment's app credentials, how often it may
call the provider, when it polls metrics and how much it may spend. These
used to be the `provider_endpoints`, `provider_app_credentials` and
`provider_budgets` settings and the manifest's `endpoints`; they now live in
one file per addon, so deployment values never enter the repository.

| File | Who writes it | In git |
|---|---|---|
| `plugins/<id>/config.defaults.yml` | The addon's author. Shipped with the addon. No secrets. | Yes |
| `config/plugins/<id>.yml` | `bin/rails signalcraft:plugins:config`, then the operator. | No (gitignored) |

In the Compose deployment the second file is `deploy/config/plugins/<id>.yml`
on the host, mounted at `/var/www/signalcraft/config/plugins`. It is writable
only by the migrate role; web and worker containers mount it read-only.

Relay addons (`discord_yagpdb`, `telegram_bot`) make no requests of their own
and have no config file.

## Lifecycle

1. **Generate.** On every deployment the migrate role runs
   `bin/rails signalcraft:plugins:config` (`bin/docker-entrypoint`). For each
   addon with a `config.defaults.yml` it writes `config/plugins/<id>.yml`:
   - values already in the file are kept;
   - keys new in the defaults are added with their default value;
   - keys the addon no longer has are dropped;
   - credential values typed in as plain text are encrypted;
   - values encrypted under an older key are re-encrypted under the newest.

   The file is written atomically with mode 0600 and only when something
   changed. A file that would not validate is not written, and the problem is
   printed. Like a broken manifest, it stops only that addon, not the
   deployment.
2. **Migrate (once).** The first time a file is created, the task fills it
   from the older settings: `provider_endpoints[<id>]`,
   `provider_app_credentials[<id>]` (TikTok's older `client_key` becomes
   `client_id`) and `provider_budgets[<id>]`. After that those settings are
   never read again. Once `config/plugins/` holds your credentials, delete
   `config/secrets/provider_app_credentials` and the other two settings.
3. **Edit.** Change endpoints, rate limits, poll ages and the budget directly
   in the file. Each process rereads it when it changes, so no restart is
   needed. Run the generate task again afterwards to check it.
4. **Set credentials.** Never type a secret into the file by hand on a shared
   host. Use the credential task, which reads the value from standard input
   (not an argument, so it stays out of shell history) and stores it
   encrypted:

   ```sh
   # Development
   bin/rails "signalcraft:plugins:credential[x,client_secret]"

   # Compose deployment (the migrate role is the one that can write the file)
   docker compose -f deploy/compose.yaml run --rm migrate \
     ./bin/rails "signalcraft:plugins:credential[x,client_secret]"
   ```

   An empty value clears the credential. True/false credentials (TikTok's
   `audited`) take `true`, `yes` or `1`.
5. **View.** Settings → Plugins → an addon's settings page shows the file's
   endpoints, rate limits, metrics polling and budget, and whether each
   credential is set, to signed-in members with the Plugins permission. It
   never shows a credential's value, and nothing on that page changes the
   file.

## Format

```yaml
# config/plugins/x.yml
schema_version: 1
endpoints:
  api: https://api.x.com
  authorize: https://x.com
credentials:
  client_id: enc:v1:41VxzWZkMYJ7Fe0x0qHpVA:cvC5WtJZ2zKuPTC4:HH9ZNCEtzIvFAE29U_qMCQ:Gk3J...
  client_secret: enc:v1:Uy7_9dotcep8QUB9a7U35w:61T-GtDQIvA7ZS-j:PPM1IoBPBHApcXffquemWg:65LQ...
rate_limits:
- name: posts
  limit: 100
  per_seconds: 900
  scope: account
  method: POST
  path: "/2/tweets"
metrics_poll_after:
- 86400
- 604800
monthly_budget_usd: 25.0
```

### `endpoints`

Base URLs by purpose, read by addon code as `context.endpoint(:name)`. The
names come from the addon's defaults; a name the defaults don't have is an
error.

- An `https` URL without credentials, a query or a fragment, and without a
  trailing slash (one is removed). Its host must match one of the
  manifest's `hosts`: **the manifest's hosts are the security allowlist**, and
  the config can't widen it.
- To send an addon through a proxy or at a test server on another host, add
  that host to `outbound_private_hosts` in `signalcraft.yml`. Only then may an
  endpoint use it, over `http` or `https`.
- `instance` means the server the account was connected to (a Mastodon
  instance, a Bluesky entryway). An endpoint is `instance` exactly when its
  default is.

### `credentials`

The deployment's own app with the provider (an OAuth client), for addons
whose accounts sign in through it (X, YouTube, TikTok, Instagram).

- Names are fixed by the defaults: always `client_id` and `client_secret`,
  plus true/false flags about the app (TikTok's `audited`). Addons whose
  accounts paste their own keys (itch.io, Jinxxy), sign in with an app
  password (Bluesky) or register an app per server (Mastodon) have none.
- Values are text (encrypted), `true`/`false` (flags, not encrypted) or empty.
- Addons read them decrypted, only for the call, as
  `context.client_credentials`. The connect page treats an addon as set up
  when `client_id` is set.

#### How values are protected

```
enc:v1:<salt>:<iv>:<tag>:<ciphertext>      each part base64url, no padding
```

- **Cipher:** AES-256-GCM, which also detects any change to the value.
- **Key:** derived per value with HKDF-SHA256 from the deployment's
  encryption key (`encryption_primary_keys`, in `config/secrets/`) and a
  random 16-byte salt stored with the value. No two values share a key, even
  when the plain text is the same.
- **Bound to its name:** `x/client_secret` is authenticated with the value, so
  a value copied to another key or another addon fails to decrypt.
- **Separate from the file:** the encryption key lives only in the secrets
  folder. A copied or leaked `config/plugins/` folder, a backup of it or a
  screenshot is unreadable without it.
- **Key rotation:** append a new key to `encryption_primary_keys` and run
  `signalcraft:plugins:config`. Values are re-encrypted under the newest key
  (the last in the list); older keys still decrypt until you remove them. Run
  `bin/rails signalcraft:reencrypt` as well for the database's encrypted
  columns.

Only the worker and web processes, which hold the key, can decrypt a value,
and only while making a request for that addon. Nobody can read a value back
through the interface.

### `rate_limits`

SignalCraft's own limits for this addon, enforced **before** a request is
sent (`ProviderRateLimit`). Each rule:

| Key | Meaning |
|---|---|
| `name` | Lowercase identifier, unique in the file. Counts are kept by it. |
| `limit` | Requests allowed per window (a whole number above 0). |
| `per_seconds` | Window length, 1 second to 31 days. |
| `scope` | `account`: per connected account (or store). `app`: everything this deployment sends with its provider app. |
| `method` | Optional. Only requests with this method count (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD`). |
| `path` | Optional. Only requests whose URL path matches this pattern count. `*` matches anything, including `/`; `{a,b}` and `[12]` work as in shell globs. Starts with `/` or `*`. |

A rule without `method` and `path` counts every request.

How it counts:

- **Sliding window.** The count is this window's requests plus the previous
  window's, weighted by how much of the previous window still overlaps. A
  burst at the end of one window and the start of the next can't double the
  rate.
- **Shared.** Counts are rows in PostgreSQL (`provider_request_windows`),
  updated in one statement, so every web and worker process sees the same
  numbers.
- **Before sending.** A request over a limit isn't sent. It raises
  `RateLimited` with `delivery_state: not_submitted` and `retry_at` at the end
  of the window. Publishing records a throttle and retries then; metrics
  polling records a throttle and polls the account's posts then; store
  imports back off. If another rule already counted the request, that count
  is given back.
- **Redirects count.** Each redirect is a request and is checked too.
- **Requests without an account** (connecting, registering an app) skip
  `account` rules and still count toward `app` rules.

Set these from the provider's published limits, below them rather than at
them. The shipped defaults cite their source in a comment; where a provider
publishes no limit, the default is a conservative cap and says so. These rules
are the floor, not the whole story: addons still turn a provider's own `429`
into `RateLimited` with the provider's reset time, and the host keeps that
throttle until then (`ProviderThrottle`).

### `metrics_poll_after`

When a published post's metrics are fetched, in seconds after publishing, 1
to 12 increasing values. Without it: 1 hour, 6 hours, 24 hours, 3 days, 7
days and 30 days. The manifest's `metrics_max_age_days` still caps it. X ships
`[86400, 604800]` because its reads are paid.

### `monthly_budget_usd`

The most a paid addon (one that implements `estimate_cost`, like X) may
spend per calendar month, in US dollars. A paid addon with no budget doesn't
publish. Leave it empty for free APIs.

## Checking a deployment

```sh
# Regenerate and validate every file; prints created / updated / unchanged, or the problem.
docker compose -f deploy/compose.yaml run --rm migrate ./bin/rails signalcraft:plugins:config

# Confirm a credential is set without revealing it: Settings → Plugins → the addon's settings.
```

If `signalcraft:plugins:config` says it cannot write the directory, give it
to the containers' user once:

```sh
sudo chown 10001:10001 deploy/config/plugins && sudo chmod 700 deploy/config/plugins
```

`bin/setup-deploy` creates the directory and does this itself when run as
root.

## Code

| Part | Where |
|---|---|
| Loading, validation, generation | `lib/signal_craft/plugins/config.rb` |
| Encryption | `lib/signal_craft/plugins/secret_box.rb` |
| Tasks | `lib/tasks/signalcraft.rake` (`signalcraft:plugins:config`, `signalcraft:plugins:credential`) |
| Rate limits | `app/services/provider_rate_limit.rb`, `app/models/provider_request_window.rb` |
| Endpoints | `app/services/addon_endpoints.rb` |
| Read-only view | `Settings::PluginsController#edit`, `web/views/settings/plugins/edit.html.erb` |
| Tests | `test/lib/plugin_config_test.rb`, `test/services/provider_rate_limit_test.rb`, `test/lib/plugin_standard_test.rb` |
