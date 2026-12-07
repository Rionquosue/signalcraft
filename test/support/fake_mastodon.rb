# frozen_string_literal: true

require "json"
require "puma"

# A minimal Mastodon server for addon tests (design specifications/02-6):
# app registration, OAuth with PKCE, verify_credentials, instance limits,
# statuses with Idempotency-Key, and account statuses for reconciliation.
class FakeMastodon
  ACCOUNT_ID = "109000000000000001"

  attr_reader :apps, :statuses, :calls, :token_requests, :media
  attr_accessor :max_characters, :drop_next_status, :revoked, :image_size_limit
  # Uploads larger than this are processed asynchronously (202).
  ASYNC_BYTES = 5000

  def initialize
    @apps = []
    @statuses = []
    @calls = []
    @token_requests = []
    @by_key = {}
    @max_characters = 500
    @media = {}
    @image_size_limit = 16 * 1024 * 1024
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path]
    body = env["CONTENT_TYPE"].to_s.include?("json") ? (JSON.parse(request.body.read) rescue {}) : request.POST
    authed = env["HTTP_AUTHORIZATION"] == "Bearer token-abc" && !revoked

    case [request.request_method, request.path]
    in ["POST", "/api/v1/apps"]
      @apps << body
      json("client_id" => "client-#{@apps.size}", "client_secret" => "secret-#{@apps.size}")
    in ["POST", "/oauth/token"]
      @token_requests << body
      return json({ "error" => "invalid_grant" }, 400) unless body["code"] == "good-code"

      json("access_token" => "token-abc", "scope" => "read:statuses write:statuses", "token_type" => "Bearer")
    in ["GET", "/api/v1/accounts/verify_credentials"]
      return json({ "error" => "The access token is invalid" }, 401) unless authed

      json("id" => ACCOUNT_ID, "username" => "writer", "display_name" => "Writer", "url" => "#{origin}/@writer")
    in ["GET", "/api/v2/instance"]
      json("configuration" => { "statuses" => { "max_characters" => max_characters, "max_media_attachments" => 4 },
                               "media_attachments" => { "image_size_limit" => image_size_limit,
                                                         "video_size_limit" => 99 * 1024 * 1024,
                                                         "supported_mime_types" => %w[image/png image/jpeg video/mp4 audio/mpeg audio/mp4
                                                                                   audio/aac audio/flac audio/ogg audio/wav] } })
    in ["POST", "/api/v2/media"]
      return json({ "error" => "The access token is invalid" }, 401) unless authed

      upload = request.POST["file"]
      bytes = upload[:tempfile].read.b
      id = (200 + @media.size).to_s
      async = bytes.bytesize > ASYNC_BYTES
      @media[id] = { bytes: bytes, type: upload[:type], description: request.POST["description"], polls: async ? 1 : 0 }
      json(attachment(id), async ? 202 : 200)
    in ["GET", %r{\A/api/v1/media/(\d+)\z}]
      item = @media.fetch(Regexp.last_match(1))
      processing = item[:polls].positive?
      item[:polls] -= 1 if processing
      json(attachment(Regexp.last_match(1), ready: !processing), processing ? 206 : 200)
    in ["PUT", %r{\A/api/v1/media/(\d+)\z}]
      @media.fetch(Regexp.last_match(1))[:description] = body["description"]
      json(attachment(Regexp.last_match(1)))
    in ["POST", "/api/v1/statuses"]
      return json({ "error" => "The access token is invalid" }, 401) unless authed

      status(body, env["HTTP_IDEMPOTENCY_KEY"])
    in ["GET", %r{\A/api/v1/accounts/\d+/statuses\z}]
      json(@statuses.reverse)
    in ["POST", "/oauth/revoke"] then json({})
    in ["GET", %r{\A/api/v1/statuses/(\d+)\z}]
      status = @statuses.find { |s| s["id"] == Regexp.last_match(1) } or return json({ "error" => "Record not found" }, 404)
      json(status.merge("favourites_count" => 5, "replies_count" => 1, "reblogs_count" => 3))
    else json({ "error" => "Record not found" }, 404)
    end
  end

  private

  def status(body, key)
    return json({ "error" => "Validation failed: Text character limit of #{max_characters} exceeded" }, 422) if
      body["status"].to_s.length > max_characters
    return json(@by_key[key]) if key && @by_key[key]

    id = (110_000_000_000_000_000 + @statuses.size).to_s
    status = { "id" => id, "url" => "#{origin}/@writer/#{id}", "created_at" => Time.now.utc.iso8601(3),
               "content" => "<p>#{CGI.escapeHTML(body['status'].to_s)}</p>", "visibility" => body["visibility"],
               "spoiler_text" => body["spoiler_text"].to_s, "media_ids" => Array(body["media_ids"]) }
    @statuses << status
    @by_key[key] = status if key
    if (drop = drop_next_status)
      self.drop_next_status = false
      # :gateway — created, then a proxy answers 502; true — the connection is cut.
      return drop == :gateway ? json({ "error" => "Bad Gateway" }, 502) : [200, { "content-length" => "400" }, CutBody.new]
    end

    json(status)
  end

  def attachment(id, ready: @media[id][:polls].zero?)
    item = @media.fetch(id)
    { "id" => id, "type" => item[:type].split("/").first, "description" => item[:description],
      "url" => (ready ? "#{origin}/media/#{id}" : nil) }
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]

  class CutBody
    def each = raise(IOError, "connection lost by test")
  end
end

#
# ============================================================================
# GLOSSARY: FakeMastodon
# ============================================================================
#
# FakeMastodon (this file)
#   ACCOUNT_ID
#   apps, statuses, calls, token_requests, media (readers)
#   max_characters, drop_next_status, revoked, image_size_limit (accessors)
#   ASYNC_BYTES               Uploads larger than this are processed asynchronously (202).
#   initialize
#   origin
#   stop
#   call(env)
#   (private)
#   status(body, key)
#   attachment(id, ready: @media[id][:polls].zero?)
#   json(data, code = 200)
#
# FakeMastodon::CutBody
#   each
