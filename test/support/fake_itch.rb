# frozen_string_literal: true

require "json"
require "puma"

# A minimal itch.io server-side API for addon tests (design specifications/02-7).
class FakeItch
  KEY = "itch-key-123"

  attr_accessor :scopes, :purchases, :games

  def initialize
    @scopes = %w[profile:games game:view:purchases]
    @games = [{ "id" => 101, "title" => "Moon Garden", "url" => "https://studio.itch.io/moon-garden", "min_price" => 500, "published" => true }]
    @purchases = { 101 => [] }
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    return json({ "errors" => ["invalid key"] }, 401) unless env["HTTP_AUTHORIZATION"] == "Bearer #{KEY}"

    case request.path
    when "/credentials/info" then json("type" => "key", "scopes" => scopes)
    when "/profile" then json("user" => { "id" => 77, "username" => "studio", "display_name" => "Studio Games", "url" => "https://studio.itch.io" })
    when "/profile/games" then json("games" => games)
    when %r{\A/games/(\d+)/purchases\z}
      page = request.GET.fetch("page", "1").to_i
      all = purchases.fetch(Regexp.last_match(1).to_i, []).sort_by { |p| p["created_at"] }.reverse
      json("purchases" => all.each_slice(2).to_a[page - 1] || [])
    else json({ "errors" => ["not found"] }, 404)
    end
  end

  private

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]
end

#
# ============================================================================
# GLOSSARY: FakeItch
# ============================================================================
#
# FakeItch (this file)
#   KEY
#   scopes, purchases, games (accessors)
#   initialize
#   origin
#   stop
#   call(env)
#   (private)
#   json(data, code = 200)
