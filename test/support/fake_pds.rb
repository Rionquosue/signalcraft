# frozen_string_literal: true

require "base64"
require "json"
require "puma"

# A minimal Bluesky PDS for addon tests (design specifications/02-5): the
# XRPC methods the addon uses, served over loopback HTTP. Tests script
# expired tokens, rejected refreshes and lost responses.
class FakePds
  DID = "did:plc:testaccount"
  HANDLE = "tester.bsky.social"
  PASSWORD = "abcd-efgh-ijkl-mnop"

  attr_reader :records, :calls, :blobs, :videos
  attr_accessor :expire_access, :reject_refresh, :drop_next_create, :rate_limit_next, :video_polls, :video_limit_reached

  def initialize
    @records = []
    @blobs = []
    @videos = []
    @video_polls = 1
    @calls = []
    @generation = 0
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def token(kind, generation = @generation)
    payload = Base64.urlsafe_encode64(JSON.generate("sub" => DID, "scope" => kind, "gen" => generation,
                                                    "exp" => (Time.now + 7200).to_i), padding: false)
    "header.#{payload}.sig"
  end

  def call(env)
    request = Rack::Request.new(env)
    method = request.path.delete_prefix("/xrpc/")
    raw = request.post? ? request.body.read : ""
    body = env["CONTENT_TYPE"].to_s.include?("json") ? (JSON.parse(raw.presence || "{}") rescue {}) : {}
    auth = env["HTTP_AUTHORIZATION"].to_s.delete_prefix("Bearer ")
    @calls << [method, auth]

    case method
    when "com.atproto.server.createSession"
      return error(401, "AuthenticationRequired", "Invalid identifier or password") unless
        [DID, HANDLE].include?(body["identifier"]) && body["password"] == PASSWORD

      new_session
    when "com.atproto.server.refreshSession"
      return error(400, "ExpiredToken", "Token has been revoked") if reject_refresh || auth != @refresh

      new_session
    when "com.atproto.server.deleteSession" then json({})
    when "app.bsky.actor.getProfile" then authed(auth) { json("did" => DID, "handle" => HANDLE, "displayName" => "Tester") }
    when "com.atproto.repo.createRecord" then authed(auth) { create(body) }
    when "com.atproto.repo.uploadBlob"
      authed(auth) do
        @blobs << { bytes: raw.b, content_type: env["CONTENT_TYPE"] }
        json("blob" => { "$type" => "blob", "ref" => { "$link" => "bafk#{@blobs.size}" },
                         "mimeType" => env["CONTENT_TYPE"], "size" => raw.bytesize })
      end
    when "app.bsky.feed.getPosts"
      uris = Rack::Utils.parse_query(env["QUERY_STRING"])["uris"]
      wanted = Array(uris)
      authed(auth) do
        json("posts" => @records.select { |rec| wanted.include?(rec[:uri]) }.map do |rec|
          { "uri" => rec[:uri], "likeCount" => 7, "replyCount" => 2, "repostCount" => 1, "quoteCount" => 0 }
        end)
      end
    when "com.atproto.server.getServiceAuth"
      query = Rack::Utils.parse_query(env["QUERY_STRING"])
      authed(auth) { json("token" => "svc-#{query['lxm']}-#{query['aud']}") }
    # The video service (app.bsky.video.*), served here too for tests (11-9).
    when "app.bsky.video.getUploadLimits"
      return error(401, "AuthenticationRequired", "service token needed") unless auth.start_with?("svc-app.bsky.video.getUploadLimits")

      json(video_limit_reached ? { "canUpload" => false, "message" => "Daily video limit reached" } : { "canUpload" => true })
    when "app.bsky.video.uploadVideo"
      return error(401, "AuthenticationRequired", "service token needed") unless auth.start_with?("svc-com.atproto.repo.uploadBlob")

      @videos << { bytes: raw.b, content_type: env["CONTENT_TYPE"], query: Rack::Utils.parse_query(env["QUERY_STRING"]) }
      json("jobStatus" => { "jobId" => "job-#{@videos.size}", "state" => "JOB_STATE_CREATED" })
    when "app.bsky.video.getJobStatus"
      done = (self.video_polls -= 1).negative?
      json("jobStatus" => done ? { "jobId" => "job-1", "state" => "JOB_STATE_COMPLETED",
                                   "blob" => { "$type" => "blob", "ref" => { "$link" => "bafkvideo" }, "mimeType" => "video/mp4", "size" => @videos.last[:bytes].bytesize } } :
                                 { "jobId" => "job-1", "state" => "JOB_STATE_ENCODING", "progress" => 50 })
    when "com.atproto.repo.listRecords"
      authed(auth) { json("records" => @records.reverse.map { |r| { "uri" => r[:uri], "value" => r[:value] } }) }
    else error(404, "MethodNotImplemented", method)
    end
  end

  private

  def new_session
    @generation += 1
    @expire_access = false
    @access = token("access")
    @refresh = token("refresh")
    json("did" => DID, "handle" => HANDLE, "accessJwt" => @access, "refreshJwt" => @refresh,
         "didDoc" => { "service" => [{ "id" => "#atproto_pds", "serviceEndpoint" => origin }] })
  end

  def authed(auth)
    return error(400, "ExpiredToken", "Token has expired") if expire_access || auth != @access

    yield
  end

  def create(body)
    if rate_limit_next
      self.rate_limit_next = false
      return [429, { "content-type" => "application/json", "ratelimit-reset" => (Time.now + 600).to_i.to_s },
              [JSON.generate("error" => "RateLimitExceeded")]]
    end
    uri = "at://#{DID}/app.bsky.feed.post/#{SecureRandom.alphanumeric(13).downcase}"
    @records << { uri: uri, value: body["record"] }
    return [200, { "content-length" => "500" }, Cut.new] if drop_next_create && !(self.drop_next_create = false)

    json("uri" => uri, "cid" => "bafy")
  end

  def json(data, status = 200) = [status, { "content-type" => "application/json" }, [JSON.generate(data)]]

  def error(status, code, message) = json({ "error" => code, "message" => message }, status)

  # The record is created, but the response never arrives.
  class Cut
    def each = raise(IOError, "connection lost by test")
  end
end

#
# ============================================================================
# GLOSSARY: FakePds
# ============================================================================
#
# FakePds (this file)
#   DID
#   HANDLE
#   PASSWORD
#   records, calls, blobs, videos (readers)
#   expire_access, reject_refresh, drop_next_create, rate_limit_next, video_polls, video_limit_reached
#      (accessors)
#   initialize
#   origin
#   stop
#   token(kind, generation = @generation)
#   call(env)
#   (private)
#   new_session
#   authed(auth)
#   create(body)
#   json(data, status = 200)
#   error(status, code, message)
#
# FakePds::Cut
#   each
