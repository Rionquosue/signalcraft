# frozen_string_literal: true

module SignalcraftInstagram
  # The Instagram social addon (design specifications/02-1; contract in 04),
  # with Instagram Login through the operator's Meta app.
  #
  # Instagram fetches media from URLs, and a container's caption is fixed
  # when it is created, so containers are made at publish time from signed
  # host URLs. Publishing returns pending with the container in the receipt;
  # reconciliation polls the container about once a minute and calls
  # media_publish when it is finished (02-1: "reconcile through container
  # status").
  class Addon
    SP = SignalCraft::SocialPublisher
    GRAPH = "graph.instagram.com"
    VERSION = "v23.0"
    SCOPES = "instagram_business_basic,instagram_business_content_publish,instagram_business_manage_insights"
    MAX_CAROUSEL = 20
    MAX_IMAGE_SIDE = 1440
    CAPTION_LIMIT = 2200
    POLL = 60
    SIGNED_URL_LIFETIME = 6 * 3600

    # --- Connecting ----------------------------------------------------------------

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(client_id: context.client_credentials["client_id"], redirect_uri: callback_url,
                                  response_type: "code", scope: SCOPES, state: state)
      SP::AuthorizationRequest.new(url: "#{origin(context, 'https://www.instagram.com')}/oauth/authorize?#{query}")
    end

    # Exchanges the code for a short-lived token, then for a 60-day token.
    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      client = context.client_credentials
      short = Client.new(context.http, origin(context, "https://api.instagram.com")).post("/oauth/access_token", form: {
                                                                                            client_id: client["client_id"], client_secret: client["client_secret"],
                                                                                            grant_type: "authorization_code", redirect_uri: callback_url,
                                                                                            code: callback_payload["code"].to_s
                                                                                          })
      long = Client.new(context.http, graph(context)).get("/access_token", grant_type: "ig_exchange_token",
                                                                             client_secret: client["client_secret"],
                                                                             access_token: short.fetch("access_token"))
      credential_set(context, long)
    end

    def refresh_credentials(context:)
      data = Client.new(context.http, graph(context)).get("/refresh_access_token", grant_type: "ig_refresh_token",
                                                                                     access_token: context.credentials["access_token"])
      credential_set(context, data)
    rescue SP::ValidationError
      raise SP::ReauthorizationRequired, "Instagram no longer accepts this sign-in."
    end

    def account_identity(context:, credentials:)
      me = Client.new(context.http, credentials["graph"], token: credentials["access_token"])
                 .get("/#{VERSION}/me", fields: "user_id,username,name,account_type")
      SP::AccountIdentity.new(provider_account_id: (me["user_id"] || me["id"]).to_s, handle: me["username"],
                              display_name: me["name"].presence || me["username"],
                              profile_url: "https://www.instagram.com/#{me['username']}", account_type: me["account_type"].to_s.downcase)
    end

    # --- Publishing ----------------------------------------------------------------

    def validate(context:, target:)
      raise SP::ValidationError, "Instagram posts need a photo or video." if target.media.empty?
      raise SP::ValidationError, "Instagram carousels hold at most #{MAX_CAROUSEL} items." if target.media.size > MAX_CAROUSEL
      raise SP::ValidationError, "Instagram captions can be at most #{CAPTION_LIMIT} characters." if target.text.to_s.length > CAPTION_LIMIT

      true
    end

    # Images must be JPEG; videos are sent as H.264 MP4 (02-1, Media).
    def media_variant(context:, media:)
      case media.media_kind
      when "image"
        return nil if media.content_type == "image/jpeg" && media.width.to_i <= MAX_IMAGE_SIDE

        width, height = within(media.width.to_i, media.height.to_i, MAX_IMAGE_SIDE)
        { operation: "resize", output_format: "jpg", variant_key: "instagram-#{width}x#{height}-q90",
          parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 90 } }
      when "video"
        return nil if media.content_type == "video/mp4"

        { operation: "transcode", output_format: "mp4", variant_key: "instagram-mp4",
          parameters: { "quality" => 23, "audio_bitrate_kbps" => 128 } }
      else
        raise SP::ValidationError, "Instagram can't post audio files."
      end
    end

    # Nothing to upload: Instagram fetches each file from a signed URL when
    # its container is created. The handle says which asset and kind.
    def prepare_media(context:, media:, checkpoint:)
      SP::MediaResult.ready({ "asset_id" => media.asset_id, "kind" => media.media_kind })
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      enforce_publishing_limit(context)
      state = checkpoint || {}
      state["container"] ||= create_containers(context, target.text.to_s, media_handles)
      context.checkpoints.save!(state)
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: state)
      SP::PublishResult.pending(next_poll_at: Time.now.utc + POLL, receipt: receipt)
    end

    # Polls the container; publishes it once finished.
    def reconcile(context:, receipt:)
      state = receipt.checkpoint || {}
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless state["container"]
      return published_result(context, state["media_id"], receipt) if state["media_id"]

      api = client(context)
      status = api.get("/#{VERSION}/#{state['container']}", fields: "status_code,status").fetch("status_code", "IN_PROGRESS")
      case status
      when "FINISHED"
        published = api.post("/#{VERSION}/#{user_id(context)}/media_publish", form: { creation_id: state["container"] }, creates: true)
        return published_result(context, published["id"], receipt) if published["id"]

        SP::ReconcileResult.new(status: "pending", receipt: receipt, next_poll_at: Time.now.utc + POLL)
      when "PUBLISHED"
        media = api.get("/#{VERSION}/#{user_id(context)}/media", fields: "id,timestamp", limit: 5).fetch("data", [])
        media.any? ? published_result(context, media.first["id"], receipt) : SP::ReconcileResult.new(status: "unknown", receipt: receipt)
      when "EXPIRED"
        # A new container is made on the retry (02-1, Errors).
        context.checkpoints.save!({})
        SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
      when "ERROR"
        raise SP::PermanentFailure.new("Instagram could not process this media.", delivery_state: "not_submitted")
      else
        SP::ReconcileResult.new(status: "pending", receipt: receipt, next_poll_at: Time.now.utc + POLL)
      end
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Media insights (02-1, Metrics); watch times arrive in milliseconds.
    INSIGHTS = { "views" => "views", "reach" => "reach", "likes" => "likes", "replies" => "comments", "shares" => "shares",
                 "saves" => "saved" }.freeze
    REELS = { "avg_watch_seconds" => "ig_reels_avg_watch_time", "total_watch_seconds" => "ig_reels_video_view_total_time" }.freeze

    def fetch_metrics(context:, published_posts:)
      api = client(context)
      posts = {}
      unavailable = {}
      published_posts.each do |post|
        data = api.get("/#{VERSION}/#{post.remote_post_id}/insights", metric: (INSIGHTS.values + REELS.values).join(",")).fetch("data", [])
        by_name = data.to_h { |item| [item["name"], item.dig("total_value", "value") || item.dig("values", 0, "value")] }
        values = INSIGHTS.filter_map { |key, name| SP::MetricValue.new(key: key, value: by_name[name], provider_name: name) unless by_name[name].nil? }
        REELS.each do |key, name|
          values << SP::MetricValue.new(key: key, value: by_name[name].to_f / 1000, provider_name: name) unless by_name[name].nil?
        end
        posts[post.remote_post_id] = values
      rescue SP::ValidationError
        unavailable[post.remote_post_id] = "not_available"
      end
      SP::MetricsResult.new(posts: posts, unavailable: unavailable, cost_micros: 0)
    end

    private

    def origin(context, default)
      host = context.respond_to?(:instance_host) ? context.instance_host : nil
      host.nil? || host == GRAPH ? default : Client.origin(host)
    end

    def graph(context) = origin(context, "https://#{GRAPH}")

    def client(context)
      credentials = context.credentials
      Client.new(context.http, credentials["graph"], token: credentials["access_token"])
    end

    def user_id(context) = context.social_account.provider_account_id

    def credential_set(context, data)
      SP::CredentialSet.new(credentials: { "access_token" => data.fetch("access_token"), "graph" => graph(context) },
                            expires_at: Time.now.utc + data.fetch("expires_in", 5_184_000).to_i, scopes: SCOPES.split(","))
    end

    # 100 API-published posts per rolling 24 hours (02-1, Limit).
    def enforce_publishing_limit(context)
      data = client(context).get("/#{VERSION}/#{user_id(context)}/content_publishing_limit", fields: "quota_usage,config")
                            .fetch("data", [{}]).first || {}
      total = data.dig("config", "quota_total") || 100
      return if data["quota_usage"].to_i < total

      raise SP::RateLimited.new("This Instagram account reached its daily publishing limit.", scope: "account",
                                                                                               retry_at: Time.now.utc + 3600, delivery_state: "not_submitted")
    end

    # One container for a single file; children plus a carousel container for several.
    def create_containers(context, caption, handles)
      api = client(context)
      base = "/#{VERSION}/#{user_id(context)}/media"
      kind = context.settings["media_type"].presence || "feed"
      if handles.size == 1
        handle = handles.first["handle"]
        fields = media_fields(context, handle, single_type(kind, handle["kind"]))
        fields[:caption] = caption unless kind == "story"
        fields[:alt_text] = handles.first["alt_text"] if handles.first["alt_text"].present? && handle["kind"] == "image"
        return api.post(base, form: fields).fetch("id")
      end

      children = handles.map do |item|
        fields = media_fields(context, item["handle"], item["handle"]["kind"] == "video" ? "VIDEO" : nil).merge(is_carousel_item: true)
        api.post(base, form: fields).fetch("id")
      end
      api.post(base, form: { media_type: "CAROUSEL", children: children.join(","), caption: caption }).fetch("id")
    end

    def single_type(kind, media_kind)
      return "STORIES" if kind == "story"

      media_kind == "video" ? "REELS" : nil
    end

    def media_fields(context, handle, media_type)
      url = context.media_signed_url(handle["asset_id"], expires_in: SIGNED_URL_LIFETIME)
      fields = handle["kind"] == "video" ? { video_url: url } : { image_url: url }
      fields[:media_type] = media_type if media_type
      fields
    end

    def published_result(context, media_id, receipt)
      permalink = client(context).get("/#{VERSION}/#{media_id}", fields: "permalink")["permalink"]
      SP::ReconcileResult.new(status: "published", remote_post_id: media_id.to_s, remote_url: permalink,
                              published_at: Time.now.utc, receipt: receipt)
    rescue SP::Error
      SP::ReconcileResult.new(status: "published", remote_post_id: media_id.to_s, published_at: Time.now.utc, receipt: receipt)
    end

    def within(width, height, side)
      return [side, side] if width <= 0 || height <= 0

      factor = [side.fdiv(width), 1.0].min
      [[(width * factor).floor, 16].max, [(height * factor).floor, 16].max]
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftInstagram::Addon
# ============================================================================
#
# SignalcraftInstagram::Addon (this file)
#   SP
#   GRAPH
#   VERSION
#   SCOPES
#   MAX_CAROUSEL
#   MAX_IMAGE_SIDE
#   CAPTION_LIMIT
#   POLL
#   SIGNED_URL_LIFETIME
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)  Exchanges the code for a
#                             short-lived token, then for a 60-day token.
#   refresh_credentials(context:)
#   account_identity(context:, credentials:)
#   validate(context:, target:)
#   media_variant(context:, media:)  Images must be JPEG; videos are sent as H.264 MP4 (02-1, Media).
#   prepare_media(context:, media:, checkpoint:)  Nothing to upload: Instagram fetches each file from a signed
#                             URL when its container is created.
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)  Polls the container; publishes it once finished.
#   INSIGHTS                  Media insights (02-1, Metrics); watch times arrive in milliseconds.
#   REELS
#   fetch_metrics(context:, published_posts:)
#   (private)
#   origin(context, default)
#   graph(context)
#   client(context)
#   user_id(context)
#   credential_set(context, data)
#   enforce_publishing_limit(context)  100 API-published posts per rolling 24 hours (02-1, Limit).
#   create_containers(context, caption, handles)  One container for a single file; children plus a carousel
#                             container for several.
#   single_type(kind, media_kind)
#   media_fields(context, handle, media_type)
#   published_result(context, media_id, receipt)
#   within(width, height, side)
