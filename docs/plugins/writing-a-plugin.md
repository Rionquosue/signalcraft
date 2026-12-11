# Writing a SignalCraft addon

This guide shows how to add a platform SignalCraft doesn't support yet, such
as a gallery site or a smaller social network. Each step comes with code. The
running example is **DeviantArt**, which has a public OAuth API with a
two-step upload. **ArtStation** is the counter-example: it has no public API,
and the guide explains what to do in that case.

The DeviantArt code here is a worked example to copy from, not an addon in
this repository. Check every endpoint and field against DeviantArt's current
reference before you use it; providers change their APIs.

Related documents:

- `docs/plugins/configuration.md`: the addon config file (endpoints,
  credentials, rate limits, budgets).
- `docs/for_agents/plugin_standard.md`: the names and formats every addon
  uses. Where this guide and the standard disagree, the standard wins.
- `design specifications/04_Rails_Plugin_API_Specification.md`: the contract
  itself.

## Contents

1. [How an addon fits in](#1-how-an-addon-fits-in)
2. [Before you write code: can you, and may you?](#2-before-you-write-code-can-you-and-may-you)
3. [Directory and gem](#3-directory-and-gem)
4. [The manifest](#4-the-manifest)
5. [The config defaults: endpoints, credentials, rate limits](#5-the-config-defaults-endpoints-credentials-rate-limits)
6. [The API client: errors, backoff and headers](#6-the-api-client-errors-backoff-and-headers)
7. [Connecting accounts (OAuth 2 with PKCE)](#7-connecting-accounts-oauth-2-with-pkce)
8. [Publishing](#8-publishing)
9. [Metrics](#9-metrics)
10. [Tests against a fake provider](#10-tests-against-a-fake-provider)
11. [Installing, configuring and enabling](#11-installing-configuring-and-enabling)
12. [Not spamming providers: rules and checklist](#12-not-spamming-providers-rules-and-checklist)
13. [When there is no API: ArtStation](#13-when-there-is-no-api-artstation)
14. [Contract reference](#14-contract-reference)
15. [Sources](#15-sources)

## 1. How an addon fits in

An addon is a Ruby gem in `plugins/<id>/`. The host (SignalCraft) owns
scheduling, retries, storage, encryption and the interface. The addon only
translates between SignalCraft's contract and one provider's API.

![How an addon's request reaches its provider](../images/addon-request-flow.svg)

- The addon never opens connections itself. Every request goes through
  `context.http`, the host's HTTP client. It allows HTTPS only, checks each
  destination against DNS rebinding, rechecks redirects, and caps response
  size and time. Before each request it applies the addon's **rate limits**
  from its config.
- The addon never contains provider URLs. It asks for `context.endpoint(:api)`,
  and the base URL comes from the addon's config. The config can only point
  at hosts the manifest lists.
- The addon never sees where secrets are kept. App credentials arrive
  decrypted in `context.client_credentials`, and account tokens in
  `context.credentials`, only for the duration of the call.
- The addon raises the host's normalized errors (`RateLimited`,
  `AuthenticationExpired`, `UnknownOutcome`, ...). The host decides what to
  retry and when.

Files for a social addon:

```
plugins/deviantart/
  signalcraft_plugin.yml          manifest: identity, sign-in, capabilities, settings, allowed hosts
  config.defaults.yml             API defaults: endpoints, credential names, rate limits (no secrets)
  deviantart.gemspec
  lib/
    deviantart.rb                 loads the files below
    signalcraft_deviantart/
      addon.rb                    the contract methods
      client.rb                   HTTP calls and error mapping
test/
  support/fake_deviantart.rb      a fake DeviantArt API for tests
  addons/deviantart_test.rb
```

## 2. Before you write code: can you, and may you?

Answer these before anything else. Each "no" stops the addon or changes its
design.

| Question | DeviantArt | ArtStation |
|---|---|---|
| Is there a documented public API? | Yes: `https://www.deviantart.com/developers/` | No. Uploads only through the website and app. |
| Can a third-party app post on a user's behalf? | Yes: Sta.sh submit, then publish. | No. |
| How do users sign in? | OAuth 2 (authorization code; PKCE required for OAuth 2.1 apps). | Not applicable. |
| Are rate limits published? | Adaptive, with no fixed numbers. A `429` means slow down; back off exponentially. | Not applicable. |
| Does the licence allow this use? | Yes, with conditions: no benchmarking or monitoring use, attribution as its terms describe, and limits that may change at any time. | Its terms don't offer an API licence. Scraping isn't acceptable (section 13). |
| What can you read back? | Views, favourites, comments and downloads per deviation. | Not applicable. |

Read the provider's developer terms in full. Note anything that limits:

- what you may store, and for how long;
- whether you may cache responses;
- attribution requirements;
- caps on posts per day;
- review or audit steps before an app can post publicly (TikTok, for
  example, keeps unaudited apps private).

Write these down. They decide your rate limits, your metrics schedule and
what you say in the addon's settings help.

## 3. Directory and gem

Use the id as the directory, gem and file names: lowercase letters, digits
and underscores (`deviantart`).

```ruby
# plugins/deviantart/deviantart.gemspec
# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "deviantart"
  spec.version = "1.0.0"
  spec.summary = "DeviantArt social addon for SignalCraft"
  spec.authors = ["Your name"]
  spec.license = "Nonstandard"
  spec.files = Dir["lib/**/*.rb", "signalcraft_plugin.yml", "config.defaults.yml"]
  spec.require_paths = ["lib"]
  spec.required_ruby_version = ">= 3.3"
end
```

```ruby
# plugins/deviantart/lib/deviantart.rb
# frozen_string_literal: true

require_relative "signalcraft_deviantart/client"
require_relative "signalcraft_deviantart/addon"
```

The application's `Gemfile` loads every `plugins/*/*.gemspec`, so
`bundle install` picks the gem up and records it in `Gemfile.lock`. Commit the
lockfile change with the addon.

## 4. The manifest

`signalcraft_plugin.yml` says who the addon is, how accounts sign in, what it
can publish, what owners can set, and **which hosts it may contact**. Keys go
in this order (`plugin_standard.md` §1):

```yaml
# plugins/deviantart/signalcraft_plugin.yml
# DeviantArt addon (example). One image per deviation through Sta.sh
# submit and publish; OAuth 2 with PKCE through the deployment's own app.
id: deviantart
kind: social
name: DeviantArt
version: 1.0.0
plugin_api: ">= 1.2, < 2.0"
entrypoint: SignalcraftDeviantart::Addon
auth:
  strategy: oauth2_pkce
  # DeviantArt's own scope names, least privilege: who the user is (user),
  # uploading to Sta.sh (stash), publishing (publish), reading stats (browse).
  scopes: [basic, user, stash, publish, browse]
capabilities:
  text: true                 # title and description
  images: true
  video: false
  audio: false
  alt_text: false
  requires_media: true       # a deviation is an image
  media_fetch_by_url: false
  remote_idempotency: false
  reconciliation: true
  link_placement: in_post
  metrics: [views, likes, replies]
  metrics_max_age_days: 30
settings:
  - key: is_mature
    type: boolean
    default: false
    label: Mark as mature
    help: DeviantArt requires every deviation to say whether it is mature content.
  - key: allow_comments
    type: boolean
    default: true
    label: Allow comments
target_options:
  - key: is_mature
    type: boolean
    label: Mark as mature
hosts:
  - www.deviantart.com
```

- `hosts` is the security allowlist. The config's endpoints must be on these
  hosts, and the HTTP client won't be pointed anywhere else. List exactly the
  hosts you call: no wildcards unless the provider really serves from many
  subdomains.
- There is **no `endpoints` key**. Endpoints are deployment configuration and
  live in the config defaults (next section). A manifest that still has
  `endpoints` fails to load.
- Settings use the provider's own field names and values where they pass
  straight through (`is_mature`, `allow_comments`). Every boolean has a
  default, and every setting has a label.
- `test/lib/plugin_standard_test.rb` checks these rules for every addon in
  `plugins/`.

## 5. The config defaults: endpoints, credentials, rate limits

Everything about how the addon talks to the provider goes in
`config.defaults.yml`. It ships with the addon and is committed, so it must
not contain secrets. On deployment, `bin/rails signalcraft:plugins:config`
copies it to the gitignored `config/plugins/deviantart.yml`. Operators then
change endpoints or limits there and set credentials, encrypted, without
touching the repository. The full format is in
`docs/plugins/configuration.md`.

```yaml
# plugins/deviantart/config.defaults.yml
# Shipped API defaults for this addon (docs/plugins/configuration.md). The
# deployment copy is generated as config/plugins/deviantart.yml by
# signalcraft:plugins:config; change values there, not here. No secrets here.
schema_version: 1
endpoints:
  api: https://www.deviantart.com/api/v1/oauth2
  oauth: https://www.deviantart.com/oauth2
# The deployment's DeviantArt app (www.deviantart.com/developers). Set with
# bin/rails "signalcraft:plugins:credential[deviantart,client_id]".
credentials:
  client_id: null
  client_secret: null
rate_limits:
  # DeviantArt publishes no fixed numbers ("adaptive"; a 429 means slow
  # down), so these are conservative caps, well under normal use.
  - { name: requests, limit: 60, per_seconds: 60, scope: account }
  - { name: publishes, limit: 20, per_seconds: 86400, scope: account, method: POST, path: "/api/v1/oauth2/stash/publish" }
  - { name: app_requests, limit: 600, per_seconds: 60, scope: app }
# Metrics polls, in seconds after publishing: 1 h, 24 h, 7 d, 30 d.
metrics_poll_after: [3600, 86400, 604800, 2592000]
monthly_budget_usd: null
```

How to choose each part:

- **Endpoints.** Name each base URL by purpose: `api` is required, plus
  `authorize`, `token`, `upload`, `video`, `analytics` or a name of your own.
  A path prefix belongs in the endpoint only when **every** call to that
  service uses it (`/api/v1/oauth2` here). Don't add a trailing slash. Use
  `instance` when the server is whichever one the account signed in to
  (Mastodon).
- **Credentials.** Names only, with empty values: always `client_id` and
  `client_secret`, plus any true/false flags about the app. Leave the whole
  key out when accounts bring their own keys.
- **Rate limits.** Start from the provider's published numbers, below them
  rather than at them. Cite the source in a comment. If the provider publishes
  none, as with DeviantArt, set a conservative cap and say so. Add a separate
  rule for anything with its own limit (posts per day, uploads per hour). Use
  `scope: app` for limits on the whole application (a daily quota) and
  `scope: account` for per-user limits. A request over a rule is never sent:
  the host raises `RateLimited` and retries when the window allows.
- **Metrics polling.** Poll as rarely as is useful. Every poll is a request
  for every recent post of every account. If reads cost money or count
  against a small quota, poll twice (X uses 24 hours and 7 days).
- **Budget.** Only for paid APIs (`estimate_cost`). Otherwise leave it `null`.

## 6. The API client: errors, backoff and headers

One `Client` class makes every call and turns every provider failure into
one of the host's errors. Build it as
`Client.new(http, base_url, token: nil)` (`plugin_standard.md` §4).

How to map responses:

| Provider says | Raise | Why |
|---|---|---|
| `401` / token expired | `AuthenticationExpired` (not submitted) | The host refreshes the token and retries once. |
| `invalid_grant` on refresh | `ReauthorizationRequired` | The person must reconnect; don't loop. |
| `429` | `RateLimited` with `retry_at` | The host records a throttle and waits. |
| `400` / validation problem | `ValidationError` | Show the problem; don't retry. |
| `5xx` on a read | `TransientFailure` (not submitted) | Safe to retry later. |
| `5xx`, timeout or a dropped connection **after a creating request** | `UnknownOutcome` | The post may exist. The host reconciles and never resends blindly. |
| Anything else | `PermanentFailure` | Don't retry. |

```ruby
# plugins/deviantart/lib/signalcraft_deviantart/client.rb
# frozen_string_literal: true

require "json"

module SignalcraftDeviantart
  # DeviantArt API calls through the host HTTP client, with DeviantArt's
  # errors mapped to the host's normalized errors.
  class Client
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    # DeviantArt pins response formats by this header.
    MINOR_VERSION = "20240701"
    # DeviantArt asks for exponential backoff after a 429 or 500: reads are
    # retried here up to 3 times, 1, 2 then 4 seconds apart. Creating
    # requests are never retried here.
    RETRY_DELAYS = [1, 2, 4].freeze

    def initialize(http, base_url, token: nil)
      @http = http
      @base = base_url
      @token = token
    end

    def get(path, params = {})
      query = params.empty? ? "" : "?#{URI.encode_www_form(params)}"
      call(:get, "#{path}#{query}", creates: false)
    end

    def post(path, form: nil, multipart: nil, creates: false)
      call(:post, path, form: form, multipart: multipart, creates: creates)
    end

    private

    def call(verb, path, creates:, form: nil, multipart: nil, attempt: 0)
      # The token goes in the Authorization header, never the query string.
      headers = { "dA-minor-version" => MINOR_VERSION }
      headers["Authorization"] = "Bearer #{@token}" if @token
      options = { headers: headers, form: form }
      options[:multipart] = multipart if multipart
      response = @http.public_send(verb, "#{@base}#{path}", **options)
      data = parse(response)
      return data if response.success? && data["status"] != "error"

      if retryable?(response, creates) && attempt < RETRY_DELAYS.size
        sleep RETRY_DELAYS[attempt]
        return call(verb, path, creates: creates, form: form, multipart: multipart, attempt: attempt + 1)
      end
      raise error_for(response, data, creates)
    rescue Http::ConnectionFailed
      raise SP::TransientFailure.new("DeviantArt could not be reached", delivery_state: "not_submitted")
    rescue Http::BlockedDestination => e
      raise SP::PermanentFailure.new("DeviantArt can't be reached from SignalCraft: #{e.message}",
                                     delivery_state: "not_submitted")
    rescue Http::Error
      raise SP::UnknownOutcome, "The connection to DeviantArt was lost" if creates

      raise SP::TransientFailure.new("The connection to DeviantArt was lost", delivery_state: "not_submitted")
    end

    def parse(response)
      response.body.to_s.empty? ? {} : JSON.parse(response.body)
    rescue JSON::ParserError
      {}
    end

    # Reads only: a 429 or 500 may be retried a few times in place.
    def retryable?(response, creates) = !creates && [429, 500].include?(response.status)

    def error_for(response, data, creates)
      detail = data["error_description"].to_s[0, 300]
      case response.status
      when 400
        data["error"] == "invalid_grant" ? SP::ReauthorizationRequired.new("DeviantArt no longer accepts this sign-in") :
                                           SP::ValidationError.new(detail.empty? ? "DeviantArt rejected the request" : detail)
      when 401 then SP::AuthenticationExpired.new("The DeviantArt sign-in expired", delivery_state: "not_submitted")
      when 403
        # An HTML 403 means a missing User-Agent or compression, not a refusal (section 6).
        SP::PermanentFailure.new("DeviantArt refused the request", delivery_state: "not_submitted")
      when 429
        # DeviantArt sends no reset time: wait a minute, then the host's own retry backs off further.
        SP::RateLimited.new("DeviantArt asked SignalCraft to slow down", scope: "account",
                                                                        retry_at: Time.now.utc + 60,
                                                                        delivery_state: "not_submitted")
      when 500..599
        if creates
          SP::UnknownOutcome.new("DeviantArt had a problem; the deviation may have been published")
        else
          SP::TransientFailure.new("DeviantArt had a temporary problem", delivery_state: "not_submitted")
        end
      else SP::PermanentFailure.new(detail.empty? ? "DeviantArt refused the request" : detail,
                                    delivery_state: "not_submitted")
      end
    end
  end
end
```

Points that apply to every provider:

- **Backoff inside a call is for reads only**, and short (seconds). Anything
  longer is the host's job: raise `RateLimited` with a `retry_at` and let the
  host wait without holding a worker.
- **Use the provider's reset time** when it sends one (`x-rate-limit-reset`,
  `X-RateLimit-Reset`, `Retry-After`). X and Mastodon do. DeviantArt doesn't,
  so a fixed short wait is used.
- **Never retry a creating request yourself.** If the response is lost, raise
  `UnknownOutcome` so the host reconciles (section 8).
- **Headers the provider requires.** The host always sends
  `User-Agent: SignalCraft`. DeviantArt also requires `dA-minor-version` (set
  above) and HTTP compression.

> **Host gap: compressed responses.** `SignalCraft::HttpClient` currently
> asks for uncompressed responses (`Accept-Encoding: identity`) so it can
> check each body against its length, and an addon can't override that.
> DeviantArt answers requests without compression with a `403` HTML page.
> Before a DeviantArt addon can work, the host client needs an opt-in for
> gzip, for example `http.get(url, compressed: true)`. That option would send
> `Accept-Encoding: gzip` and inflate the response, applying the size limit
> to the inflated bytes. This is a change to the host, not to the addon.
> Raise it with the maintainers rather than working around it in addon code.

## 7. Connecting accounts (OAuth 2 with PKCE)

For `strategy: oauth2_pkce` the host creates the PKCE verifier and state,
stores them encrypted, sends the person to your `authorization_request`, and
on the callback calls `exchange_authorization`. You implement five methods.

```ruby
# plugins/deviantart/lib/signalcraft_deviantart/addon.rb (part 1)
# frozen_string_literal: true

require "time"

module SignalcraftDeviantart
  # The DeviantArt social addon (example). OAuth 2 with PKCE through the
  # deployment's DeviantArt app; one image per deviation via Sta.sh.
  class Addon
    SP = SignalCraft::SocialPublisher
    SCOPES = "basic user stash publish browse"
    MAX_IMAGE_BYTES = 30 * 1024 * 1024        # check DeviantArt's current upload limit
    IMAGE_TYPES = %w[image/jpeg image/png image/gif].freeze
    TITLE_LIMIT = 50                            # check DeviantArt's current title limit

    # --- Connecting ---------------------------------------------------------

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(response_type: "code", client_id: context.client_credentials["client_id"],
                                  redirect_uri: callback_url, scope: SCOPES, state: state,
                                  code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{context.endpoint(:oauth)}/authorize?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      token(context, grant_type: "authorization_code", code: callback_payload["code"].to_s,
                     redirect_uri: callback_url, code_verifier: pkce_verifier)
    end

    # Access tokens last an hour, refresh tokens three months. The host calls
    # this before expiry and after an AuthenticationExpired error, under a
    # lease, so only one worker refreshes.
    def refresh_credentials(context:)
      token(context, grant_type: "refresh_token", refresh_token: context.credentials["refresh_token"])
    end

    def account_identity(context:, credentials:)
      user = Client.new(context.http, context.endpoint(:api), token: credentials["access_token"]).get("/user/whoami")
      SP::AccountIdentity.new(provider_account_id: user.fetch("userid"), display_name: user["username"],
                              handle: user["username"], profile_url: "https://www.deviantart.com/#{user['username']}",
                              account_type: "personal")
    end

    def revoke_credentials(context:)
      Client.new(context.http, context.endpoint(:oauth))
            .post("/revoke", form: { token: context.credentials["refresh_token"] })
    end

    private

    def token(context, **form)
      app = context.client_credentials
      data = Client.new(context.http, context.endpoint(:oauth))
                   .post("/token", form: form.merge(client_id: app["client_id"], client_secret: app["client_secret"]))
      SP::CredentialSet.new(credentials: { "access_token" => data.fetch("access_token"),
                                           "refresh_token" => data["refresh_token"] },
                            expires_at: data["expires_in"] && Time.now.utc + data["expires_in"].to_i,
                            scopes: data["scope"].to_s.split)
    rescue SP::ValidationError, SP::AuthenticationExpired
      raise SP::ReauthorizationRequired, "DeviantArt did not accept the sign-in."
    end
  end
end
```

Rules for this part:

- **Store only tokens** under the standard keys: `access_token` and
  `refresh_token`. Return expiry and scopes in `CredentialSet`; don't put them
  inside the credentials. The host encrypts what you return.
- **Don't validate tokens before every call.** DeviantArt offers a "placebo"
  endpoint to check a token, but calling it before each request doubles your
  traffic. Make the real call; a `401` already tells the host to refresh.
- **The app's credentials** come from `context.client_credentials`. In a
  deployment they're the `credentials` in `config/plugins/deviantart.yml`,
  decrypted for this call only. The connect page shows "not set up" until
  `client_id` is set.
- **The redirect URI** to register with DeviantArt is
  `<public_base_url>/integrations/deviantart/callback`.

## 8. Publishing

The host calls these in order for each post: `validate`, `media_variant` (for
converted copies, optional), `prepare_media` for each asset, then `publish`.
After an `UnknownOutcome` it calls `reconcile`.

DeviantArt publishes in two steps, and the title is given at the first:

1. `POST /stash/submit` (multipart) uploads the file to the account's private
   Sta.sh with a title and description, and returns an `itemid`.
2. `POST /stash/publish` publishes that item as a deviation, with
   `is_mature` (required) and the other publishing options, and returns its
   `deviationid` and `url`.

The title is only known at publish time, so `prepare_media` only validates
the file. `publish` does the upload, saves the `itemid` as a checkpoint, then
publishes. If the attempt is retried after the upload, it resumes from the
checkpoint instead of uploading again.

```ruby
# plugins/deviantart/lib/signalcraft_deviantart/addon.rb (part 2, inside class Addon)

    # --- Publishing ---------------------------------------------------------

    def validate(context:, target:)
      raise SP::ValidationError, "A DeviantArt post needs exactly one image." unless target.media.size == 1
      raise SP::ValidationError, "Add a title (the first line of the post)." if title(target).empty?

      true
    end

    # Nothing is uploaded yet: the title is needed for the upload, and it is
    # only known when publishing.
    def prepare_media(context:, media:, checkpoint:)
      unless IMAGE_TYPES.include?(media.content_type) && media.byte_size <= MAX_IMAGE_BYTES
        raise SP::ValidationError.new("DeviantArt takes JPEG, PNG or GIF images up to 30 MB.").not_submitted!
      end

      SP::MediaResult.ready({ "asset_id" => media.asset_id })
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      api = client(context)
      state = checkpoint || {}
      unless state["itemid"]
        media = context.media_input(media_handles.first.dig("handle", "asset_id"))
        # A Sta.sh item is private, so a lost response here leaves at most an
        # unpublished item behind; nothing public is created yet.
        state["itemid"] = api.post("/stash/submit", multipart: {
                                     fields: { "title" => title(target), "artist_comments" => description(target) },
                                     file: { name: "file", filename: "image", content_type: media.content_type,
                                             size: media.byte_size, open: -> { media.open } }
                                   }).fetch("itemid")
        context.checkpoints.save!(state)
      end

      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: state.merge("title" => title(target)))
      begin
        data = api.post("/stash/publish", creates: true, form: {
                          itemid: state["itemid"],
                          is_mature: context.settings["is_mature"] ? "true" : "false",
                          allow_comments: context.settings["allow_comments"] ? "true" : "false",
                          # Documented as required; confirm against the current reference.
                          agree_submission: "true", agree_tos: "true"
                        })
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      SP::PublishResult.published(remote_post_id: data.fetch("deviationid"), remote_url: data["url"],
                                  published_at: Time.now.utc, receipt: receipt)
    end

    # After a lost publish response: look for a deviation with this title
    # among the account's newest, published since the attempt began.
    def reconcile(context:, receipt:)
      title = receipt.checkpoint && receipt.checkpoint["title"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless title

      started = Time.parse(receipt.submission_started_at.to_s) - 60
      recent = client(context).get("/gallery/all", username: context.social_account.handle, limit: 10)
      found = Array(recent["results"]).find do |deviation|
        deviation["title"] == title && Time.at(deviation["published_time"].to_i).utc >= started
      end
      return SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt) unless found

      SP::ReconcileResult.new(status: "published", remote_post_id: found["deviationid"], remote_url: found["url"],
                              published_at: Time.at(found["published_time"].to_i).utc, receipt: receipt)
    end

    private

    def client(context) = Client.new(context.http, context.endpoint(:api), token: context.credentials["access_token"])

    # The post's first line is the title; the rest is the description.
    def title(target) = target.text.to_s.lines.first.to_s.strip[0, TITLE_LIMIT]
    def description(target) = target.text.to_s.lines.drop(1).join.strip
```

Rules for this part:

- **Checkpoint every step that creates something** before the next request.
  A retry after a crash must resume, not repeat.
- **Mark the creating call** (`creates: true`). A lost response becomes
  `UnknownOutcome` carrying a receipt with enough to find the post again
  (here, the title).
- **Reconcile with one cheap read.** Don't scan a whole gallery or poll in a
  loop: one page of the newest items, compared by title and time.
- **Errors before sending** say so: `not_submitted!` or
  `delivery_state: "not_submitted"`. The host can only retry safely when it
  knows nothing was sent.
- **Respect posting caps in code too** when the provider offers a way to read
  them. Instagram's addon reads `content_publishing_limit` before publishing
  and raises `RateLimited` when the account is out. Prefer that to finding
  out from a failed post.

## 9. Metrics

`fetch_metrics` is called by `Metrics::Poller` for posts whose poll is due
(the ages in `metrics_poll_after`), up to 100 posts per account at a time.
Fetch them in as few requests as the API allows, and report only keys from
`SignalCraft::SocialPublisher::METRIC_KEYS`.

```ruby
# plugins/deviantart/lib/signalcraft_deviantart/addon.rb (part 3, inside class Addon, before `private`)

    # --- Metrics ------------------------------------------------------------

    # DeviantArt's stats, mapped to SignalCraft's keys. Downloads have no key.
    STATS = { "views" => "views", "likes" => "favourites", "replies" => "comments" }.freeze
    # Deviations per metadata request; check the reference for the current maximum.
    METADATA_BATCH = 10

    def fetch_metrics(context:, published_posts:)
      api = client(context)
      posts = {}
      published_posts.map(&:remote_post_id).each_slice(METADATA_BATCH) do |ids|
        params = ids.map { |id| ["deviationids[]", id] } + [["ext_stats", "true"]]
        Array(api.get("/deviation/metadata", params)["metadata"]).each do |item|
          stats = item["stats"] || {}
          posts[item["deviationid"]] = STATS.filter_map do |key, name|
            SP::MetricValue.new(key: key, value: stats[name], provider_name: name) if stats.key?(name)
          end
        end
      end
      unavailable = (published_posts.map(&:remote_post_id) - posts.keys).to_h { |id| [id, "deleted"] }
      SP::MetricsResult.new(posts: posts, unavailable: unavailable, cost_micros: 0)
    end
```

- A post the provider no longer returns goes in `unavailable`. The host then
  stops polling it.
- If a poll fails, the host retries after 1, 2 and then 4 hours. After three
  failures at one stage it moves on to the next scheduled poll, so a broken
  provider isn't called every hour forever.
- If the provider (or the addon's own rate limit) says slow down, the host
  records a throttle and polls that account again only when it ends.

## 10. Tests against a fake provider

Addon tests run the real addon against an in-process fake of the provider
API: a small Rack app on Puma, listening on `127.0.0.1`. Look at
`test/support/fake_x.rb` and `test/addons/x_test.rb` for a complete example.

```ruby
# test/support/fake_deviantart.rb
# frozen_string_literal: true

require "json"
require "puma"

# A minimal DeviantArt API for addon tests: token exchange, whoami, Sta.sh
# submit and publish, metadata.
class FakeDeviantart
  attr_reader :calls, :published

  def initialize
    @calls = []
    @published = []
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"
  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path, env["HTTP_DA_MINOR_VERSION"]]
    case [request.request_method, request.path]
    in ["POST", "/oauth2/token"] then json("access_token" => "access-1", "refresh_token" => "refresh-1", "expires_in" => 3600, "scope" => "basic user stash publish browse")
    in ["GET", "/api/v1/oauth2/user/whoami"] then json("userid" => "U1", "username" => "artist")
    in ["POST", "/api/v1/oauth2/stash/submit"] then json("status" => "success", "itemid" => 42)
    in ["POST", "/api/v1/oauth2/stash/publish"]
      @published << request.POST
      json("status" => "success", "deviationid" => "D1", "url" => "https://www.deviantart.com/artist/art/D1")
    else json({ "error" => "not_found" }, 404)
    end
  end

  private

  def json(body, status = 200) = [status, { "content-type" => "application/json" }, [JSON.generate(body)]]
end
```

```ruby
# test/addons/deviantart_test.rb
# frozen_string_literal: true

require "test_helper"

class DeviantartAddonTest < ActionDispatch::IntegrationTest
  setup do
    @api = FakeDeviantart.new
    @plugin = install_addon!("deviantart")
    # The fake answers every endpoint; the test's config replaces the shipped URLs.
    use_provider_endpoints("deviantart" => { "api" => "#{@api.origin}/api/v1/oauth2", "oauth" => "#{@api.origin}/oauth2" })
    use_plugin_config("deviantart", credentials: { "client_id" => "app", "client_secret" => "secret" })
    PluginAppRegistration.create!(plugin_id: "deviantart", instance_host: @api.origin, credentials_source: "operator_config",
                                  redirect_uri: "https://localhost/integrations/deviantart/callback")
    sign_in_as users(:bob)
  end

  teardown { @api.stop }

  test "connecting stores the tokens and the account" do
    with_addon_http(loopback_http) do
      post integration_connect_path("deviantart"), params: { workspace_id: workspaces(:studio).id }
      state = URI.decode_www_form(URI(response.location).query).to_h["state"]
      get integration_callback_path("deviantart"), params: { state: state, code: "good-code" }
    end
    account = SocialAccount.find_by!(provider_account_id: "U1")
    assert_equal "artist", account.handle
    assert(@api.calls.all? { |_, _, version| version == SignalcraftDeviantart::Client::MINOR_VERSION })
  end
end
```

Test helpers:

| Helper | Use |
|---|---|
| `install_addon!(id)` | Records the addon from `plugins/<id>/` and enables it for the test workspace. |
| `use_provider_endpoints(id => { name => url })` | Points endpoints at the fake for the rest of the test. |
| `use_plugin_config(id, **changes)` / `with_plugin_config(id, **changes) { }` | Replaces other parts of the config (credentials, `rate_limits`, `monthly_budget_usd`, `metrics_poll_after`) for the rest of the test or for the block. |
| `with_addon_http(loopback_http) { }` | Lets the addon reach the fake on `127.0.0.1`. |

Test at least:

- **connecting:** the token request carries `client_id` and the PKCE
  verifier, and the account is recorded;
- **publishing:** a retry after the upload resumes from the checkpoint and
  doesn't upload twice;
- **failures:** a lost publish response is reconciled, not resent; a `429`
  becomes `RateLimited`; an expired token becomes `AuthenticationExpired`;
- **metrics:** values map to the right keys.

`test/lib/plugin_standard_test.rb` also checks every addon's manifest and
`config.defaults.yml`: the endpoints validate against `hosts`, there's an
`api` endpoint, there are no secrets, and there's at least one rate limit.

## 11. Installing, configuring and enabling

1. **Add the gem.** Put `plugins/deviantart/` in place, run `bundle install`,
   and commit the addon with the `Gemfile.lock` change.
2. **Build the image.** `bin/plugin-lock` fingerprints `plugins/`; containers
   refuse to start if the folder changes afterwards.
3. **Deploy.** The migrate role writes `config/plugins/deviantart.yml` from
   the defaults and records the addon. Check the output for
   `created config/plugins/deviantart.yml`.
4. **Register the app with the provider.** On DeviantArt's developer pages,
   create an application with the redirect URI
   `<public_base_url>/integrations/deviantart/callback`.
5. **Set the app credentials,** encrypted:

   ```sh
   docker compose -f deploy/compose.yaml run --rm migrate \
     ./bin/rails "signalcraft:plugins:credential[deviantart,client_id]"
   docker compose -f deploy/compose.yaml run --rm migrate \
     ./bin/rails "signalcraft:plugins:credential[deviantart,client_secret]"
   ```

6. **Review the limits** in `deploy/config/plugins/deviantart.yml`, then
   regenerate to validate:
   `docker compose -f deploy/compose.yaml run --rm migrate ./bin/rails signalcraft:plugins:config`.
7. **Enable it.** A workspace owner enables the addon in Settings → Plugins.
   The addon's settings page shows the deployment's endpoints and limits, and
   whether each credential is set.
8. **Connect an account** on the Accounts page.

## 12. Not spamming providers: rules and checklist

SignalCraft runs on a schedule, across many accounts, from every worker at
once. A small mistake turns into thousands of requests. These rules keep
every addon a good citizen.

### What the host already does

- **Counts before sending.** Every request is checked against the addon's
  `rate_limits`, shared across all processes. A request over a limit isn't
  sent.
- **Honours the provider.** A `RateLimited` from the addon becomes a throttle
  for the account, the provider app or the whole provider. Publishing and
  metrics skip throttled accounts until `retry_at`.
- **Polls metrics on a fixed, finite schedule** (`metrics_poll_after`),
  batched per account. Failed polls back off and give up after three tries
  per stage.
- **Retries publishing safely.** It retries only work it knows wasn't sent,
  and reconciles anything uncertain instead of resending.
- **Refreshes tokens under a lease,** so concurrent workers make one refresh
  call, not one each.
- **Imports stores** at most every `store_poll_minutes` per store, and backs
  off 30 minutes after an error.

### What the addon must do

- [ ] Ship `rate_limits` taken from the provider's documentation, below the
      published numbers, with the source in a comment. Add a separate rule
      for each separately limited action (posts, uploads, sign-ins).
- [ ] Turn every `429` into `RateLimited`, with the provider's reset time
      when it sends one, and the right `scope` (`account`, `provider_app` or
      `provider`).
- [ ] Retry in place only reads, only briefly (seconds), and only as the
      provider asks. Never retry creating requests in place.
- [ ] Batch reads: many IDs per request where the API allows (X takes 100
      posts per call).
- [ ] Don't make "check" calls the next call makes anyway: token checks,
      ping endpoints, or fetching a profile before every post.
- [ ] Read posting caps the provider exposes before posting, instead of
      learning from failures (Instagram's `content_publishing_limit`).
- [ ] Keep metrics polling short for paid or tightly limited reads.
- [ ] Don't fetch or store more than the feature needs, and follow the
      provider's caching and retention terms.
- [ ] Never scrape pages or use undocumented endpoints (section 13).

### Published limits for the built-in addons

These are the figures behind the shipped `config.defaults.yml` files.
Providers change them. Check before relying on them.

| Provider | Published limits | Shipped rules |
|---|---|---|
| Mastodon | 300 requests per 5 minutes per account. Media uploads: 30 per 30 minutes. Headers `X-RateLimit-Limit/Remaining/Reset`. | 300/5 min per account; 30 media POSTs/30 min. |
| Bluesky | Writes: 5,000 points per hour and 35,000 per day per account (create 3, update 2, delete 1). Sign-ins (third-party figures): 30 per 5 minutes, 300 per day. | 1,666 record writes/hour, 11,666/day; 30 sign-ins/5 min, 300/day. |
| X | Pay per use (about $0.015 a post, $0.20 with a link). `POST /2/tweets` (third-party figures): 100 per 15 minutes per user, 10,000 per 24 hours per app. Headers `x-rate-limit-*`. | 100 posts/15 min per account; 10,000/day per app; metrics at 24 h and 7 d; budget required. |
| Instagram | 100 API-published posts per account per rolling 24 hours (older Meta pages say 50; a carousel counts as one). `GET /<IG_ID>/content_publishing_limit` reports current use. | 50 publishes/24 h per account; 200 requests/hour per account (conservative). |
| TikTok | Per-endpoint limits. About 6 publish initializations per minute per user token (secondary source). At most 5 pending inbox shares per 24 hours. `429` with `rate_limit_exceeded`. | 6 publish inits/minute per account. |
| YouTube | 10,000 quota units per day per project. `videos.insert` costs 1,600 units on current pages (100 on older ones); `videos.list` 1. Resets at midnight Pacific. | 5 uploads/day per app; 1,500 reads/day per app. |
| itch.io | None documented. | 60 requests/minute per store (conservative). |
| Jinxxy | None documented. | 60 requests/minute per store (conservative). |
| Telegram (relay) | About 1 message per second per chat, 20 per minute per group, 30 per second in bulk. | Relay addon: no config, the relay paces itself. |
| DeviantArt (example) | Adaptive, no fixed numbers. `429`: back off exponentially (1 s, 2 s, 4 s, …). Retry a `500` at most 3 times. `503`: try later. | 60 requests/minute per account; 20 publishes/day per account; 600/minute per app (conservative). |

## 13. When there is no API: ArtStation

ArtStation publishes no public API. Artwork is uploaded through its website
and apps only, and its terms grant no programmatic access. The "ArtStation
APIs" you'll find are third-party scrapers that read pages meant for
browsers.

**Don't build an addon on scraping or on undocumented endpoints.**

- It breaks the site's terms and puts the person's account at risk, not just
  the integration.
- It has no rate-limit contract. Every request is a guess at what the site
  tolerates, which is exactly the spamming this guide exists to prevent.
- It needs the person's password or session cookie. SignalCraft never asks
  for either; it only stores OAuth tokens, app passwords and API keys a
  provider issues for this purpose.
- It breaks without warning when the site changes, possibly mid-post,
  leaving posts in an unknown state.
- SignalCraft's HTTP client and manifest `hosts` are built around documented
  APIs; a scraper would need private or unusual hosts that reviewers should
  refuse.

What you can do instead:

1. **Ask the provider.** Check the site's developer or partner pages, and
   ask its support whether an API or partner programme exists. Some sites
   offer access to partners only.
2. **Link instead of posting.** Post to the platforms that do have APIs, with
   a link to the ArtStation project, and keep the ArtStation upload manual.
   SignalCraft's tracked links (`docs/features/tracked-links.md`) still count
   visits from those posts to the ArtStation page.
3. **Use an official export or feed** if one exists, for reading only, and
   only if its terms allow automated access.
4. **Watch for an API.** If one is announced, follow this guide from
   section 2.

The same test applies to any site. If section 2 has a "no" in the first two
rows, there's no addon to write.

## 14. Contract reference

The methods the host calls on a social addon. Full details in
`design specifications/04_Rails_Plugin_API_Specification.md`.

| Method | When | Returns |
|---|---|---|
| `authorization_request(context:, callback_url:, state:, pkce_challenge:)` | Connect clicked (OAuth). | `AuthorizationRequest` |
| `exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)` | Provider redirected back. | `CredentialSet` |
| `refresh_credentials(context:)` | Before expiry, or after `AuthenticationExpired`. | `CredentialSet` |
| `account_identity(context:, credentials:)` | After connecting. | `AccountIdentity` |
| `revoke_credentials(context:)` | Account disconnected. | anything |
| `credential_form(context:)` | API-key and app-password addons. | `[CredentialField]` |
| `validate(context:, target:)` | Composing and before sending. | `true` or raises `ValidationError` |
| `media_variant(context:, media:)` | Optional: a converted copy the provider needs. | a variant request, or `nil` |
| `prepare_media(context:, media:, checkpoint:)` | Each asset, before `publish`. | `MediaResult` (ready or pending) |
| `publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)` | Sending. | `PublishResult` |
| `reconcile(context:, receipt:)` | After `UnknownOutcome` or a pending result. | `ReconcileResult` |
| `fetch_metrics(context:, published_posts:)` | Metrics polls. | `MetricsResult` |
| `estimate_cost(context:, target:)` | Paid APIs only, before sending. | micro-dollars |

Commerce addons (stores) implement the commerce contract instead; see
`plugins/itch_io` and `plugins/jinxxy`. Their config defaults work the same
way.

## 15. Sources

Provider documentation behind the limits and the DeviantArt example:

- [DeviantArt API: authentication](https://www.deviantart.com/developers/authentication)
- [DeviantArt API: errors and rate limits](https://www.deviantart.com/developers/errors)
- [DeviantArt API: developer pages (reference for Sta.sh submit and publish, user, deviation metadata; API terms)](https://www.deviantart.com/developers/)
- [Mastodon: rate limits](https://docs.joinmastodon.org/api/rate-limits/)
- [Bluesky: rate limits](https://docs.bsky.app/docs/advanced-guides/rate-limits)
- [X API: rate limits](https://docs.x.com/x-api/fundamentals/rate-limits)
- [Instagram Platform: content publishing](https://developers.facebook.com/docs/instagram-platform/content-publishing/)
- [TikTok: Content Posting API](https://developers.tiktok.com/doc/content-posting-api-get-started)
- [YouTube Data API: quota costs](https://developers.google.com/youtube/v3/determine_quota_cost)
- [Jinxxy Creator API](https://api.creators.jinxxy.com/v1/docs)
- [Telegram Bot API: limits](https://core.telegram.org/bots/faq#my-bot-is-hitting-limits-how-do-i-avoid-this)
