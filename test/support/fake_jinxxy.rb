# frozen_string_literal: true

require "json"
require "puma"

# A minimal Jinxxy Creator API for addon tests, with the shapes of the
# OpenAPI reference 1.2.2 (design specifications/02-8). Counts requests and
# reports rate-limit headers.
class FakeJinxxy
  KEY = "jx-key"

  attr_accessor :orders, :remaining, :limited
  attr_reader :codes, :requests

  def initialize
    @orders = []
    @codes = []
    @requests = []
    @remaining = 120
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def origin = "http://127.0.0.1:#{@server.connected_ports.first}"

  def stop = @server.stop(true)

  def call(env)
    request = Rack::Request.new(env)
    @requests << "#{request.request_method} #{request.path}"
    return json({ "error" => "unauthorized" }, 401) unless env["HTTP_X_API_KEY"] == KEY
    return json({ "error" => "rate limited" }, 429) if limited

    case [request.request_method, request.path]
    in ["GET", "/me"] then json("id" => "store_9", "object" => "User", "name" => "Avatar Shop", "username" => "avatars", "scopes" => [])
    in ["GET", "/products"]
      list(request, [{ "id" => "p1", "name" => "Fox Avatar", "url" => "https://jinxxy.com/avatars/fox", "base_price" => 2500,
                       "currency_code" => "USD", "visibility" => "PUBLIC" }])
    in ["GET", "/orders"] then list(request, orders.map { |o| o.except("order_items", "checkout_fields") })
    in ["GET", %r{\A/orders/(.+)\z}] then (order = orders.find { |o| o["id"] == $1 }) ? json(order) : json({}, 404)
    in ["GET", "/discount_codes"] then list(request, [{ "id" => "dc_bsky", "code" => "BSKY10", "name" => "Bluesky" }])
    in ["POST", "/discount_codes"]
      body = JSON.parse(request.body.read)
      @codes << body
      json({ "id" => "dc_#{@codes.size}", "object" => "DiscountCode", "code" => body["code"] }, 201)
    else json({ "error" => "not found" }, 404)
    end
  end

  def details_fetched = requests.count { |r| r.start_with?("GET /orders/") }

  def self.order(id, payout:, status: "PAID", discount: nil, answer: "AFanVR", at: Time.current)
    items = [{ "id" => "i_#{id}", "object" => "OrderItem", "name" => "Fox Avatar", "target_id" => "p1", "target_type" => "DIGITAL_PRODUCT",
               "license" => { "key" => "LICENSE-KEY", "short_key" => "LK" } },
             { "id" => "f_#{id}", "object" => "OrderItem", "name" => "Fee", "target_id" => "fee", "target_type" => "PLATFORM_FEE" }]
    items << { "id" => "d_#{id}", "object" => "OrderItem", "name" => "Bluesky", "target_id" => discount, "target_type" => "DISCOUNT" } if discount
    { "id" => id, "object" => "Order", "email" => "fan@example.com", "paid_at" => at.utc.iso8601,
      "user" => { "id" => "u1", "name" => "A Fan", "username" => "afan" }, "payment_status" => status, "payout_total" => payout,
      "checkout_fields" => [{ "object" => "CheckoutAnswer", "label" => "VRChat username", "answer" => answer }], "order_items" => items }
  end

  private

  def list(request, all)
    limit = (request.params["limit"] || 10).to_i
    page = (request.params["page"] || 1).to_i
    json("page" => page, "page_count" => [(all.size + limit - 1) / limit, 1].max, "cursor_count" => 0,
         "results" => all.slice((page - 1) * limit, limit) || [])
  end

  def json(data, code = 200)
    @remaining -= 1
    [code, { "content-type" => "application/json", "x-ratelimit-limit" => "120", "x-ratelimit-remaining" => @remaining.to_s,
             "x-ratelimit-reset" => (Time.now.to_i + 60).to_s }, [JSON.generate(data)]]
  end
end

#
# ============================================================================
# GLOSSARY: FakeJinxxy
# ============================================================================
#
# FakeJinxxy (this file)
#   KEY
#   orders, remaining, limited (accessors)
#   codes, requests (readers)
#   initialize
#   origin
#   stop
#   call(env)
#   details_fetched
#   self.order(id, payout:, status:, discount:, answer:, at:)
#   (private)
#   list(request, all)
#   json(data, code = 200)
