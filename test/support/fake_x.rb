# frozen_string_literal: true

require "json"
require "puma"

# A minimal X API v2 for addon tests (design specifications/02-4): OAuth 2
# token exchange and refresh, users/me, simple and chunked media upload,
# alt text, posts and the user's recent posts.
class FakeX
  USER_ID = "1600000000000000001"

  attr_reader :posts, :media, :calls, :token_requests
  attr_accessor :drop_next_post, :processing_polls

  def initialize
    @posts = []
    @media = {}
    @calls = []
    @token_requests = []
    @processing_polls = 1
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path]
    json_body = env["CONTENT_TYPE"].to_s.include?("json") ? (JSON.parse(request.body.read) rescue {}) : {}
    return token(request.POST, env) if request.path == "/2/oauth2/token"
    return json({ "title" => "Unauthorized" }, 401) unless env["HTTP_AUTHORIZATION"].to_s.start_with?("Bearer access-")

    case [request.request_method, request.path]
    in ["GET", "/2/users/me"] then json("data" => { "id" => USER_ID, "name" => "Poster", "username" => "poster" })
    in ["POST", "/2/media/upload"]
      id = new_media(type: "image", bytes: request.POST["media"][:tempfile].read.b)
      json("data" => { "id" => id })
    in ["POST", "/2/media/upload/initialize"]
      json("data" => { "id" => new_media(type: "video", total: json_body["total_bytes"], segments: {}) })
    in ["POST", %r{\A/2/media/upload/(\d+)/append\z}]
      @media.fetch(Regexp.last_match(1))[:segments][request.POST["segment_index"].to_i] = request.POST["media"][:tempfile].read.b
      json({})
    in ["POST", %r{\A/2/media/upload/(\d+)/finalize\z}]
      item = @media.fetch(Regexp.last_match(1))
      item[:bytes] = item[:segments].sort.map(&:last).join
      json("data" => { "id" => Regexp.last_match(1), "processing_info" => { "state" => "pending", "check_after_secs" => 1 } })
    in ["GET", "/2/media/upload"]
      done = (@processing_polls -= 1).negative?
      json("data" => { "processing_info" => { "state" => done ? "succeeded" : "in_progress", "check_after_secs" => 1 } })
    in ["POST", "/2/media/metadata"]
      @media.fetch(json_body["id"])[:alt] = json_body.dig("metadata", "alt_text", "text")
      json({})
    in ["POST", "/2/tweets"]
      id = (1_800_000_000_000_000_000 + @posts.size).to_s
      @posts << { "id" => id, "text" => json_body["text"], "media_ids" => json_body.dig("media", "media_ids") }
      if (drop = drop_next_post)
        self.drop_next_post = false
        # :gateway — created, then a proxy answers 502; true — the connection is cut.
        return drop == :gateway ? json({ "title" => "Bad Gateway" }, 502) : [200, { "content-length" => "300" }, CutBody.new]
      end

      json({ "data" => { "id" => id, "text" => json_body["text"] } }, 201)
    in ["GET", "/2/tweets"]
      ids = request.GET["ids"].to_s.split(",")
      fields = request.GET["tweet.fields"].to_s
      json("data" => @posts.select { |p| ids.include?(p["id"]) }.map do |p|
        tweet = { "id" => p["id"], "public_metrics" => { "impression_count" => 120, "like_count" => 4, "reply_count" => 1,
                                                       "retweet_count" => 2, "quote_count" => 0, "bookmark_count" => 3 } }
        fields.include?("non_public") ? tweet.merge("non_public_metrics" => { "url_link_clicks" => 9 }) : tweet
      end)
    in ["GET", %r{\A/2/users/\d+/tweets\z}] then json("data" => @posts.reverse.map { |p| p.slice("id", "text") })
    else json({ "title" => "Not Found" }, 404)
    end
  end

  private

  def token(form, env)
    @token_requests << form.merge("authorization" => env["HTTP_AUTHORIZATION"])
    return json({ "error" => "invalid_grant" }, 400) unless form["code"] == "good-code" || form["refresh_token"] == "refresh-1"

    json("access_token" => "access-#{@token_requests.size}", "refresh_token" => "refresh-1", "expires_in" => 7200,
         "scope" => "tweet.read tweet.write users.read media.write offline.access")
  end

  def new_media(**item)
    id = (500 + @media.size).to_s
    @media[id] = item
    id
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]

  class CutBody
    def each = raise(IOError, "connection lost by test")
  end
end

#
# ============================================================================
# GLOSSARY: FakeX
# ============================================================================
#
# FakeX (this file)
#   USER_ID
#   posts, media, calls, token_requests (readers)
#   drop_next_post, processing_polls (accessors)
#   initialize
#   origin
#   stop
#   call(env)
#   (private)
#   token(form, env)
#   new_media(**item)
#   json(data, code = 200)
#
# FakeX::CutBody
#   each
