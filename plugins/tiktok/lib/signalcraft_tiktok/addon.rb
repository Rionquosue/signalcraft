# frozen_string_literal: true

require "json"

module SignalcraftTiktok
  # The TikTok social addon (design specifications/02-2; contract in 04).
  #
  # The caption and privacy are fixed when a post is initialized, so publish
  # checks creator info, initializes a FILE_UPLOAD post and sends the video
  # in sequential chunks, saving the upload URL and offset after each one.
  # It then returns pending; reconciliation polls the publish status.
  class Addon
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    API = "open.tiktokapis.com"
    SCOPES = "user.info.basic,video.publish,video.list"
    MB = 1024 * 1024
    # Files under 5 MB go in one chunk; otherwise 10 MB chunks, the last
    # holding the remainder (02-2, Upload).
    SINGLE_CHUNK_LIMIT = 5 * MB
    CHUNK_BYTES = 10 * MB
    POLL = 15
    CAPTION_LIMIT = 2200

    class << self
      attr_writer :chunk_bytes, :single_chunk_limit

      def chunk_bytes = @chunk_bytes || CHUNK_BYTES
      def single_chunk_limit = @single_chunk_limit || SINGLE_CHUNK_LIMIT

      # [chunk size, chunk count] per TikTok's rules: count = floor(size /
      # chunk), and the last chunk takes the remainder.
      def chunking(size)
        return [size, 1] if size < single_chunk_limit

        [chunk_bytes, [size / chunk_bytes, 1].max]
      end
    end

    # --- Connecting ----------------------------------------------------------------

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(client_key: context.client_credentials["client_key"], scope: SCOPES,
                                  response_type: "code", redirect_uri: callback_url, state: state,
                                  code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{origin(context, 'https://www.tiktok.com')}/v2/auth/authorize/?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      token(context, grant_type: "authorization_code", code: callback_payload["code"].to_s, redirect_uri: callback_url,
                     code_verifier: pkce_verifier)
    end

    def refresh_credentials(context:)
      token(context, grant_type: "refresh_token", refresh_token: context.credentials["refresh_token"])
    end

    def account_identity(context:, credentials:)
      user = call(context.http, credentials, :get, "/v2/user/info/?fields=open_id,display_name,username").dig("data", "user")
      SP::AccountIdentity.new(provider_account_id: user.fetch("open_id"), display_name: user["display_name"],
                              handle: user["username"], profile_url: user["username"] && "https://www.tiktok.com/@#{user['username']}",
                              account_type: "creator")
    end

    # Whether the operator's app passed TikTok's audit decides if posts can be public.
    def capabilities(context:)
      { "audited" => context.client_credentials["audited"] == true }
    end

    # --- Publishing ----------------------------------------------------------------

    # Photo posts (11-10): verify the count, size and type at implementation.
    MAX_PHOTOS = 35
    PHOTO_SIDE = 1080
    PHOTO_BYTES = 20_000_000
    PHOTO_TYPES = %w[image/jpeg image/webp].freeze
    TITLE_LIMIT = 90

    def validate(context:, target:)
      raise SP::ValidationError, "TikTok posts need a photo or video." if target.media.empty?
      raise SP::ValidationError, "TikTok photo posts take up to #{MAX_PHOTOS} photos." if target.media.size > MAX_PHOTOS
      raise SP::ValidationError, "TikTok captions can be at most #{CAPTION_LIMIT} characters." if target.text.to_s.length > CAPTION_LIMIT

      true
    end

    # H.264 MP4 is preferred; other video is converted. Photos are JPEG or
    # WebP up to 1080 pixels and 20 MB; others get a 1080-pixel JPEG copy.
    def media_variant(context:, media:)
      return photo_variant(media) if media.media_kind == "image"
      raise SP::ValidationError, "TikTok takes photos and videos only." unless media.media_kind == "video"
      return nil if media.content_type == "video/mp4"

      { operation: "transcode", output_format: "mp4", variant_key: "tiktok-mp4", parameters: { "quality" => 23 } }
    end

    def prepare_media(context:, media:, checkpoint:)
      SP::MediaResult.ready({ "asset_id" => media.asset_id })
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      kinds = media_handles.map { |item| context.media_input(item["handle"]["asset_id"]).media_kind }.uniq
      return publish_photos(context, target, media_handles, idempotency_key, checkpoint) if kinds == ["image"]
      raise SP::ValidationError, "TikTok posts take one video, or photos only." if media_handles.size > 1

      credentials = context.credentials
      media = context.media_input(media_handles.first["handle"]["asset_id"])
      state = checkpoint || {}
      state = initialize_post(context, credentials, target, media) unless state["upload_url"]
      context.checkpoints.save!(state)
      upload(context, media, state)
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       remote_request_id: state["publish_id"], checkpoint: state)
      SP::PublishResult.pending(next_poll_at: Time.now.utc + POLL, receipt: receipt)
    end

    def reconcile(context:, receipt:)
      publish_id = receipt.checkpoint && receipt.checkpoint["publish_id"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless publish_id

      data = call(context.http, context.credentials, :post, "/v2/post/publish/status/fetch/", json: { publish_id: publish_id })
               .fetch("data", {})
      case data["status"]
      when "PUBLISH_COMPLETE"
        id = Array(data["publicaly_available_post_id"]).first || publish_id
        handle = context.social_account.handle
        kind = receipt.checkpoint["photo"] ? "photo" : "video"
        SP::ReconcileResult.new(status: "published", remote_post_id: id.to_s, published_at: Time.now.utc, receipt: receipt,
                                remote_url: handle && id != publish_id ? "https://www.tiktok.com/@#{handle}/#{kind}/#{id}" : nil)
      when "FAILED"
        raise SP::PermanentFailure.new("TikTok could not publish this video (#{data['fail_reason'] || 'failed'}).",
                                       delivery_state: "not_submitted")
      else
        SP::ReconcileResult.new(status: "pending", receipt: receipt, next_poll_at: Time.now.utc + POLL)
      end
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Video object counts (02-2, Metrics), up to 20 videos per query.
    def fetch_metrics(context:, published_posts:)
      posts = {}
      published_posts.map(&:remote_post_id).each_slice(20) do |ids|
        videos = call(context.http, context.credentials, :post, "/v2/video/query/?fields=id,view_count,like_count,comment_count,share_count",
                      json: { filters: { video_ids: ids } }).dig("data", "videos") || []
        videos.each do |video|
          posts[video["id"].to_s] = { "views" => "view_count", "likes" => "like_count", "replies" => "comment_count", "shares" => "share_count" }
                                    .filter_map { |key, name| SP::MetricValue.new(key: key, value: video[name], provider_name: name) unless video[name].nil? }
        end
      end
      unavailable = (published_posts.map(&:remote_post_id) - posts.keys).to_h { |id| [id, "deleted"] }
      SP::MetricsResult.new(posts: posts, unavailable: unavailable, cost_micros: 0)
    end

    private

    def origin(context, default)
      host = context.respond_to?(:instance_host) ? context.instance_host : nil
      host.nil? || host == API ? default : base(host)
    end

    def base(host) = host.to_s.match?(%r{\Ahttps?://}) ? host.to_s.chomp("/") : "https://#{host}"

    def token(context, **form)
      client = context.client_credentials
      data = request(context.http, base(origin(context, "https://#{API}")), nil, :post, "/v2/oauth/token/",
                     form: form.merge(client_key: client["client_key"], client_secret: client["client_secret"]))
      raise SP::ReauthorizationRequired, "TikTok did not accept the sign-in." unless data["access_token"]

      SP::CredentialSet.new(
        credentials: { "access_token" => data["access_token"], "refresh_token" => data["refresh_token"],
                       "api" => origin(context, "https://#{API}") },
        expires_at: Time.now.utc + data.fetch("expires_in", 86_400).to_i, scopes: data["scope"].to_s.split(",")
      )
    end

    def photo_variant(media)
      side = [media.width.to_i, media.height.to_i].max
      fits = PHOTO_TYPES.include?(media.content_type) && media.byte_size <= PHOTO_BYTES && side.between?(1, PHOTO_SIDE)
      return nil if fits

      factor = side.positive? ? [PHOTO_SIDE.fdiv(side), 1.0].min : 1.0
      width = [(media.width.to_i * factor).floor, 16].max
      height = [(media.height.to_i * factor).floor, 16].max
      { operation: "resize", output_format: "jpg", variant_key: "tiktok-photo-#{width}x#{height}",
        parameters: { "width" => width, "height" => height, "fit" => "contain", "jpeg_quality" => 85 } }
    end

    # Photos are fetched by TikTok from signed URLs on the media address, so
    # the owner must have verified that address with TikTok (11-10).
    def publish_photos(context, target, media_handles, idempotency_key, checkpoint)
      unless context.settings["photo_domain_verified"] == true
        raise SP::ValidationError, "TikTok photo posts need this server's media address verified with TikTok. " \
                                   "Turn on \"Media address verified with TikTok\" in Settings → Plugins once it is."
      end

      state = checkpoint
      unless state && state["publish_id"]
        privacy, allow_comments = creator_choices(context, context.credentials)
        urls = media_handles.map { |item| context.media_signed_url(item["handle"]["asset_id"], expires_in: 6 * 3600) }
        text = target.text.to_s
        data = call(context.http, context.credentials, :post, "/v2/post/publish/content/init/", json: {
                      post_info: { title: text.lines.first.to_s.strip[0, TITLE_LIMIT], description: text,
                                   privacy_level: privacy, disable_comment: !allow_comments },
                      source_info: { source: "PULL_FROM_URL", photo_cover_index: 0, photo_images: urls },
                      post_mode: "DIRECT_POST", media_type: "PHOTO"
                    }).fetch("data")
        state = { "publish_id" => data.fetch("publish_id"), "photo" => true }
        context.checkpoints.save!(state)
      end
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       remote_request_id: state["publish_id"], checkpoint: state)
      SP::PublishResult.pending(next_poll_at: Time.now.utc + POLL, receipt: receipt)
    end

    # The privacy level and comment setting this creator allows right now.
    def creator_choices(context, credentials)
      creator = call(context.http, credentials, :post, "/v2/post/publish/creator_info/query/", json: {}).fetch("data", {})
      options = Array(creator["privacy_level_options"])
      audited = (context.social_account.capabilities || {})["audited"] == true
      privacy = audited ? (context.settings["privacy_level"].presence || options.first) : "SELF_ONLY"
      raise SP::ValidationError, "This TikTok account can't post with visibility #{privacy}." unless options.include?(privacy)

      allow_comments = context.settings.fetch("allow_comments", true)
      raise SP::ValidationError, "This TikTok account has comments turned off." if allow_comments && creator["comment_disabled"]

      [privacy, allow_comments]
    end

    # Creator info first: the chosen privacy and comment setting must be
    # allowed for this creator right now (02-2, Creator info).
    def initialize_post(context, credentials, target, media)
      creator = call(context.http, credentials, :post, "/v2/post/publish/creator_info/query/", json: {}).fetch("data", {})
      options = Array(creator["privacy_level_options"])
      audited = (context.social_account.capabilities || {})["audited"] == true
      privacy = audited ? (context.settings["privacy_level"].presence || options.first) : "SELF_ONLY"
      raise SP::ValidationError, "This TikTok account can't post with visibility #{privacy}." unless options.include?(privacy)

      allow_comments = context.settings.fetch("allow_comments", true)
      raise SP::ValidationError, "This TikTok account has comments turned off." if allow_comments && creator["comment_disabled"]

      chunk, count = self.class.chunking(media.byte_size)
      data = call(context.http, credentials, :post, "/v2/post/publish/video/init/", json: {
                    post_info: { title: target.text.to_s, privacy_level: privacy, disable_comment: !allow_comments },
                    source_info: { source: "FILE_UPLOAD", video_size: media.byte_size, chunk_size: chunk,
                                   total_chunk_count: count }
                  }).fetch("data")
      { "publish_id" => data.fetch("publish_id"), "upload_url" => data.fetch("upload_url"), "chunk_size" => chunk,
        "chunk_count" => count, "next_chunk" => 0 }
    end

    # Sends the remaining chunks with Content-Range; a 403 means the upload
    # URL expired, so the next attempt starts a new upload.
    def upload(context, media, state)
      size = media.byte_size
      chunk = state["chunk_size"]
      while state["next_chunk"] < state["chunk_count"]
        index = state["next_chunk"]
        first = index * chunk
        last = index == state["chunk_count"] - 1 ? size - 1 : first + chunk - 1
        bytes = read_range(media, first, last - first + 1)
        response = context.http.put(state["upload_url"], body: bytes,
                                                         headers: { "Content-Type" => media.content_type,
                                                                    "Content-Range" => "bytes #{first}-#{last}/#{size}" })
        if response.status == 403
          context.checkpoints.save!({})
          raise SP::TransientFailure.new("The TikTok upload link expired; a new upload will start.", delivery_state: "not_submitted")
        end
        raise SP::TransientFailure.new("TikTok did not accept a video chunk.", delivery_state: "not_submitted") unless response.success?

        state["next_chunk"] = index + 1
        context.checkpoints.save!(state)
      end
    rescue Http::ConnectionFailed, Http::Timeout
      raise SP::TransientFailure.new("The TikTok upload was interrupted; it will resume.", delivery_state: "not_submitted")
    end

    def read_range(media, offset, length)
      buffer = +"".b
      media.open(offset: offset).each do |bytes|
        buffer << bytes
        break if buffer.bytesize >= length
      end
      buffer.byteslice(0, length)
    end

    def call(http, credentials, verb, path, json: nil)
      request(http, credentials["api"] || "https://#{API}", credentials["access_token"], verb, path, json: json)
    end

    # TikTok answers { "data": ..., "error": { "code": "ok" | ..., "message": ... } }.
    def request(http, api, token, verb, path, json: nil, form: nil)
      headers = token ? { "Authorization" => "Bearer #{token}" } : {}
      response = http.public_send(verb, "#{base(api)}#{path}", headers: headers, json: json, form: form)
      data = JSON.parse(response.body.to_s.presence || "{}")
      code = data.dig("error", "code") || data["error"]
      return data if response.success? && (code.nil? || code == "ok")

      raise error_for(response.status, code.to_s, data.dig("error", "message") || data["error_description"])
    rescue JSON::ParserError
      raise SP::TransientFailure.new("TikTok returned an unreadable answer.", delivery_state: "not_submitted")
    rescue Http::ConnectionFailed, Http::Timeout, Http::Error => e
      raise SP::TransientFailure.new("TikTok could not be reached (#{e.class.name.split('::').last}).", delivery_state: "not_submitted")
    end

    def error_for(status, code, message)
      case code
      when "access_token_invalid", "token_expired" then SP::AuthenticationExpired.new("The TikTok sign-in expired", provider_code: code, delivery_state: "not_submitted")
      when "scope_not_authorized", "invalid_grant", "unaudited_client_can_only_post_to_private_accounts"
        SP::ReauthorizationRequired.new(message.presence || "TikTok withdrew a permission", provider_code: code)
      when "rate_limit_exceeded", "spam_risk_too_many_posts", "spam_risk_user_banned_from_posting"
        SP::RateLimited.new("TikTok is limiting posts from this account.", scope: "account", provider_code: code,
                                                                          retry_at: Time.now.utc + 3600, delivery_state: "not_submitted")
      else
        if status >= 500
          SP::TransientFailure.new("TikTok had a temporary problem", provider_code: code, delivery_state: "not_submitted")
        else
          SP::ValidationError.new(message.to_s[0, 300].presence || "TikTok rejected the post", provider_code: code)
        end
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftTiktok::Addon
# ============================================================================
#
# SignalcraftTiktok::Addon (this file)
#   SP
#   API
#   SCOPES
#   MB
#   SINGLE_CHUNK_LIMIT        Files under 5 MB go in one chunk; otherwise 10 MB chunks, the last holding the
#                             remainder (02-2, Upload).
#   CHUNK_BYTES
#   POLL
#   CAPTION_LIMIT
#   chunk_bytes, single_chunk_limit (writers)
#   self.chunk_bytes
#   self.single_chunk_limit
#   self.chunking(size)       [chunk size, chunk count] per TikTok's rules: count = floor(size / chunk), and the
#                             last chunk takes the remainder.
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   refresh_credentials(context:)
#   account_identity(context:, credentials:)
#   capabilities(context:)    Whether the operator's app passed TikTok's audit decides if posts can be public.
#   MAX_PHOTOS                Photo posts (11-10): verify the count, size and type at implementation.
#   PHOTO_SIDE
#   PHOTO_BYTES
#   PHOTO_TYPES
#   TITLE_LIMIT
#   validate(context:, target:)
#   media_variant(context:, media:)  H.264 MP4 is preferred; other video is converted.
#   prepare_media(context:, media:, checkpoint:)
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)
#   fetch_metrics(context:, published_posts:)  Video object counts (02-2, Metrics), up to 20 videos per query.
#   (private)
#   origin(context, default)
#   base(host)
#   token(context, **form)
#   photo_variant(media)
#   publish_photos(context, target, media_handles, idempotency_key, checkpoint)  Photos are fetched by TikTok
#                             from signed URLs on the media address, so the owner must have verified that
#                             address with TikTok (11-10).
#   creator_choices(context, credentials)  The privacy level and comment setting this creator allows right now.
#   initialize_post(context, credentials, target, media)  Creator info first: the chosen privacy and comment
#                             setting must be allowed for this creator right now (02-2, Creator info).
#   upload(context, media, state)  Sends the remaining chunks with Content-Range; a 403 means the upload URL
#                             expired, so the next attempt starts a new upload.
#   read_range(media, offset, length)
#   call(http, credentials, verb, path, json:)
#   request(http, api, token, verb, path, json:, form:)  TikTok answers { "data": ..., "error": { "code": "ok" |
#                             ..., "message": ...
#   error_for(status, code, message)
