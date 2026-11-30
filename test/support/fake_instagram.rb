# frozen_string_literal: true

require "json"
require "puma"

# A minimal Instagram Graph API for addon tests (design specifications/02-1):
# Instagram Login token exchange, /me, publishing limit, containers with
# status polling, media_publish and permalinks.
class FakeInstagram
  USER_ID = "17841400000000001"

  attr_reader :containers, :published, :calls
  attr_accessor :polls_until_finished, :container_status, :quota_usage

  def initialize
    @containers = {}
    @published = []
    @calls = []
    @polls_until_finished = 1
    @quota_usage = 0
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path]
    params = request.GET.merge(request.POST)
    case [request.request_method, request.path]
    in ["POST", "/oauth/access_token"]
      return json({ "error_type" => "OAuthException", "error_message" => "Invalid code" }, 400) unless params["code"] == "good-code"

      json("access_token" => "short-token", "user_id" => USER_ID)
    in ["GET", "/access_token"] then json("access_token" => "long-token", "expires_in" => 5_184_000)
    in ["GET", "/refresh_access_token"] then json("access_token" => "long-token", "expires_in" => 5_184_000)
    else
      return json({ "error" => { "message" => "Invalid OAuth access token.", "code" => 190 } }, 400) unless
        env["HTTP_AUTHORIZATION"] == "Bearer long-token"

      graph(request, params)
    end
  end

  private

  def graph(request, params)
    case [request.request_method, request.path]
    in ["GET", "/v23.0/me"] then json("user_id" => USER_ID, "username" => "studio", "name" => "Studio", "account_type" => "BUSINESS")
    in ["GET", "/v23.0/#{USER_ID}/content_publishing_limit"]
      json("data" => [{ "quota_usage" => quota_usage, "config" => { "quota_total" => 100 } }])
    in ["POST", "/v23.0/#{USER_ID}/media"]
      id = (18_000_000_000 + @containers.size).to_s
      @containers[id] = params.merge("polls" => polls_until_finished)
      json("id" => id)
    in ["POST", "/v23.0/#{USER_ID}/media_publish"]
      id = "179#{@published.size}"
      @published << { "id" => id, "container" => params["creation_id"] }
      @containers[params["creation_id"]]["published"] = true
      json("id" => id)
    in ["GET", %r{\A/v23\.0/(\d+)/insights\z}]
      json("data" => [{ "name" => "views", "values" => [{ "value" => 900 }] }, { "name" => "reach", "total_value" => { "value" => 700 } },
                       { "name" => "likes", "values" => [{ "value" => 50 }] }, { "name" => "ig_reels_avg_watch_time", "values" => [{ "value" => 4200 }] }])
    in ["GET", %r{\A/v23\.0/(\d+)\z}]
      id = Regexp.last_match(1)
      if (container = @containers[id])
        status = container_status || (container["published"] ? "PUBLISHED" : (container["polls"] -= 1).negative? ? "FINISHED" : "IN_PROGRESS")
        json("status_code" => status, "id" => id)
      else
        json("id" => id, "permalink" => "https://www.instagram.com/p/#{id}/")
      end
    else json({ "error" => { "message" => "Unsupported request", "code" => 100 } }, 400)
    end
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]
end

#
# ============================================================================
# GLOSSARY: FakeInstagram
# ============================================================================
#
# FakeInstagram (this file)
#   USER_ID
#   containers, published, calls (readers)
#   polls_until_finished, container_status, quota_usage (accessors)
#   initialize
#   origin
#   stop
#   call(env)
#   (private)
#   graph(request, params)
#   json(data, code = 200)
