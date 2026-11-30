# frozen_string_literal: true

require "json"
require "puma"

# A minimal Jinxxy Creator API for addon tests (design specifications/02-8).
class FakeJinxxy
  KEY = "jx-key"

  attr_accessor :orders
  attr_reader :codes

  def initialize
    @orders = []
    @codes = []
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    return json({ "error" => "unauthorized" }, 401) unless env["HTTP_X_API_KEY"] == KEY

    case [request.request_method, request.path]
    in ["GET", "/me"] then json("id" => "store_9", "username" => "avatars", "display_name" => "Avatar Shop")
    in ["GET", "/products"]
      json("results" => [{ "id" => "p1", "name" => "Fox Avatar", "url" => "https://jinxxy.com/avatars/fox", "price" => 2500, "currency" => "usd" }])
    in ["GET", "/orders"] then json("results" => orders)
    in ["POST", "/discount_codes"]
      body = JSON.parse(request.body.read)
      @codes << body
      json("id" => "dc_#{@codes.size}", "code" => body["code"])
    else json({ "error" => "not found" }, 404)
    end
  end

  def self.order(id, total:, refunded: 0, codes: [], at: Time.current)
    { "id" => id, "created_at" => at.utc.iso8601, "updated_at" => at.utc.iso8601, "currency" => "usd", "total" => total,
      "refunded_total" => refunded, "discount_codes" => codes.map { |c| { "code" => c } },
      "customer" => { "email" => "fan@example.com", "name" => "A Fan" },
      "items" => [{ "product_id" => "p1", "quantity" => 1, "total" => total, "license" => { "holder" => "A Fan" } }] }
  end

  private

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]
end

#
# ============================================================================
# GLOSSARY: FakeJinxxy
# ============================================================================
#
# FakeJinxxy (this file)
#   KEY
#   orders (accessors)
#   codes (readers)
#   initialize
#   origin
#   stop
#   call(env)
#   self.order(id, total:, refunded:, codes:, at:)
#   (private)
#   json(data, code = 200)
