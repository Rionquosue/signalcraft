# frozen_string_literal: true

require "base64"

module SignalcraftX
  # The X social addon (design specifications/02-4; contract in 04). OAuth 2
  # with PKCE through the operator's registered app; posts cost credits, so
  # the host reserves `estimate_cost` against the monthly budget first.
  class Addon
    SP = SignalCraft::SocialPublisher
    API_HOST = "api.x.com"
    SCOPES = "tweet.read tweet.write users.read media.write offline.access"
    # Price per post from the summary reviewed (02-4, Cost); verify in the console.
    POST_COST_MICROS = 15_000
    POST_WITH_LINK_COST_MICROS = 200_000
    IMAGE_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
    MAX_IMAGE_BYTES = 5 * 1024 * 1024
    # Video X accepts (media/upload/initialize media_type), and the copy's longer side.
    VIDEO_TYPES = %w[video/mp4 video/quicktime].freeze
    MAX_VIDEO_SIDE = 1920
    MAX_IMAGES = 4
    CHUNK_BYTES = 4 * 1024 * 1024
    # Progress is checkpointed (returned as pending) after this many segments.
    SEGMENTS_PER_CALL = 8
    # Uploaded media must be attached within a day.
    MEDIA_LIFETIME = 20 * 3600

    class << self
      # Overridable for tests of chunked uploads.
      attr_writer :chunk_bytes, :segments_per_call

      def chunk_bytes = @chunk_bytes || CHUNK_BYTES
      def segments_per_call = @segments_per_call || SEGMENTS_PER_CALL
    end

    # --- Connecting ----------------------------------------------------------------

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(response_type: "code", client_id: context.client_credentials["client_id"],
                                  redirect_uri: callback_url, scope: SCOPES, state: state,
                                  code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{authorize_origin(context)}/i/oauth2/authorize?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      token(context, grant_type: "authorization_code", code: callback_payload["code"].to_s,
                     redirect_uri: callback_url, code_verifier: pkce_verifier)
    end

    # Refresh tokens rotate; a rejected one cannot be retried (04).
    def refresh_credentials(context:)
      token(context, grant_type: "refresh_token", refresh_token: context.credentials["refresh_token"])
    end

    def account_identity(context:, credentials:)
      user = Client.new(context.http, api_host(context), token: credentials["access_token"]).get("/2/users/me").fetch("data")
      SP::AccountIdentity.new(provider_account_id: user.fetch("id"), display_name: user["name"], handle: user["username"],
                              profile_url: "https://x.com/#{user['username']}", account_type: "personal")
    end

    def revoke_credentials(context:)
      client = context.client_credentials
      Client.new(context.http, api_host(context)).post("/2/oauth2/revoke", form: {
                                                         token: context.credentials["refresh_token"], client_id: client["client_id"]
                                                       }, headers: basic(client))
    end

    # --- Publishing ----------------------------------------------------------------

    def estimate_cost(context:, target:)
      Text.links?(target.text.to_s) ? POST_WITH_LINK_COST_MICROS : POST_COST_MICROS
    end

    def validate(context:, target:)
      length = Text.weighted_length(target.text.to_s)
      raise SP::ValidationError, "X posts can be at most #{Text::LIMIT} characters; this one has #{length}." if length > Text::LIMIT
      raise SP::ValidationError, "X posts can have at most #{MAX_IMAGES} images." if target.media.size > MAX_IMAGES

      true
    end

    # Images over 5 MB or of another type become a JPEG. X takes video only as
    # MP4 or MOV, so other video gets an MP4 copy (H.264/AAC-LC), at most
    # 1920 px on its longer side; MP4 and MOV are sent as they are.
    def media_variant(context:, media:)
      return video_variant(media) if media.media_kind == "video"
      return nil unless media.media_kind == "image"
      return nil if IMAGE_TYPES.include?(media.content_type) && media.byte_size <= MAX_IMAGE_BYTES

      width, height = within_bytes(media, *within(media.width.to_i, media.height.to_i, 4096))
      { operation: "resize", output_format: "jpg", variant_key: "x-#{width}x#{height}-q85",
        parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 85 } }
    end

    # Images use the simple upload; video uses chunked upload streamed from
    # the host, resumed from the checkpoint, then polled while X processes it.
    def prepare_media(context:, media:, checkpoint:)
      api = client(context)
      if media.media_kind == "image"
        data = api.post("/2/media/upload", multipart: {
                          fields: { "media_category" => "tweet_image" },
                          file: { name: "media", filename: "image", content_type: media.content_type,
                                  size: media.byte_size, open: -> { media.open } }
                        }).fetch("data")
        return ready(context, data.fetch("id"), media.alt_text)
      end

      state = checkpoint || {}
      unless state["media_id"]
        state["media_id"] = api.post("/2/media/upload/initialize", json: {
                                       media_type: media.content_type, total_bytes: media.byte_size,
                                       media_category: "tweet_video"
                                     }).dig("data", "id")
        # The media ID is saved by the host before any bytes are sent.
        return SP::MediaResult.pending(checkpoint: state, next_poll_at: Time.now.utc)
      end
      unless state["finalized"]
        return SP::MediaResult.pending(checkpoint: state, next_poll_at: Time.now.utc) unless append_segments(api, media, state)

        info = api.post("/2/media/upload/#{state['media_id']}/finalize").dig("data", "processing_info")
        state["finalized"] = true
        return pending(state, info) if info && info["state"] != "succeeded"
      end
      info = api.get("/2/media/upload", command: "STATUS", media_id: state["media_id"]).dig("data", "processing_info")
      raise SP::ValidationError, "X could not process this video." if info && info["state"] == "failed"
      return pending(state, info) if info && info["state"] != "succeeded"

      ready(context, state["media_id"], media.alt_text)
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      body = { text: target.text.to_s }
      body[:media] = { media_ids: media_handles.map { |item| item["handle"]["id"] } } if media_handles.any?
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: { "text" => target.text.to_s })
      begin
        data = client(context).post("/2/tweets", json: body, creates: true).fetch("data")
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      published(context, data.fetch("id"), receipt)
    end

    # Recent posts compared by text, with links (shortened by X) ignored
    # (02-4, Lost response).
    def reconcile(context:, receipt:)
      text = receipt.checkpoint && receipt.checkpoint["text"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless text

      started = Time.parse(receipt.submission_started_at.to_s) - 60
      posts = client(context).get("/2/users/#{context.social_account.provider_account_id}/tweets",
                                  max_results: 10, start_time: started.utc.iso8601)
      found = Array(posts["data"]).find { |post| comparable(post["text"]) == comparable(text) }
      return published(context, found["id"], receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Paid reads (02-4, Metrics): public metrics for every post, link clicks
    # (non-public, user context) only for posts from the last 30 days.
    READ_COST_MICROS = 5_000
    PUBLIC = { "impressions" => "impression_count", "likes" => "like_count", "replies" => "reply_count",
               "reposts" => "retweet_count", "quotes" => "quote_count", "saves" => "bookmark_count" }.freeze

    def fetch_metrics(context:, published_posts:)
      api = client(context)
      recent = published_posts.select { |post| post.published_at && post.published_at > Time.now.utc - (30 * 86_400) }.map(&:remote_post_id)
      posts = {}
      published_posts.map(&:remote_post_id).each_slice(100) do |ids|
        fields = ids.all? { |id| recent.include?(id) } ? "public_metrics,non_public_metrics" : "public_metrics"
        Array(api.get("/2/tweets", ids: ids.join(","), "tweet.fields": fields)["data"]).each do |tweet|
          public_metrics = tweet["public_metrics"] || {}
          values = PUBLIC.filter_map { |key, name| SP::MetricValue.new(key: key, value: public_metrics[name], provider_name: name) if public_metrics.key?(name) }
          clicks = tweet.dig("non_public_metrics", "url_link_clicks")
          values << SP::MetricValue.new(key: "link_clicks", value: clicks, provider_name: "url_link_clicks") unless clicks.nil?
          posts[tweet["id"]] = values
        end
      end
      unavailable = (published_posts.map(&:remote_post_id) - posts.keys).to_h { |id| [id, "deleted"] }
      SP::MetricsResult.new(posts: posts, unavailable: unavailable, cost_micros: published_posts.size * READ_COST_MICROS)
    end

    private

    def api_host(context) = context.respond_to?(:instance_host) ? context.instance_host : context.credentials["api_host"] || API_HOST

    # Tests point the registration at a local server; the real one signs in on x.com.
    def authorize_origin(context)
      context.instance_host == API_HOST ? "https://x.com" : Client.origin(context.instance_host)
    end

    def client(context)
      credentials = context.credentials
      Client.new(context.http, credentials["api_host"] || API_HOST, token: credentials["access_token"])
    end

    def basic(client) = { "Authorization" => "Basic #{Base64.strict_encode64("#{client['client_id']}:#{client['client_secret']}")}" }

    def token(context, **form)
      client = context.client_credentials
      data = Client.new(context.http, api_host(context))
                   .post("/2/oauth2/token", form: form.merge(client_id: client["client_id"]), headers: basic(client))
      SP::CredentialSet.new(
        credentials: { "access_token" => data.fetch("access_token"), "refresh_token" => data["refresh_token"],
                       "api_host" => api_host(context) },
        expires_at: data["expires_in"] && Time.now.utc + data["expires_in"].to_i, scopes: data["scope"].to_s.split
      )
    rescue SP::ValidationError, SP::AuthenticationExpired
      raise SP::ReauthorizationRequired, "X did not accept the sign-in."
    end

    # Appends up to segments_per_call segments from where the checkpoint left
    # off. True when every byte has been sent.
    def append_segments(api, media, state)
      index = state["next_segment"].to_i
      sent = 0
      buffer = +"".b
      send_segment = lambda do |segment|
        api.post("/2/media/upload/#{state['media_id']}/append", multipart: {
                   fields: { "segment_index" => index.to_s },
                   file: { name: "media", filename: "chunk", content_type: "application/octet-stream",
                           size: segment.bytesize, open: -> { [segment] } }
                 })
        index += 1
        sent += 1
        state["next_segment"] = index
      end
      media.open(offset: index * self.class.chunk_bytes).each do |bytes|
        buffer << bytes
        send_segment.call(buffer.slice!(0, self.class.chunk_bytes)) while buffer.bytesize >= self.class.chunk_bytes && sent < self.class.segments_per_call
        return false if sent >= self.class.segments_per_call && index * self.class.chunk_bytes < media.byte_size
      end
      send_segment.call(buffer) unless buffer.empty?
      true
    end

    def pending(state, info)
      SP::MediaResult.pending(checkpoint: state, next_poll_at: Time.now.utc + [info["check_after_secs"].to_i, 2].max)
    end

    def ready(context, id, alt_text)
      if alt_text.to_s.strip != ""
        client(context).post("/2/media/metadata", json: { id: id, metadata: { alt_text: { text: alt_text.to_s[0, 1000] } } })
      end
      SP::MediaResult.ready({ "id" => id.to_s }, expires_at: Time.now.utc + MEDIA_LIFETIME)
    end

    def published(context, id, receipt, as: SP::PublishResult)
      handle = context.social_account.handle
      as.new(status: "published", remote_post_id: id.to_s, receipt: receipt, published_at: Time.now.utc,
             remote_url: "https://x.com/#{handle || 'i'}/status/#{id}")
    end

    def comparable(text) = text.to_s.gsub(Text::URL, "").gsub(/\s+/, " ").strip

    # A JPEG still over 5 MB (often a copy made for this check) is shrunk in
    # proportion to its bytes per pixel, with a 10% margin. The host offers
    # each copy again.
    def within_bytes(media, width, height)
      pixels = media.width.to_i * media.height.to_i
      return [width, height] unless media.content_type == "image/jpeg" && pixels.positive?

      estimate = media.byte_size * (width * height).fdiv(pixels)
      return [width, height] if estimate <= MAX_IMAGE_BYTES

      factor = Math.sqrt(MAX_IMAGE_BYTES * 0.9 / estimate)
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end

    def video_variant(media)
      return nil if VIDEO_TYPES.include?(media.content_type)

      width, height = within(media.width.to_i, media.height.to_i, MAX_VIDEO_SIDE).map { |side| side - (side % 2) }
      { operation: "transcode", output_format: "mp4", variant_key: "x-mp4-#{width}x#{height}",
        parameters: { "width" => width, "height" => height, "fit" => "contain", "quality" => 23 } }
    end

    def within(width, height, side)
      return [side, side] if width <= 0 || height <= 0

      factor = [side.fdiv([width, height].max), 1.0].min
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftX::Addon
# ============================================================================
#
# SignalcraftX::Addon (this file)
#   SP
#   API_HOST
#   SCOPES
#   POST_COST_MICROS          Price per post from the summary reviewed (02-4, Cost); verify in the console.
#   POST_WITH_LINK_COST_MICROS
#   IMAGE_TYPES
#   MAX_IMAGE_BYTES
#   MAX_IMAGES
#   CHUNK_BYTES
#   SEGMENTS_PER_CALL         Progress is checkpointed (returned as pending) after this many segments.
#   MEDIA_LIFETIME            Uploaded media must be attached within a day.
#   chunk_bytes, segments_per_call (writers)  Overridable for tests of chunked uploads.
#   self.chunk_bytes
#   self.segments_per_call
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   refresh_credentials(context:)  Refresh tokens rotate; a rejected one cannot be retried (04).
#   account_identity(context:, credentials:)
#   revoke_credentials(context:)
#   estimate_cost(context:, target:)
#   validate(context:, target:)
#   media_variant(context:, media:)  Images over 5 MB or of another type become a JPEG; video is sent as is.
#   prepare_media(context:, media:, checkpoint:)  Images use the simple upload; video uses chunked upload
#                             streamed from the host, resumed from the checkpoint, then polled while X processes
#                             it.
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)  Recent posts compared by text, with links (shortened by X) ignored (02-4,
#                             Lost response).
#   READ_COST_MICROS          Paid reads (02-4, Metrics): public metrics for every post, link clicks
#                             (non-public, user context) only for posts from the last 30 days.
#   PUBLIC
#   fetch_metrics(context:, published_posts:)
#   (private)
#   api_host(context)
#   authorize_origin(context)  Tests point the registration at a local server; the real one signs in on x.com.
#   client(context)
#   basic(client)
#   token(context, **form)
#   append_segments(api, media, state)  Appends up to segments_per_call segments from where the checkpoint left
#                             off.
#   pending(state, info)
#   ready(context, id, alt_text)
#   published(context, id, receipt, as:)
#   comparable(text)
#   within(width, height, side)
