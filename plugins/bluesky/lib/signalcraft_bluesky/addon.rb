# frozen_string_literal: true

module SignalcraftBluesky
  # The Bluesky social addon (design specifications/02-5; contract in 04).
  #
  # Signs in with an app password: the app password is stored encrypted by
  # the host and used only to start a new session when the refresh token is
  # no longer accepted; publishing uses the short-lived session tokens.
  # Posts are app.bsky.feed.post records; the record key is the remote ID.
  class Addon
    SP = SignalCraft::SocialPublisher
    COLLECTION = "app.bsky.feed.post"
    # How far back reconciliation looks for a post whose response was lost.
    RECONCILE_WINDOW = 50
    # Image limits (02-5, Images: up to 4, about 1 MB each, verified at implementation).
    MAX_IMAGES = 4
    MAX_IMAGE_BYTES = 1_000_000
    MAX_IMAGE_SIDE = 2000
    IMAGE_TYPES = %w[image/jpeg image/png image/webp].freeze
    # Blobs not referenced by a record are garbage-collected after about an hour.
    BLOB_LIFETIME = 45 * 60
    # Video (02-5, 11-9): one per post; verify the limits at implementation.
    VIDEO_SERVICE = "https://video.bsky.app"
    MAX_VIDEO_BYTES = 300_000_000
    MAX_VIDEO_SECONDS = 600
    VIDEO_POLL = 5

    class << self
      attr_writer :video_service

      def video_service = @video_service || VIDEO_SERVICE
    end

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [
        SP::CredentialField.new(key: "identifier", label: "Handle or email", type: "string", required: true,
                                help: "For example yourname.bsky.social"),
        SP::CredentialField.new(key: "app_password", label: "App password", type: "secret", required: true,
                                help: "Create one in Bluesky under Settings → Privacy and security → App passwords.")
      ]
    end

    # --- atproto OAuth (11-9) -----------------------------------------------------

    # Offered when the server is publicly reachable (its client metadata must
    # be fetchable by Bluesky); otherwise only the app-password form.
    def oauth_available? = SignalCraft.settings.tracked_links == "on"

    def client_metadata(base_url:) = OAuth.client_metadata(base_url)

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      OAuth.new(context.http).authorization_request(context, callback_url, state, pkce_challenge)
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      if context.oauth_state
        return OAuth.new(context.http).exchange(context, callback_payload, callback_url, pkce_verifier)
      end

      identifier = callback_payload["identifier"].to_s.strip.delete_prefix("@")
      app_password = callback_payload["app_password"].to_s.strip
      session = Client.new(context.http, context.instance_host)
                      .post("com.atproto.server.createSession", { identifier: identifier, password: app_password })
      credential_set(session, identifier: identifier, app_password: app_password, entryway: context.instance_host)
    rescue SP::AuthenticationExpired, SP::ValidationError, SP::PermanentFailure
      raise SP::ReauthorizationRequired, "Bluesky did not accept that handle and app password."
    end

    def account_identity(context:, credentials:)
      profile = Client.for(context.http, credentials)
                      .get("app.bsky.actor.getProfile", { actor: credentials["did"] }, token: credentials["access_jwt"])
      SP::AccountIdentity.new(provider_account_id: credentials["did"], handle: profile["handle"] || credentials["handle"],
                              display_name: profile["displayName"].presence || profile["handle"] || credentials["handle"],
                              profile_url: "https://bsky.app/profile/#{profile['handle'] || credentials['did']}",
                              account_type: "personal")
    end

    # Refreshes the session; when the refresh token is no longer accepted,
    # starts a new session with the stored app password. Never retried here
    # (04, Credential refresh).
    def refresh_credentials(context:)
      credentials = context.credentials
      return OAuth.new(context.http).refresh(credentials) if credentials["auth"] == "oauth"

      client = Client.for(context.http, credentials)
      session = client.post("com.atproto.server.refreshSession", nil, token: credentials["refresh_jwt"])
      credential_set(session, identifier: credentials["identifier"], app_password: credentials["app_password"],
                              entryway: credentials["entryway"])
    rescue SP::AuthenticationExpired, SP::ValidationError
      raise SP::ReauthorizationRequired, "The Bluesky sign-in expired." if credentials["app_password"].to_s.empty?

      begin
        session = Client.new(context.http, credentials["entryway"] || credentials["pds"]).post(
          "com.atproto.server.createSession", { identifier: credentials["identifier"], password: credentials["app_password"] }
        )
      rescue SP::AuthenticationExpired, SP::ValidationError, SP::PermanentFailure
        raise SP::ReauthorizationRequired, "Bluesky no longer accepts the saved app password."
      end
      credential_set(session, identifier: credentials["identifier"], app_password: credentials["app_password"],
                              entryway: credentials["entryway"])
    end

    def revoke_credentials(context:)
      credentials = context.credentials
      return nil if credentials["auth"] == "oauth" # tokens expire; there is no app-password session to end

      Client.for(context.http, credentials)
            .post("com.atproto.server.deleteSession", nil, token: credentials["refresh_jwt"])
    end

    # --- Publishing ----------------------------------------------------------------

    def capabilities(context:) = {}

    def validate(context:, target:)
      problems = Text.problems(target.text.to_s)
      raise SP::ValidationError, problems.join(" ") if problems.any?
      raise SP::ValidationError, "Bluesky posts can have at most #{MAX_IMAGES} images." if target.media.size > MAX_IMAGES

      true
    end

    # An adjusted JPEG when an image is too large or of a type Bluesky does
    # not take; an MP4 copy of other video (11-9).
    def media_variant(context:, media:)
      return video_variant(media) if media.media_kind == "video"
      raise SP::ValidationError, "Bluesky takes images and videos only." unless media.media_kind == "image"

      fits = IMAGE_TYPES.include?(media.content_type) && media.byte_size <= MAX_IMAGE_BYTES &&
             [media.width.to_i, media.height.to_i].max <= MAX_IMAGE_SIDE
      return nil if fits

      width, height = within_bytes(media, *scaled(media.width.to_i, media.height.to_i))
      { operation: "resize", output_format: "jpg", variant_key: "bluesky-#{width}x#{height}-q80",
        parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 80 } }
    end

    # Uploads the image as a blob; the blob reference is the handle. Videos
    # go through the video service and are polled until processed (11-9).
    def prepare_media(context:, media:, checkpoint:)
      return prepare_video(context, media, checkpoint) if media.media_kind == "video"

      credentials = context.credentials
      bytes = media.read(limit: MAX_IMAGE_BYTES)
      blob = Client.for(context.http, credentials).upload("com.atproto.repo.uploadBlob", bytes,
                                                                  content_type: media.content_type,
                                                                  token: credentials["access_jwt"])
      SP::MediaResult.ready({ "blob" => blob.fetch("blob"), "width" => media.width, "height" => media.height },
                            expires_at: Time.now.utc + BLOB_LIFETIME)
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      credentials = context.credentials
      created_at = (checkpoint && checkpoint["created_at"]) || Time.now.utc.iso8601(3)
      # Saved before sending so a lost response can be reconciled against it.
      context.checkpoints.save!({ "created_at" => created_at })
      record = { "$type" => COLLECTION, "text" => target.text.to_s, "createdAt" => created_at }
      facets = Text.link_facets(target.text.to_s)
      record["facets"] = facets if facets.any?
      videos = media_handles.select { |item| item["handle"]["video"] }
      if videos.any?
        if media_handles.size > 1
          raise SP::ValidationError, "A Bluesky post can have one video, without images."
        end

        record["embed"] = video_embed(videos.first)
      elsif media_handles.any?
        record["embed"] = { "$type" => "app.bsky.embed.images", "images" => media_handles.map { |item| image(item) } }
      end

      started = Time.now.utc
      receipt = SP::PublishReceipt.new(submission_started_at: started, idempotency_key: idempotency_key,
                                       checkpoint: { "created_at" => created_at, "did" => credentials["did"] })
      begin
        created = Client.for(context.http, credentials).post(
          "com.atproto.repo.createRecord", { repo: credentials["did"], collection: COLLECTION, record: record },
          token: credentials["access_jwt"], creates: true
        )
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      published(created["uri"], credentials, receipt)
    end

    # Looks for the record among the account's recent posts by its exact
    # creation time and text (02-5, Lost response).
    def reconcile(context:, receipt:)
      credentials = context.credentials
      created_at = receipt.checkpoint && receipt.checkpoint["created_at"]
      return SP::ReconcileResult.new(status: "unknown") unless created_at

      listed = Client.for(context.http, credentials).get(
        "com.atproto.repo.listRecords", { repo: credentials["did"], collection: COLLECTION, limit: RECONCILE_WINDOW },
        token: credentials["access_jwt"]
      )
      found = Array(listed["records"]).find { |item| item.dig("value", "createdAt") == created_at }
      return published(found["uri"], credentials, receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Metrics from each post view (02-5, Metrics); Bluesky reports no views.
    def fetch_metrics(context:, published_posts:)
      credentials = context.credentials
      client = Client.for(context.http, credentials)
      uris = published_posts.to_h { |post| ["at://#{credentials['did']}/#{COLLECTION}/#{post.remote_post_id}", post.remote_post_id] }
      found = {}
      uris.keys.each_slice(25) do |batch|
        query = batch.map { |uri| ["uris", uri] }
        Array(client.get("app.bsky.feed.getPosts", query, token: credentials["access_jwt"])["posts"]).each do |view|
          found[uris[view["uri"]]] = { "likes" => ["likeCount", view["likeCount"]], "replies" => ["replyCount", view["replyCount"]],
                                       "reposts" => ["repostCount", view["repostCount"]], "quotes" => ["quoteCount", view["quoteCount"]] }
        end
      end
      SP::MetricsResult.new(posts: found.transform_values { |m| metric_values(m) },
                            unavailable: (uris.values - found.keys).to_h { |id| [id, "deleted"] }, cost_micros: 0)
    end

    def metric_values(metrics)
      metrics.filter_map { |key, (name, value)| SP::MetricValue.new(key: key, value: value, provider_name: name) unless value.nil? }
    end

    private

    def video_variant(media)
      if media.duration_seconds.to_f > MAX_VIDEO_SECONDS
        raise SP::ValidationError, "Bluesky videos can be at most #{MAX_VIDEO_SECONDS / 60} minutes."
      end
      return nil if media.content_type == "video/mp4" && media.byte_size <= MAX_VIDEO_BYTES

      { operation: "transcode", output_format: "mp4", variant_key: "bluesky-mp4", parameters: { "quality" => 23 } }
    end

    # Checks the daily limits, streams the video to the video service, then
    # polls its job until the blob is ready.
    def prepare_video(context, media, checkpoint)
      credentials = context.credentials
      video = Client.new(context.http, self.class.video_service)
      job_id = checkpoint && checkpoint["job_id"]
      unless job_id
        raise SP::ValidationError, "This video is too large for Bluesky." if media.byte_size > MAX_VIDEO_BYTES

        limits = video.get("app.bsky.video.getUploadLimits", {},
                           token: service_token(context, credentials, did_web(self.class.video_service), "app.bsky.video.getUploadLimits"))
        unless limits["canUpload"]
          raise SP::RateLimited.new(limits["message"].presence || "Bluesky's daily video limit was reached.", scope: "account",
                                    retry_at: Time.now.utc.to_date.next_day.to_time, delivery_state: "not_submitted")
        end

        token = service_token(context, credentials, did_web(credentials["pds"]), "com.atproto.repo.uploadBlob")
        started = video.upload_stream("app.bsky.video.uploadVideo", { did: credentials["did"], name: "#{media.asset_id}.mp4" },
                                      size: media.byte_size, open: -> { media.open }, content_type: "video/mp4", token: token)
        job_id = (started["jobStatus"] || started)["jobId"]
      end
      status = video.get("app.bsky.video.getJobStatus", { jobId: job_id })["jobStatus"] || {}
      case status["state"]
      when "JOB_STATE_COMPLETED"
        SP::MediaResult.ready({ "video" => true, "blob" => status.fetch("blob"), "width" => media.width, "height" => media.height },
                              expires_at: Time.now.utc + BLOB_LIFETIME)
      when "JOB_STATE_FAILED"
        raise SP::ValidationError, "Bluesky couldn't process this video (#{status['error'] || status['message'] || 'failed'})."
      else
        SP::MediaResult.pending(checkpoint: { "job_id" => job_id }, next_poll_at: Time.now.utc + VIDEO_POLL)
      end
    end

    # A short-lived token from the account's PDS for one method at another service.
    def service_token(context, credentials, audience, method)
      Client.for(context.http, credentials)
            .get("com.atproto.server.getServiceAuth", { aud: audience, lxm: method, exp: Time.now.to_i + 1800 },
                 token: credentials["access_jwt"]).fetch("token")
    end

    def did_web(origin) = "did:web:#{URI(Client.origin(origin)).host}"

    def video_embed(item)
      handle = item["handle"]
      embed = { "$type" => "app.bsky.embed.video", "video" => handle["blob"] }
      embed["alt"] = item["alt_text"].to_s if item["alt_text"].present?
      embed["aspectRatio"] = { "width" => handle["width"], "height" => handle["height"] } if handle["width"].to_i.positive? && handle["height"].to_i.positive?
      embed
    end

    def image(item)
      handle = item["handle"]
      entry = { "image" => handle["blob"], "alt" => item["alt_text"].to_s }
      entry["aspectRatio"] = { "width" => handle["width"], "height" => handle["height"] } if handle["width"].to_i.positive? && handle["height"].to_i.positive?
      entry
    end

    # A JPEG still over the byte limit (often a copy made for this check) is
    # shrunk in proportion: its size at the new dimensions is estimated from
    # its bytes per pixel, with a 10% margin. The host offers each copy again.
    def within_bytes(media, width, height)
      pixels = media.width.to_i * media.height.to_i
      return [width, height] unless media.content_type == "image/jpeg" && pixels.positive?

      estimate = media.byte_size * (width * height).fdiv(pixels)
      return [width, height] if estimate <= MAX_IMAGE_BYTES

      factor = Math.sqrt(MAX_IMAGE_BYTES * 0.9 / estimate)
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end

    # The largest size within the side limit with the same aspect ratio, never larger than the source.
    def scaled(width, height)
      return [MAX_IMAGE_SIDE, MAX_IMAGE_SIDE] if width <= 0 || height <= 0

      factor = [MAX_IMAGE_SIDE.fdiv([width, height].max), 1.0].min
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end

    def published(uri, credentials, receipt, as: SP::PublishResult)
      rkey = uri.to_s.split("/").last
      as.new(status: "published", remote_post_id: rkey, receipt: receipt, published_at: Time.now.utc,
             remote_url: "https://bsky.app/profile/#{credentials['handle'] || credentials['did']}/post/#{rkey}")
    end

    def credential_set(session, identifier:, app_password:, entryway:)
      pds = session.dig("didDoc", "service")&.find { |s| s["id"].to_s.end_with?("#atproto_pds") }&.dig("serviceEndpoint")
      SP::CredentialSet.new(
        credentials: {
          "did" => session["did"], "handle" => session["handle"], "access_jwt" => session["accessJwt"],
          "refresh_jwt" => session["refreshJwt"], "pds" => Client.origin(pds || entryway),
          "entryway" => entryway, "identifier" => identifier, "app_password" => app_password
        },
        expires_at: token_expiry(session["accessJwt"]), scopes: []
      )
    end

    # The access token's exp claim; JWTs are not verified here, only read.
    def token_expiry(jwt)
      payload = JSON.parse(Base64.urlsafe_decode64(jwt.to_s.split(".")[1].to_s))
      payload["exp"] && Time.at(payload["exp"]).utc
    rescue ArgumentError, JSON::ParserError
      nil
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftBluesky::Addon
# ============================================================================
#
# SignalcraftBluesky::Addon (this file)
#   SP
#   COLLECTION
#   RECONCILE_WINDOW          How far back reconciliation looks for a post whose response was lost.
#   MAX_IMAGES                Image limits (02-5, Images: up to 4, about 1 MB each, verified at implementation).
#   MAX_IMAGE_BYTES
#   MAX_IMAGE_SIDE
#   IMAGE_TYPES
#   BLOB_LIFETIME             Blobs not referenced by a record are garbage-collected after about an hour.
#   VIDEO_SERVICE             Video (02-5, 11-9): one per post; verify the limits at implementation.
#   MAX_VIDEO_BYTES
#   MAX_VIDEO_SECONDS
#   VIDEO_POLL
#   video_service (writers)
#   self.video_service
#   credential_form(context:)
#   oauth_available?          Offered when the server is publicly reachable (its client metadata must be
#                             fetchable by Bluesky); otherwise only the app-password form.
#   client_metadata(base_url:)
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:, credentials:)
#   refresh_credentials(context:)  Refreshes the session; when the refresh token is no longer accepted, starts a
#                             new session with the stored app password.
#   revoke_credentials(context:)
#   capabilities(context:)
#   validate(context:, target:)
#   media_variant(context:, media:)  An adjusted JPEG when an image is too large or of a type Bluesky does not
#                             take; an MP4 copy of other video (11-9).
#   prepare_media(context:, media:, checkpoint:)  Uploads the image as a blob; the blob reference is the handle.
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)  Looks for the record among the account's recent posts by its exact creation
#                             time and text (02-5, Lost response).
#   fetch_metrics(context:, published_posts:)  Metrics from each post view (02-5, Metrics); Bluesky reports no
#                             views.
#   metric_values(metrics)
#   (private)
#   video_variant(media)
#   prepare_video(context, media, checkpoint)  Checks the daily limits, streams the video to the video service,
#                             then polls its job until the blob is ready.
#   service_token(context, credentials, audience, method)  A short-lived token from the account's PDS for one
#                             method at another service.
#   did_web(origin)
#   video_embed(item)
#   image(item)
#   scaled(width, height)     The largest size within the side limit with the same aspect ratio, never larger
#                             than the source.
#   published(uri, credentials, receipt, as:)
#   credential_set(session, identifier:, app_password:, entryway:)
#   token_expiry(jwt)         The access token's exp claim; JWTs are not verified here, only read.
