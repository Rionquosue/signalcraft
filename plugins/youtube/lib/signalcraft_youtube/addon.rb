# frozen_string_literal: true

require "json"
require "time"

module SignalcraftYoutube
  # The YouTube social addon (design specifications/02-3; contract in 04).
  #
  # The post text becomes the description and the title comes from the
  # `title` setting or the text's first line. Publish starts a resumable
  # upload session (the metadata travels with it), saves the session URI,
  # and sends the video in 256 KiB-aligned chunks, saving the confirmed
  # offset after each; an interrupted upload asks YouTube for its offset and
  # resumes. The video ID arrives when the upload completes, so the target
  # is published then.
  class Addon
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    AUTH = "https://accounts.google.com"
    TOKEN = "https://oauth2.googleapis.com"
    API = "https://www.googleapis.com"
    SCOPES = %w[https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/youtube.readonly
                https://www.googleapis.com/auth/yt-analytics.readonly].join(" ")
    QUANTUM = 256 * 1024
    CHUNK_BYTES = 32 * QUANTUM # 8 MiB
    TITLE_LIMIT = 100
    DESCRIPTION_LIMIT = 5000

    class << self
      attr_writer :chunk_bytes

      def chunk_bytes = @chunk_bytes || CHUNK_BYTES
    end

    # --- Connecting ----------------------------------------------------------------

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(client_id: context.client_credentials["client_id"], redirect_uri: callback_url,
                                  response_type: "code", scope: SCOPES, state: state, access_type: "offline",
                                  prompt: "consent", code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{origin(context, AUTH)}/o/oauth2/v2/auth?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      token(context, { grant_type: "authorization_code", code: callback_payload["code"].to_s, redirect_uri: callback_url,
                       code_verifier: pkce_verifier })
    end

    # Google keeps the refresh token; a new one is sent only sometimes.
    def refresh_credentials(context:)
      token(context, { grant_type: "refresh_token", refresh_token: context.credentials["refresh_token"] },
            keep_refresh: context.credentials["refresh_token"])
    end

    def account_identity(context:, credentials:)
      channel = request(context.http, credentials, :get, "#{credentials['api']}/youtube/v3/channels?part=snippet&mine=true")
                .fetch("items", []).first or raise SP::ValidationError, "This Google account has no YouTube channel."
      snippet = channel.fetch("snippet", {})
      SP::AccountIdentity.new(provider_account_id: channel.fetch("id"), display_name: snippet["title"],
                              handle: snippet["customUrl"], profile_url: "https://www.youtube.com/channel/#{channel['id']}",
                              account_type: "channel")
    end

    # --- Publishing ----------------------------------------------------------------

    def validate(context:, target:)
      raise SP::ValidationError, "YouTube posts need a video." if target.media.empty?
      raise SP::ValidationError, "YouTube posts take one video." if target.media.size > 1
      raise SP::ValidationError, "YouTube descriptions can be at most #{DESCRIPTION_LIMIT} characters." if target.text.to_s.length > DESCRIPTION_LIMIT

      true
    end

    def media_variant(context:, media:)
      raise SP::ValidationError, "YouTube takes videos only." unless media.media_kind == "video"

      nil
    end

    def prepare_media(context:, media:, checkpoint:)
      SP::MediaResult.ready({ "asset_id" => media.asset_id })
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      credentials = context.credentials
      media = context.media_input(media_handles.first["handle"]["asset_id"])
      title = title_for(context, target)
      state = checkpoint || {}
      unless state["session"]
        state = { "session" => start_session(context, credentials, target, media, title), "title" => title }
        context.checkpoints.save!(state)
      end
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: { "title" => title })
      video = upload(context, credentials, media, state, receipt)
      published(video, receipt)
    end

    # The channel's recent uploads, matched by title (02-3, Errors).
    def reconcile(context:, receipt:)
      title = receipt.checkpoint && receipt.checkpoint["title"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless title

      credentials = context.credentials
      api = credentials["api"]
      uploads = request(context.http, credentials, :get, "#{api}/youtube/v3/channels?part=contentDetails&mine=true")
                .dig("items", 0, "contentDetails", "relatedPlaylists", "uploads")
      items = request(context.http, credentials, :get,
                      "#{api}/youtube/v3/playlistItems?part=snippet&maxResults=10&playlistId=#{uploads}").fetch("items", [])
      started = Time.parse(receipt.submission_started_at.to_s) - 300
      found = items.find do |item|
        snippet = item["snippet"] || {}
        snippet["title"] == title && (Time.parse(snippet["publishedAt"].to_s) rescue started) >= started
      end
      return published({ "id" => found.dig("snippet", "resourceId", "videoId") }, receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    # --- Metrics (09) -----------------------------------------------------------------

    # Analytics per video (02-3, Metrics); total watch time is minutes x 60.
    ANALYTICS = "https://youtubeanalytics.googleapis.com"

    def fetch_metrics(context:, published_posts:)
      credentials = context.credentials
      analytics = credentials["api"] == API ? ANALYTICS : credentials["api"]
      first_day = published_posts.filter_map(&:published_at).min || Time.now.utc
      query = URI.encode_www_form(ids: "channel==MINE", startDate: first_day.utc.to_date.iso8601, endDate: Time.now.utc.to_date.iso8601,
                                  metrics: "views,likes,comments,averageViewDuration,estimatedMinutesWatched",
                                  dimensions: "video", filters: "video==#{published_posts.map(&:remote_post_id).join(',')}")
      rows = request(context.http, credentials, :get, "#{analytics}/v2/reports?#{query}").fetch("rows", [])
      posts = rows.to_h do |video, views, likes, comments, average, minutes|
        [video, [SP::MetricValue.new(key: "views", value: views, provider_name: "views"),
                 SP::MetricValue.new(key: "likes", value: likes, provider_name: "likes"),
                 SP::MetricValue.new(key: "replies", value: comments, provider_name: "comments"),
                 SP::MetricValue.new(key: "avg_watch_seconds", value: average, provider_name: "averageViewDuration"),
                 SP::MetricValue.new(key: "total_watch_seconds", value: minutes.to_f * 60, provider_name: "estimatedMinutesWatched")]]
      end
      SP::MetricsResult.new(posts: posts, unavailable: {}, cost_micros: 0)
    end

    private

    def origin(context, default)
      host = context.respond_to?(:instance_host) ? context.instance_host : nil
      host.nil? || host == URI(AUTH).host ? default : (host.to_s.match?(%r{\Ahttps?://}) ? host.to_s.chomp("/") : "https://#{host}")
    end

    def token(context, form, keep_refresh: nil)
      client = context.client_credentials
      response = context.http.post("#{origin(context, TOKEN)}/token",
                                   form: form.merge(client_id: client["client_id"], client_secret: client["client_secret"]))
      data = JSON.parse(response.body.to_s.presence || "{}")
      raise SP::ReauthorizationRequired, "Google did not accept the sign-in." unless response.success? && data["access_token"]

      SP::CredentialSet.new(
        credentials: { "access_token" => data["access_token"], "refresh_token" => data["refresh_token"] || keep_refresh,
                       "api" => origin(context, API) },
        expires_at: Time.now.utc + data.fetch("expires_in", 3600).to_i, scopes: data["scope"].to_s.split
      )
    rescue Http::Error, JSON::ParserError
      raise SP::TransientFailure.new("Google could not be reached.", delivery_state: "not_submitted")
    end

    def title_for(context, target)
      title = context.settings["title"].presence || target.text.to_s.lines.first.to_s.strip.presence || "Untitled"
      title.gsub(/[<>]/, "")[0, TITLE_LIMIT]
    end

    def start_session(context, credentials, target, media, title)
      body = { snippet: { title: title, description: target.text.to_s.gsub(/[<>]/, ""), categoryId: "22" },
               status: { privacyStatus: context.settings["privacy_status"].presence || "public",
                         selfDeclaredMadeForKids: false } }
      response = raw(context.http, credentials, :post,
                     "#{credentials['api']}/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status",
                     json: body, headers: { "X-Upload-Content-Type" => media.content_type,
                                            "X-Upload-Content-Length" => media.byte_size.to_s })
      raise error_for(response) unless response.success? && response.headers["location"]

      response.headers["location"]
    end

    # Sends the rest of the file from YouTube's confirmed offset.
    def upload(context, credentials, media, state, receipt)
      size = media.byte_size
      # Always ask: YouTube may hold more than the last saved offset.
      offset = confirmed_offset(context, credentials, state["session"], size)
      return offset if offset.is_a?(Hash) # already complete

      state["offset"] = offset

      loop do
        length = [self.class.chunk_bytes, size - offset].min
        bytes = read_range(media, offset, length)
        response = raw(context.http, credentials, :put, state["session"], body: bytes,
                                                                          headers: { "Content-Type" => media.content_type, "Content-Range" => "bytes #{offset}-#{offset + length - 1}/#{size}" },
                                                                          sent: offset + length >= size, receipt: receipt)
        return JSON.parse(response.body) if response.status == 200 || response.status == 201
        raise error_for(response) unless response.status == 308

        offset = next_offset(response)
        state["offset"] = offset
        context.checkpoints.save!(state)
      end
    end

    # Asks the session how many bytes YouTube has (Content-Range: bytes */size).
    def confirmed_offset(context, credentials, session, size)
      response = raw(context.http, credentials, :put, session, body: "", headers: { "Content-Range" => "bytes */#{size}" })
      return JSON.parse(response.body) if response.status == 200 || response.status == 201
      raise SP::TransientFailure.new("The YouTube upload session ended; a new one will start.", delivery_state: "not_submitted") if response.status == 404 || response.status == 410
      raise error_for(response) unless response.status == 308

      next_offset(response)
    end

    def next_offset(response)
      range = response.headers["range"].to_s[/bytes=0-(\d+)/, 1]
      range ? range.to_i + 1 : 0
    end

    def read_range(media, offset, length)
      buffer = +"".b
      media.open(offset: offset).each do |bytes|
        buffer << bytes
        break if buffer.bytesize >= length
      end
      buffer.byteslice(0, length)
    end

    def published(video, receipt, as: SP::PublishResult)
      id = video.fetch("id")
      as.new(status: "published", remote_post_id: id, remote_url: "https://www.youtube.com/watch?v=#{id}",
             published_at: Time.now.utc, receipt: receipt)
    end

    def request(http, credentials, verb, url)
      response = raw(http, credentials, verb, url)
      raise error_for(response) unless response.success?

      JSON.parse(response.body.to_s.presence || "{}")
    end

    def raw(http, credentials, verb, url, json: nil, body: nil, headers: {}, sent: false, receipt: nil)
      options = { headers: headers.merge("Authorization" => "Bearer #{credentials['access_token']}") }
      options[:json] = json if json
      options[:body] = body if body
      http.public_send(verb, url, **options)
    rescue Http::ConnectionFailed
      raise SP::TransientFailure.new("YouTube could not be reached.", delivery_state: "not_submitted")
    rescue Http::Error
      # A lost answer to the final chunk may mean the video exists.
      raise SP::UnknownOutcome.new("The connection to YouTube was lost.", receipt: receipt) if sent

      raise SP::TransientFailure.new("The connection to YouTube was lost.", delivery_state: "not_submitted")
    end

    def error_for(response)
      data = JSON.parse(response.body.to_s.presence || "{}") rescue {}
      reason = data.dig("error", "errors", 0, "reason").to_s
      message = data.dig("error", "message").to_s[0, 300]
      case [response.status, reason]
      in [401, _] then SP::AuthenticationExpired.new("The YouTube sign-in expired", delivery_state: "not_submitted")
      in [403, "quotaExceeded"]
        SP::RateLimited.new("The server's daily YouTube upload allowance is used up.", scope: "provider_app",
                                                                                     retry_at: next_quota_reset, delivery_state: "not_submitted")
      in [403, "uploadLimitExceeded"]
        SP::RateLimited.new("This channel reached YouTube's upload limit.", scope: "account",
                                                                          retry_at: next_quota_reset, delivery_state: "not_submitted")
      in [403, "forbidden" | "insufficientPermissions"] then SP::ReauthorizationRequired.new("YouTube withdrew a permission")
      in [500.., _] then SP::TransientFailure.new("YouTube had a temporary problem", delivery_state: "not_submitted")
      else SP::ValidationError.new(message.presence || "YouTube rejected the video", provider_code: reason.presence)
      end
    end

    # Quotas reset at midnight Pacific time (daylight saving included).
    def next_quota_reset
      Time.now.in_time_zone("America/Los_Angeles").tomorrow.beginning_of_day.utc
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftYoutube::Addon
# ============================================================================
#
# SignalcraftYoutube::Addon (this file)
#   SP
#   AUTH
#   TOKEN
#   API
#   SCOPES
#   QUANTUM
#   CHUNK_BYTES
#   TITLE_LIMIT
#   DESCRIPTION_LIMIT
#   chunk_bytes (writers)
#   self.chunk_bytes
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   refresh_credentials(context:)  Google keeps the refresh token; a new one is sent only sometimes.
#   account_identity(context:, credentials:)
#   validate(context:, target:)
#   media_variant(context:, media:)
#   prepare_media(context:, media:, checkpoint:)
#   publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
#   reconcile(context:, receipt:)  The channel's recent uploads, matched by title (02-3, Errors).
#   ANALYTICS                 Analytics per video (02-3, Metrics); total watch time is minutes x 60.
#   fetch_metrics(context:, published_posts:)
#   (private)
#   origin(context, default)
#   token(context, form, keep_refresh: nil)
#   title_for(context, target)
#   start_session(context, credentials, target, media, title)
#   upload(context, credentials, media, state, receipt)  Sends the rest of the file from YouTube's confirmed
#                             offset.
#   confirmed_offset(context, credentials, session, size)  Asks the session how many bytes YouTube has
#                             (Content-Range: bytes */size).
#   next_offset(response)
#   read_range(media, offset, length)
#   published(video, receipt, as: SP::PublishResult)
#   request(http, credentials, verb, url)
#   raw(http, credentials, verb, url, json:, body:, headers:, sent:, receipt:)
#   error_for(response)
#   next_quota_reset          Quotas reset at midnight Pacific time (daylight saving included).
