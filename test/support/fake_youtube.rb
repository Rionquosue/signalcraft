# frozen_string_literal: true

require "json"
require "puma"

# A minimal YouTube Data API for addon tests (design specifications/02-3):
# Google token exchange, channels, resumable uploads (308 with Range, status
# queries with bytes */size) and the uploads playlist.
class FakeYoutube
  CHANNEL_ID = "UC_test_channel"

  attr_reader :sessions, :videos, :calls
  attr_accessor :cut_after_chunks, :quota_exceeded, :drop_final_response

  def initialize
    @sessions = {}
    @videos = []
    @calls = []
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path, env["HTTP_CONTENT_RANGE"]]
    if request.path == "/token"
      return json({ "error" => "invalid_grant" }, 400) unless %w[good-code yt-refresh].include?(request.POST["code"] || request.POST["refresh_token"])

      return json("access_token" => "yt-access", "refresh_token" => "yt-refresh", "expires_in" => 3599,
                  "scope" => "https://www.googleapis.com/auth/youtube.upload")
    end
    return json({ "error" => { "code" => 401, "message" => "Invalid Credentials" } }, 401) unless env["HTTP_AUTHORIZATION"] == "Bearer yt-access"

    case [request.request_method, request.path]
    in ["GET", "/youtube/v3/channels"]
      json("items" => [{ "id" => CHANNEL_ID, "snippet" => { "title" => "Studio Channel", "customUrl" => "@studio" },
                         "contentDetails" => { "relatedPlaylists" => { "uploads" => "UU_test" } } }])
    in ["GET", "/v2/reports"]
      ids = request.GET["filters"].to_s.delete_prefix("video==").split(",")
      json("rows" => ids.map { |id| [id, 1500, 40, 6, 31.5, 12.5] })
    in ["GET", "/youtube/v3/playlistItems"]
      json("items" => @videos.reverse.map do |v|
        { "snippet" => { "title" => v[:metadata].dig("snippet", "title"), "publishedAt" => v[:at],
                         "resourceId" => { "videoId" => v[:id] } } }
      end)
    in ["POST", "/upload/youtube/v3/videos"]
      return json({ "error" => { "code" => 403, "errors" => [{ "reason" => "quotaExceeded" }] } }, 403) if quota_exceeded

      id = "s#{@sessions.size + 1}"
      @sessions[id] = { metadata: JSON.parse(request.body.read), size: env["HTTP_X_UPLOAD_CONTENT_LENGTH"].to_i, bytes: +"".b, chunks: 0 }
      [200, { "location" => "#{origin}/session/#{id}" }, []]
    in ["PUT", %r{\A/session/(\w+)\z}]
      put(@sessions.fetch(Regexp.last_match(1)), env, request.body.read.b)
    else json({ "error" => { "code" => 404 } }, 404)
    end
  end

  private

  def put(session, env, bytes)
    range = env["HTTP_CONTENT_RANGE"].to_s
    if range.start_with?("bytes */")
      return session[:done] ? json(session[:done]) : resume_incomplete(session)
    end

    first = range[/bytes (\d+)-/, 1].to_i
    session[:bytes] = session[:bytes].byteslice(0, first) + bytes
    session[:chunks] += 1
    if cut_after_chunks && session[:chunks] > cut_after_chunks
      self.cut_after_chunks = nil
      return [308, { "content-length" => "100" }, Cut.new]
    end
    return resume_incomplete(session) if session[:bytes].bytesize < session[:size]

    video = { id: "vid#{@videos.size + 1}", metadata: session[:metadata], bytes: session[:bytes], at: Time.now.utc.iso8601 }
    @videos << video
    session[:done] = { "id" => video[:id], "kind" => "youtube#video" }
    return [200, { "content-length" => "100" }, Cut.new] if drop_final_response && !(self.drop_final_response = false)

    json(session[:done])
  end

  def resume_incomplete(session)
    headers = session[:bytes].empty? ? {} : { "range" => "bytes=0-#{session[:bytes].bytesize - 1}" }
    [308, headers, []]
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]

  class Cut
    def each = raise(IOError, "connection lost by test")
  end
end

#
# ============================================================================
# GLOSSARY: FakeYoutube
# ============================================================================
#
# FakeYoutube (this file)
#   CHANNEL_ID
#   sessions, videos, calls (readers)
#   cut_after_chunks, quota_exceeded, drop_final_response (accessors)
#   initialize
#   origin
#   stop
#   call(env)
#   (private)
#   put(session, env, bytes)
#   resume_incomplete(session)
#   json(data, code = 200)
#
# FakeYoutube::Cut
#   each
