# frozen_string_literal: true

require "base64"
require "digest"
require "openssl"
require "json"
require "puma"

# A minimal Bluesky PDS for addon tests (design specifications/02-5): the
# XRPC methods the addon uses, served over loopback HTTP. Tests script
# expired tokens, rejected refreshes and lost responses.
class FakePds
  DID = "did:plc:testaccount"
  HANDLE = "tester.bsky.social"
  PASSWORD = "abcd-efgh-ijkl-mnop"

  attr_reader :records, :calls, :blobs, :videos, :pars, :token_requests
  attr_accessor :expire_access, :reject_refresh, :drop_next_create, :rate_limit_next, :video_polls, :video_limit_reached

  def initialize
    @records = []
    @blobs = []
    @videos = []
    @pars = []
    @token_requests = []
    @codes = {}
    @dpop_nonce = "nonce-1"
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
    oauth = oauth_call(env, request)
    return oauth if oauth

    method = request.path.delete_prefix("/xrpc/")
    raw = request.post? ? request.body.read : ""
    body = env["CONTENT_TYPE"].to_s.include?("json") ? (JSON.parse(raw.presence || "{}") rescue {}) : {}
    header = env["HTTP_AUTHORIZATION"].to_s
    auth = header.delete_prefix("Bearer ").delete_prefix("DPoP ")
    # DPoP-bound tokens need a valid proof with the current nonce (11-9).
    if header.start_with?("DPoP ")
      problem = dpop_problem(env, request, token: auth)
      if problem
        return [401, { "content-type" => "application/json", "dpop-nonce" => @dpop_nonce,
                       "www-authenticate" => %(DPoP error="use_dpop_nonce") }, [JSON.generate("error" => problem)]]
      end
    end
    # OAuth tokens are DPoP-bound: never accepted as plain bearer tokens.
    return error(401, "InvalidToken", "DPoP-bound token sent as Bearer") if header.start_with?("Bearer oat-")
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

  # Approves the pending sign-in as the account would: returns the code
  # the authorization server sends to the callback.
  def approve(request_uri)
    par = @pars.find { |entry| entry["request_uri"] == request_uri } or raise "unknown request_uri"
    code = "code-#{SecureRandom.hex(4)}"
    @codes[code] = par
    code
  end

  private

  # The authorization server, the PLC directory and well-known documents (11-9).
  def oauth_call(env, request)
    case request.path
    when "/.well-known/oauth-protected-resource" then json("authorization_servers" => [origin])
    when "/.well-known/oauth-authorization-server"
      json("issuer" => origin, "pushed_authorization_request_endpoint" => "#{origin}/oauth/par",
           "authorization_endpoint" => "#{origin}/oauth/authorize", "token_endpoint" => "#{origin}/oauth/token",
           "dpop_signing_alg_values_supported" => ["ES256"])
    when "/#{DID}" then json("id" => DID, "service" => [{ "id" => "#atproto_pds", "type" => "AtprotoPersonalDataServer", "serviceEndpoint" => origin }])
    when "/xrpc/com.atproto.identity.resolveHandle"
      handle = Rack::Utils.parse_query(env["QUERY_STRING"])["handle"]
      handle == HANDLE ? json("did" => DID) : error(400, "InvalidRequest", "Unable to resolve handle")
    when "/oauth/par"
      form = Rack::Utils.parse_query(request.body.read)
      return nonce_needed if dpop_problem(env, request)

      entry = form.merge("request_uri" => "urn:ietf:params:oauth:request_uri:#{SecureRandom.hex(6)}")
      @pars << entry
      [201, { "content-type" => "application/json", "dpop-nonce" => @dpop_nonce },
       [JSON.generate("request_uri" => entry["request_uri"], "expires_in" => 60)]]
    when "/oauth/token"
      form = Rack::Utils.parse_query(request.body.read)
      return nonce_needed if dpop_problem(env, request)

      @token_requests << form
      token_response(form)
    end
  end

  def token_response(form)
    case form["grant_type"]
    when "authorization_code"
      par = @codes.delete(form["code"])
      ok = par && par["redirect_uri"] == form["redirect_uri"] &&
           par["code_challenge"] == Base64.urlsafe_encode64(Digest::SHA256.digest(form["code_verifier"].to_s), padding: false)
      return json({ "error" => "invalid_grant" }, 400) unless ok
    when "refresh_token"
      return json({ "error" => "invalid_grant" }, 400) if reject_refresh || form["refresh_token"] != @refresh
    else return json({ "error" => "unsupported_grant_type" }, 400)
    end
    @generation += 1
    @expire_access = false
    @access = "oat-#{@generation}"
    @refresh = "ort-#{@generation}"
    json("access_token" => @access, "refresh_token" => @refresh, "token_type" => "DPoP", "expires_in" => 3600,
         "scope" => "atproto transition:generic", "sub" => DID)
  end

  def nonce_needed
    [400, { "content-type" => "application/json", "dpop-nonce" => @dpop_nonce }, [JSON.generate("error" => "use_dpop_nonce")]]
  end

  # Why a DPoP proof is unacceptable, or nil: signature, method, URL, nonce,
  # token hash, and the same key for the whole sign-in.
  def dpop_problem(env, request, token: nil)
    head, claims_part, signature = env["HTTP_DPOP"].to_s.split(".")
    return "missing proof" unless signature

    header = JSON.parse(Base64.urlsafe_decode64(head))
    claims = JSON.parse(Base64.urlsafe_decode64(claims_part))
    jwk = header["jwk"]
    group = OpenSSL::PKey::EC::Group.new("prime256v1")
    point = OpenSSL::PKey::EC::Point.new(group, OpenSSL::BN.new("\x04".b + Base64.urlsafe_decode64(jwk["x"]) + Base64.urlsafe_decode64(jwk["y"]), 2))
    key = OpenSSL::PKey::EC.new(OpenSSL::ASN1::Sequence([
      OpenSSL::ASN1::Sequence([OpenSSL::ASN1::ObjectId("id-ecPublicKey"), OpenSSL::ASN1::ObjectId("prime256v1")]),
      OpenSSL::ASN1::BitString(point.to_octet_string(:uncompressed))
    ]).to_der)
    raw = Base64.urlsafe_decode64(signature)
    der = OpenSSL::ASN1::Sequence([OpenSSL::ASN1::Integer(OpenSSL::BN.new(raw[0, 32], 2)),
                                   OpenSSL::ASN1::Integer(OpenSSL::BN.new(raw[32, 32], 2))]).to_der
    return "bad signature" unless key.verify(OpenSSL::Digest.new("SHA256"), der, "#{head}.#{claims_part}")
    return "wrong method or URL" unless claims["htm"] == request.request_method && claims["htu"] == "#{origin}#{request.path}"
    return "nonce" unless claims["nonce"] == @dpop_nonce
    return "wrong token hash" if token && claims["ath"] != Base64.urlsafe_encode64(Digest::SHA256.digest(token), padding: false)

    @dpop_key ||= jwk
    "different key" unless @dpop_key == jwk
  rescue ArgumentError, JSON::ParserError, OpenSSL::PKey::PKeyError
    "unreadable proof"
  end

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
    if (drop = drop_next_create)
      self.drop_next_create = false
      # :gateway — created, then a proxy answers 502; true — the connection is cut.
      return drop == :gateway ? json({ "error" => "InternalServerError" }, 502) : [200, { "content-length" => "500" }, Cut.new]
    end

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
#   records, calls, blobs, videos, pars, token_requests (readers)
#   expire_access, reject_refresh, drop_next_create, rate_limit_next, video_polls, video_limit_reached
#      (accessors)
#   initialize
#   origin
#   stop
#   token(kind, generation = @generation)
#   call(env)
#   approve(request_uri)      Approves the pending sign-in as the account would: returns the code the
#                             authorization server sends to the callback.
#   (private)
#   oauth_call(env, request)  The authorization server, the PLC directory and well-known documents (11-9).
#   token_response(form)
#   nonce_needed
#   dpop_problem(env, request, token: nil)  Why a DPoP proof is unacceptable, or nil: signature, method, URL,
#                             nonce, token hash, and the same key for the whole sign-in.
#   new_session
#   authed(auth)
#   create(body)
#   json(data, status = 200)
#   error(status, code, message)
#
# FakePds::Cut
#   each
