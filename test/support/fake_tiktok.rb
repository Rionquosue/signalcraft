# frozen_string_literal: true

require "json"
require "puma"

# A minimal TikTok Content Posting API for addon tests (design
# specifications/02-2): token exchange, user info, creator info, video init,
# chunked PUT uploads with Content-Range, and publish status.
class FakeTiktok
  OPEN_ID = "open-id-123"

  attr_reader :photo_inits, :inits, :chunks, :calls, :token_forms
  attr_accessor :privacy_options, :comment_disabled, :expire_next_upload, :status_polls

  def initialize
    @inits = []
    @photo_inits = []
    @chunks = []
    @calls = []
    @privacy_options = %w[PUBLIC_TO_EVERYONE SELF_ONLY]
    @status_polls = 1
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def uploaded = @chunks.sort_by { |c| c[:first] }.map { |c| c[:bytes] }.join

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path]
    if request.path.start_with?("/upload/")
      if expire_next_upload
        self.expire_next_upload = false
        return [403, {}, ["expired"]]
      end
      first, last = env["HTTP_CONTENT_RANGE"].to_s[/bytes (\d+-\d+)/, 1].split("-").map(&:to_i)
      @chunks << { first: first, last: last, bytes: request.body.read.b }
      return [201, {}, []]
    end
    if request.path == "/v2/oauth/token/"
      (@token_forms ||= []) << request.POST
      return [200, { "content-type" => "application/json" },
              [JSON.generate("access_token" => "tt-access", "refresh_token" => "tt-refresh", "expires_in" => 86_400,
                             "open_id" => OPEN_ID, "scope" => "user.info.basic,video.publish,video.list")]]
    end
    return error("access_token_invalid", 401) unless env["HTTP_AUTHORIZATION"] == "Bearer tt-access"

    body = request.post? ? (JSON.parse(request.body.read.presence || "{}") rescue {}) : {}
    case request.path
    when "/v2/user/info/" then ok("user" => { "open_id" => OPEN_ID, "display_name" => "Dancer", "username" => "dancer" })
    when "/v2/post/publish/creator_info/query/"
      ok("privacy_level_options" => privacy_options, "comment_disabled" => !!comment_disabled, "max_video_post_duration_sec" => 600)
    when "/v2/post/publish/video/init/"
      @inits << body
      @chunks.clear
      ok("publish_id" => "v_pub_#{@inits.size}", "upload_url" => "#{origin}/upload/#{@inits.size}")
    when "/v2/post/publish/content/init/"
      @photo_inits << body
      ok("publish_id" => "p_pub_#{@photo_inits.size}")
    when "/v2/video/query/"
      ok("videos" => Array(body.dig("filters", "video_ids")).map { |id| { "id" => id, "view_count" => 3000, "like_count" => 200, "comment_count" => 12, "share_count" => 8 } })
    when "/v2/post/publish/status/fetch/"
      done = (@status_polls -= 1).negative?
      ok("status" => done ? "PUBLISH_COMPLETE" : "PROCESSING_UPLOAD", "publicaly_available_post_id" => done ? [7_300_000_000_000_000_001] : [])
    else error("not_found", 404)
    end
  end

  private

  def ok(data) = [200, { "content-type" => "application/json" }, [JSON.generate("data" => data, "error" => { "code" => "ok" })]]

  def error(code, status) = [status, { "content-type" => "application/json" }, [JSON.generate("error" => { "code" => code, "message" => code })]]
end

#
# ============================================================================
# GLOSSARY: FakeTiktok
# ============================================================================
#
# FakeTiktok (this file)
#   OPEN_ID
#   photo_inits, inits, chunks, calls (readers)
#   privacy_options, comment_disabled, expire_next_upload, status_polls (accessors)
#   initialize
#   origin
#   stop
#   uploaded
#   call(env)
#   (private)
#   ok(data)
#   error(code, status)
