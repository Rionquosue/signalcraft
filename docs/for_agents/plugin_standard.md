# Plugin interface and settings standard

How every addon in `plugins/` presents itself to the host: its manifest, its
API config (the URLs it calls, its app credentials and rate limits), the keys
it stores, the clients it builds and the settings it asks for. The
step-by-step guide for authors is `docs/plugins/writing-a-plugin.md`; the
config file format is `docs/plugins/configuration.md`. Design specification 04 is authoritative for *what* the contract is;
this standard fixes the *names and formats* the spec leaves open, so that
every addon reads the same way. When the two disagree, the spec wins and this
document is corrected.

`test/lib/plugin_standard_test.rb` checks the manifest and config rules below
against every addon in `plugins/`. The rules it cannot check (code shape, wording)
are for review.

## 1. Manifest

Keys appear in this order, omitting ones that do not apply:

```yaml
# <Name> addon (design specifications/<sheet>). One or two lines on what it
# supports and any sign-in quirks.
id: example
kind: social                    # social or commerce
name: Example
version: 1.0.0
plugin_api: ">= 1.2, < 2.0"
entrypoint: SignalcraftExample::Addon
auth:
  strategy: oauth2_pkce         # oauth2, oauth2_pkce, atproto_oauth, api_key, app_password, relay_token
  scopes: [read, write]         # the provider's own scope strings, least privilege
capabilities:
  ...
settings:
  ...
target_options:
  ...
hosts:
  - api.example.com
  - example.com
```

- **`id`** is the gem's directory name and names the addon's config files
  (`plugins/<id>/config.defaults.yml`, `config/plugins/<id>.yml`).
- **`entrypoint`** is `Signalcraft<CamelId>::Addon` in
  `lib/signalcraft_<id>/addon.rb`. Relay addons that only declare settings
  for the relay protocol (10) may use a single `lib/<id>.rb`.
- **`hosts`** lists every host the addon calls, exactly; wildcards only when
  the provider really serves from many subdomains. A host appears here only if
  an endpoint, or account data such as a Bluesky PDS, sends requests to it.
  It is the security allowlist: every endpoint in the addon's config must be
  on one of these hosts (or on a host the operator allowlisted in
  `outbound_private_hosts`).
- **No `endpoints` key.** Endpoints moved to the addon's config (section 2);
  a manifest that still has them fails to load with a pointer to the guide.

## 2. API config and endpoints

Everything about how an addon talks to its provider lives in
`plugins/<id>/config.defaults.yml`, shipped with the addon and free of
secrets, and is copied per deployment to the gitignored
`config/plugins/<id>.yml` by `bin/rails signalcraft:plugins:config` (the
migrate role runs it). The full format is in `docs/plugins/configuration.md`:

```yaml
schema_version: 1
endpoints:
  api: https://api.example.com
  authorize: https://example.com
credentials:          # names only; values are set per deployment, encrypted
  client_id: null
  client_secret: null
rate_limits:
  - { name: posts, limit: 100, per_seconds: 900, scope: account, method: POST, path: "/v2/posts" }
metrics_poll_after: [3600, 21600, 86400, 259200, 604800, 2592000]
monthly_budget_usd: null
```

Every addon that makes HTTP requests ships one, with an `api` endpoint and at
least one rate limit taken from the provider's documentation (a comment cites
it; where the provider documents none, a conservative cap says so). Relay
addons ship none.

Every provider base URL comes from this config and is read with
`context.endpoint(:name)` (`app/services/addon_endpoints.rb`). Addon code has
no URL constants, no class-level URL overrides, and never stores a base URL in
credentials or state.

| Name | Use |
|---|---|
| `api` | The main API. Required whenever there are endpoints. |
| `authorize` | Where the browser is sent to sign in (OAuth). |
| `token` | OAuth token exchange and refresh, when not on `api`. |
| `upload` | A separate upload host. |
| `video`, `analytics`, ... | Other separate services, named for what they are. |

- The value is an https origin, with a path prefix only when **every** call to
  that service uses it (Jinxxy's `/v1`). A version that only some calls use
  stays in code as a `VERSION` constant in the path (Instagram).
- No trailing slash; code appends paths that start with `/`.
- `instance` means the server the account was connected to (Mastodon, the
  Bluesky entryway). The connection's registration supplies it.
- URLs that come from the provider for one account (a Bluesky PDS from the DID
  document, an upload URL returned by an init call) are data, not endpoints:
  store them with the account or checkpoint and use them as given.
- Deployments change any endpoint in `config/plugins/<id>.yml`. Tests do the
  same with `use_provider_endpoints("<id>" => { "api" => server.origin })`, or
  `use_plugin_config` for any other part of the config.

## 3. Credentials and keys

### Operator apps (`credentials` in the addon's config)

```yaml
credentials:
  client_id: null
  client_secret: null
  audited: false        # a true/false flag about the app
```

Always `client_id` and `client_secret`, whatever the provider calls them
(TikTok's `client_key` is sent as `client_key` but configured as
`client_id`). Extra entries are true/false flags about the app, such as
TikTok's `audited`. The defaults name them with empty values; the deployment
sets them with `bin/rails "signalcraft:plugins:credential[<id>,client_secret]"`,
which stores each value encrypted (AES-256-GCM, a random salt per value, the
key derived from `encryption_primary_keys`). Addons read them, decrypted,
from `context.client_credentials`.

### Account credentials (`CredentialSet.credentials`)

| Key | Holds |
|---|---|
| `access_token` | The bearer or session token for API calls. |
| `refresh_token` | The token used to renew it. |
| `api_key` | A key the owner pasted in. |
| `app_password` | An app password, kept only to start a new session. |
| `identifier` | The handle or email signed in with, when the provider needs it again. |
| `auth` | Which sign-in method was used, when the addon offers more than one (`oauth`). |

Account facts the provider returns and later calls need (`did`, `handle`,
`pds`) may be stored under the provider's own name. Never store:

- base URLs or hosts (section 2);
- expiry: return it as `CredentialSet#expires_at`;
- granted scopes: return them as `CredentialSet#scopes`;
- anything the context already provides (workspace, account IDs, settings).

Encrypted credentials are not migrated. When a key is renamed, the addon keeps
reading the old name through one helper (Bluesky's `Client.access_token`)
and writes only the new one.

### Credential forms (`credential_form`)

For `api_key` and `app_password` strategies. Each `CredentialField`:

- `key` from the table above (`api_key`, `app_password`, `identifier`);
- `type: "secret"` for anything that grants access, `"string"` otherwise;
- `label` in the provider's own words ("Creator API key", "App password");
- `help` saying where in the provider's site to create it and the narrowest
  permission to pick.

## 4. Clients and requests

- All HTTP goes through `context.http`. Nothing else opens connections.
- A provider client class is built as
  `Client.new(http, base_url, token: nil)` and maps provider errors to the
  normalized errors of `SignalCraft::SocialPublisher` (spec 04). Bluesky's
  client also takes `dpop:`; extra arguments come after `base_url`.
- An addon without a client class has one private request method whose first
  argument is the context: `request(context, key, verb, path, json: nil)`, and
  which reads `context.http` and `context.endpoint(:api)` itself.
- Request helpers take the context, not `http` plus a URL, so that endpoints
  and the HTTP client always come from the same call.
- A response that may have been lost after the provider acted raises
  `UnknownOutcome` (creating calls pass `creates: true` or equivalent). It is
  never retried blindly.

## 5. Contexts

What each call receives. Addons use only these.

| Context | Available |
|---|---|
| Connecting (`Accounts::AuthContext`) | `http`, `endpoint`, `client_credentials`, `credentials`, `settings`, `login_hint`, `oauth_state`, `instance_host`, `redirect_uri` |
| Publishing (`Publishing::Context`) | `http`, `endpoint`, `credentials`, `settings`, `checkpoints`, `media_input`, `media_signed_url`, `social_account` |
| Metrics (`Metrics::Context`) | `http`, `endpoint`, `credentials`, `settings`, `social_account` |
| Stores (`Stores::Context`) | `http`, `endpoint`, `credentials`, `settings` (fees), `state` |

`instance_host` is only for deciding things about the server itself. URLs
come from `endpoint`.

## 6. Settings inputs

Covers manifest `settings` (per workspace, Settings → Plugins) and
`target_options` (per post, in the composer).

### Fields

| Field | Rule |
|---|---|
| `key` | `snake_case`, unique, never renamed once released (stored values are keyed by it). |
| `type` | `boolean`, `enum`, `string`, `integer`, `decimal` or `secret`; `target_options` take `boolean`, `enum` and `string` only. |
| `label` | Required. Sentence case, no trailing colon, says what the setting is ("Allow comments", "Who can view"). |
| `help` | Optional, one or two plain sentences: the effect, a limit, or where a value comes from. Not a restatement of the label. |
| `default` | Required for `boolean`, `integer`, `decimal` and `enum` with `values`. Not allowed on `secret`. Optional on `string` (blank means "none"). |
| `values` / `values_from` | Enums only. `values_from` (`creator_info`) when the provider supplies the choices per account. |
| `max_length` | Strings only, when the provider has a limit. |

### Names

- **Provider values pass through.** A setting whose value goes straight into a
  provider field is named after that field and uses the provider's values
  verbatim: Mastodon `visibility` (`public`, `unlisted`, `private`), YouTube
  `privacy_status`, TikTok `privacy_level`. Labels can share wording across
  addons ("Visibility") even when keys differ.
- **Units in the name.** `_percent` (decimal, 0 to 100), `_minor` (integer
  minor currency units, cents), `_seconds`, `_minutes`, `_bytes`.
- **Store fee settings** (commerce addons) are the reserved suffixes the host
  sums to estimate fees (`StoreAccount#estimated_fee_minor`):
  `*_percent` is a percentage of gross and `*_fixed_minor` is per order. Don't
  use either suffix in a commerce addon's `settings` for anything that isn't a
  fee.
- **Booleans** say what turning them on does (`allow_comments`, `silent`,
  `suppress_link_previews`) and default to the provider's own default.

### Reading settings

- Read them from `context.settings["key"]`. The host has already filled in
  manifest defaults and laid per-post `target_options` over workspace
  settings, so addon code does not repeat defaults (`|| "public"`).
- Secrets arrive decrypted only in the context and are never logged or
  returned in errors.

### Per-post options (`target_options`)

- Each option overrides the workspace setting with the **same key, type and
  label**; it is declared in `settings` too.
- A blank option means "use the workspace setting". Options have no default
  of their own.

## 7. Deployment settings for addons

Anything that varies by addon (endpoints, app credentials, rate limits,
metrics polling, budgets) is in the addon's config (section 2), never in a
host setting keyed by addon. The older `provider_endpoints`,
`provider_app_credentials` and `provider_budgets` settings are read only
once, to fill a config file created for the first time.

Host settings that apply to every addon (`outbound_private_hosts`) stay in
`lib/signal_craft/settings.rb` and `docs/variables.md`.

An addon never reads `SignalCraft.settings` or its config file for values
that belong in a context. The exception is server-wide facts the contract has no context for
(`public_base_url`, `tracked_links`).

## 8. Checklist for a new or changed addon

1. Manifest keys in the order above; every host in `hosts`.
2. `config.defaults.yml` with every base URL in `endpoints` (an `api`
   included), credential names without values, and rate limits from the
   provider's documentation, cited in a comment.
3. No URL constants or `attr_writer` overrides; `context.endpoint` everywhere.
4. Credential keys from section 3; no URLs, expiry or scopes inside them.
5. `Client.new(http, base_url, token:)`, or a request method taking the
   context; a provider's 429 becomes `RateLimited` with its `retry_at`.
6. Every setting labelled, with a default where section 6 requires one and
   units in its name.
7. Tests point endpoints at fakes with `use_provider_endpoints`.
8. `docs/features/` and, for deployment settings, `docs/variables.md` updated
   in the same commit.

## 9. Known deviations

To be fixed when the code is next changed:

- **itch.io** keeps `scopes` inside its credentials as well as in
  `CredentialSet#scopes`.
- **YouTube** (`privacy_status`), **Instagram** (`media_type`) and **TikTok**
  (`allow_comments`) repeat manifest defaults in code.
- **Jinxxy** reads `discount_percent` from the attribution-code settings with
  its own default of 10. It isn't a declared setting, so the fee suffix rule
  doesn't apply, but its default should be declared once the host offers
  attribution-code settings.
