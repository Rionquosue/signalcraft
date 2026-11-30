# frozen_string_literal: true

require "json"
require "puma"

# A minimal Mastodon server for addon tests (design specifications/02-6):
# app registration, OAuth with PKCE, verify_credentials, instance limits,
# statuses with Idempotency-Key, and account statuses for reconciliation.
class FakeMastodon
  ACCOUNT_ID = "109000000000000001"

  attr_reader :apps, :statuses, :calls, :token_requests
  attr_accessor :max_characters, :drop_next_status, :revoked

  def initialize
    @apps = []
    @statuses = []
    @calls = []
    @token_requests = []
    @by_key = {}
    @max_characters = 500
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
      json("configuration" => { "statuses" => { "max_characters" => max_characters, "max_media_attachments" => 4 } })
    in ["POST", "/api/v1/statuses"]
      return json({ "error" => "The access token is invalid" }, 401) unless authed

      status(body, env["HTTP_IDEMPOTENCY_KEY"])
    in ["GET", %r{\A/api/v1/accounts/\d+/statuses\z}]
      json(@statuses.reverse)
    in ["POST", "/oauth/revoke"] then json({})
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
               "spoiler_text" => body["spoiler_text"].to_s }
    @statuses << status
    @by_key[key] = status if key
    return [200, { "content-length" => "400" }, CutBody.new] if drop_next_status && !(self.drop_next_status = false)

    json(status)
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]

  class CutBody
    def each = raise(IOError, "connection lost by test")
  end
end
