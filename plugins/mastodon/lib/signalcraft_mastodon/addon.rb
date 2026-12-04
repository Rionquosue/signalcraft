# frozen_string_literal: true

require "cgi"

module SignalcraftMastodon
  # The Mastodon social addon (design specifications/02-6; contract in 04).
  # One OAuth app per server, PKCE sign-in, statuses created with the
  # target's idempotency key, limits read from each server.
  class Addon
    SP = SignalCraft::SocialPublisher
    SCOPES = "read:statuses write:statuses write:media read:accounts"
    # Mastodon counts every link as this many characters.
    URL_LENGTH = 23
    URL = %r{https?://[^\s<>"']+}i
    DEFAULT_LIMIT = 500
    MEDIA_POLL = 5
    # Media not attached to a status is removed by the server after about a day.
    MEDIA_LIFETIME = 20 * 3600

    # --- Connecting ----------------------------------------------------------------

    # Called by the host the first time an account on this server connects.
    # `api_url` is the server's `api` endpoint (the instance).
    def register_app(http:, api_url:, redirect_uri:)
      app = Client.new(http, api_url).post("/api/v1/apps", json: {
                                                   client_name: "SignalCraft", redirect_uris: redirect_uri,
                                                   scopes: SCOPES, website: redirect_uri.sub(%r{/integrations/.*\z}, "")
                                                 })
      { "client_id" => app.fetch("client_id"), "client_secret" => app.fetch("client_secret") }
    end

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(response_type: "code", client_id: context.client_credentials["client_id"],
                                  redirect_uri: callback_url, scope: SCOPES, state: state,
                                  code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{context.endpoint(:api)}/oauth/authorize?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      client = context.client_credentials
      token = Client.new(context.http, context.endpoint(:api)).post("/oauth/token", form: {
                                                                     grant_type: "authorization_code",
                                                                     code: callback_payload["code"].to_s,
                                                                     client_id: client["client_id"],
                                                                     client_secret: client["client_secret"],
                                                                     redirect_uri: callback_url,
                                                                     code_verifier: pkce_verifier, scope: SCOPES
                                                                   })
      # Mastodon access tokens do not expire; they are revoked instead.
      SP::CredentialSet.new(credentials: { "access_token" => token.fetch("access_token") },
                            expires_at: nil, scopes: token["scope"].to_s.split)
    end

    def account_identity(context:, credentials:)
      account = Client.new(context.http, context.endpoint(:api), token: credentials["access_token"])
                      .get("/api/v1/accounts/verify_credentials")
      # The account's own server, from its profile URL.
      server = URI(account["url"].to_s).host || URI(context.endpoint(:api)).host
      SP::AccountIdentity.new(provider_account_id: account.fetch("id").to_s,
                              handle: "#{account['username']}@#{server}",
                              display_name: account["display_name"].presence || account["username"],
                              profile_url: account["url"], account_type: account["bot"] ? "bot" : "personal")
    end

    def revoke_credentials(context:)
      client = context.client_credentials
      Client.new(context.http, context.endpoint(:api)).post("/oauth/revoke", form: {
                                                             client_id: client["client_id"],
                                                             client_secret: client["client_secret"],
                                                             token: context.credentials["access_token"]
                                                           })
    end

    # --- Publishing ----------------------------------------------------------------

    # Per-server limits (02-6, Publishing: GET /api/v2/instance).
    def capabilities(context:)
      configuration = client(context).get("/api/v2/instance").fetch("configuration", {})
      media = configuration.fetch("media_attachments", {})
      { "max_characters" => configuration.dig("statuses", "max_characters") || DEFAULT_LIMIT,
        "max_media_attachments" => configuration.dig("statuses", "max_media_attachments") || 4,
        "image_size_limit" => media["image_size_limit"], "video_size_limit" => media["video_size_limit"],
        "supported_mime_types" => media["supported_mime_types"] }.compact
    end

    def validate(context:, target:, limit: nil)
      limit ||= (context.social_account.capabilities || {})["max_characters"] || DEFAULT_LIMIT
      length = self.class.length(target.text.to_s)
      raise SP::ValidationError, "This server allows #{limit} characters per post; this one has #{length}." if length > limit
      max_media = (context.social_account.capabilities || {})["max_media_attachments"] || 4
      raise SP::ValidationError, "This server allows #{max_media} media files per post." if target.media.size > max_media

      true
    end

    # Text length as Mastodon counts it: each link counts as 23 characters.
    def self.length(text)
      text.gsub(URL, "x" * URL_LENGTH).each_grapheme_cluster.count
    end

    # An adjusted copy when a file is over this server's size limit or of a
    # type it does not accept (02-6, Limits).
    def media_variant(context:, media:)
      limits = context.social_account.capabilities || {}
      supported = Array(limits["supported_mime_types"])
      accepted = supported.empty? || supported.include?(media.content_type)
      case media.media_kind
      when "image"
        limit = limits["image_size_limit"]
        return nil if accepted && (limit.nil? || media.byte_size <= limit)

        width, height = within(media.width.to_i, media.height.to_i, 2560)
        { operation: "resize", output_format: "jpg", variant_key: "mastodon-#{width}x#{height}-q85",
          parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 85 } }
      when "video"
        limit = limits["video_size_limit"]
        return nil if accepted && (limit.nil? || media.byte_size <= limit)

        width, height = within(media.width.to_i, media.height.to_i, 1280).map { |side| side - (side % 2) }
        { operation: "transcode", output_format: "mp4", variant_key: "mastodon-mp4-#{width}x#{height}",
          parameters: { "width" => width, "height" => height, "fit" => "contain", "quality" => 28 } }
      end
    end

    # Uploads the file with its description. Large files are processed
    # asynchronously: 202, then polled until the server answers 200.
    def prepare_media(context:, media:, checkpoint:)
      return poll_media(context, checkpoint["id"]) if checkpoint && checkpoint["id"]

      code, data = client(context).upload("/api/v2/media", multipart: {
                                            fields: media.alt_text.to_s.empty? ? {} : { "description" => media.alt_text },
                                            file: { name: "file", filename: "upload", content_type: media.content_type,
                                                    size: media.byte_size, open: -> { media.open } }
                                          })
      return ready(data, media.alt_text) unless code == 202

      SP::MediaResult.pending(checkpoint: { "id" => data.fetch("id").to_s }, next_poll_at: Time.now.utc + MEDIA_POLL)
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      settings = context.settings
      body = { status: target.text.to_s, visibility: settings["visibility"].presence || "public" }
      body[:spoiler_text] = settings["content_warning"] if settings["content_warning"].present?
      body[:media_ids] = media_handles.map { |item| describe(context, item) } if media_handles.any?
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: { "text" => target.text.to_s })
      begin
        # The idempotency key makes a retried request return the original post.
        status = client(context).post("/api/v1/statuses", json: body, headers: { "Idempotency-Key" => idempotency_key },
                                                          creates: true)
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      published(status, receipt)
    end

    # Looks for the post among the account's recent statuses by its text,
    # created after the submission started (02-6, Lost response).
    def reconcile(context:, receipt:)
      account_id = context.social_account.provider_account_id
      statuses = client(context).get("/api/v1/accounts/#{account_id}/statuses", limit: 40, exclude_replies: true)
      started = receipt.submission_started_at && Time.parse(receipt.submission_started_at.to_s) - 60
      text = receipt.checkpoint && receipt.checkpoint["text"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless text

      found = statuses.find do |status|
        created = Time.parse(status["created_at"].to_s) rescue nil
        created && (started.nil? || created >= started) && plain(status["content"]) == plain(text)
      end
      return published(found, receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Metrics from each Status (02-6, Metrics); counts come from the home server.
    def fetch_metrics(context:, published_posts:)
      api = client(context)
      posts = {}
      unavailable = {}
      published_posts.each do |post|
        status = api.get("/api/v1/statuses/#{post.remote_post_id}")
        posts[post.remote_post_id] = { "likes" => ["favourites_count", status["favourites_count"]],
                                       "replies" => ["replies_count", status["replies_count"]],
                                       "reposts" => ["reblogs_count", status["reblogs_count"]],
                                       "quotes" => ["quotes_count", status["quotes_count"]] }
                                     .filter_map { |key, (name, value)| SP::MetricValue.new(key: key, value: value, provider_name: name) unless value.nil? }
      rescue SP::PermanentFailure, SP::ValidationError
        unavailable[post.remote_post_id] = "deleted"
      end
      SP::MetricsResult.new(posts: posts, unavailable: unavailable, cost_micros: 0)
    end

    private

    def poll_media(context, id)
      attachment = client(context).get("/api/v1/media/#{id}")
      return ready(attachment, nil) if attachment["url"]

      SP::MediaResult.pending(checkpoint: { "id" => id }, next_poll_at: Time.now.utc + MEDIA_POLL)
    end

    def ready(attachment, alt_text)
      SP::MediaResult.ready({ "id" => attachment.fetch("id").to_s, "description" => attachment["description"] || alt_text },
                            expires_at: Time.now.utc + MEDIA_LIFETIME)
    end

    # A reused upload keeps its description; update it when this post's alt text differs.
    def describe(context, item)
      id = item["handle"]["id"]
      if item["alt_text"].to_s != item["handle"]["description"].to_s
        client(context).put("/api/v1/media/#{id}", json: { description: item["alt_text"].to_s })
      end
      id
    end

    def within(width, height, side)
      return [side, side] if width <= 0 || height <= 0

      factor = [side.fdiv([width, height].max), 1.0].min
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end

    def client(context) = Client.new(context.http, context.endpoint(:api), token: context.credentials["access_token"])

    def published(status, receipt, as: SP::PublishResult)
      as.new(status: "published", remote_post_id: status.fetch("id").to_s, remote_url: status["url"],
             published_at: Time.now.utc, receipt: receipt)
    end

    # Status content comes back as HTML; compare text only.
    def plain(html)
      html.to_s.gsub(%r{<br\s*/?>|</p><p>}, "\n").gsub(/<[^>]+>/, "").then { |t| CGI.unescapeHTML(t) }.strip
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftMastodon::Addon
# ============================================================================
#
# SignalcraftMastodon::Addon (this file)
#   SP
#   SCOPES
#   URL_LENGTH                Mastodon counts every link as this many characters.
#   URL
#   DEFAULT_LIMIT
#   MEDIA_POLL
#   MEDIA_LIFETIME            Media not attached to a status is removed by the server after about a day.
#   register_app(http:, instance_host:, redirect_uri:)  Called by the host the first time an account on this
#                             server connects.
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:, credentials:)
#   revoke_credentials(context:)
#   capabilities(context:)    Per-server limits (02-6, Publishing: GET /api/v2/instance).
#   validate(context:, target:, limit: nil)
#   self.length(text)         Text length as Mastodon counts it: each link counts as 23 characters.
#   media_variant(context:, media:)  An adjusted copy when a file is over this server's size limit or of a type
#                             it does not accept (02-6, Limits).
#   prepare_media(context:, media:, checkpoint:)  Uploads the file with its description.
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)  Looks for the post among the account's recent statuses by its text, created
#                             after the submission started (02-6, Lost response).
#   fetch_metrics(context:, published_posts:)  Metrics from each Status (02-6, Metrics); counts come from the
#                             home server.
#   (private)
#   poll_media(context, id)
#   ready(attachment, alt_text)
#   describe(context, item)   A reused upload keeps its description; update it when this post's alt text
#                             differs.
#   within(width, height, side)
#   client(context)
#   published(status, receipt, as: SP::PublishResult)
#   plain(html)               Status content comes back as HTML; compare text only.
