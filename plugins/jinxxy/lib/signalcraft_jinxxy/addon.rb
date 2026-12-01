# frozen_string_literal: true

require "json"
require "bigdecimal"
require "time"

module SignalcraftJinxxy
  # The Jinxxy commerce addon (design specifications/02-8; contract in 04),
  # following the Creator API reference (OpenAPI 1.2.2). Jinxxy has no
  # webhooks, so orders are polled. Points the reference leaves open are
  # marked "inferred" in 02-8. The buyer, their checkout answers and license
  # keys are returned for the host's customers (11-12).
  class Addon
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    API = "https://api.creators.jinxxy.com/v1"
    PAGE_LIMIT = 50
    # Order details fetched per import at most, and the rate-limit headroom
    # (of 120 requests a minute) left for the owner's other tools.
    DETAILS_PER_RUN = 25
    RESERVED_REQUESTS = 30

    class << self
      attr_writer :api

      def api = @api || API
    end

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [SP::CredentialField.new(key: "api_key", label: "Creator API key", type: "secret", required: true,
                               help: "From the Jinxxy creator dashboard, with products_read, orders_read, " \
                                     "discount_codes_read and discount_codes_write.")]
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      key = callback_payload["api_key"].to_s
      request(context.http, key, :get, "/me")
      SP::CredentialSet.new(credentials: { "api_key" => key }, expires_at: nil, scopes: [])
    end

    def account_identity(context:)
      me = request(context.http, context.credentials["api_key"], :get, "/me")
      SP::StoreIdentity.new(provider_store_id: me.fetch("id").to_s, display_name: me["name"].presence || me["username"],
                            store_url: me["username"].presence && "https://jinxxy.com/#{me['username']}")
    end

    def capabilities(context:) = { "refunds_visible" => true, "fees_reported" => false, "attribution_codes" => "discount" }

    # --- Importing -----------------------------------------------------------------

    def list_products(context:, cursor:)
      page = (cursor || 1).to_i
      data = request(context.http, context.credentials["api_key"], :get, "/products?#{URI.encode_www_form(limit: PAGE_LIMIT, page: page)}")
      products = Array(data["results"]).map do |item|
        SP::Product.new(provider_product_id: item.fetch("id").to_s, name: item["name"], url: item["url"],
                        currency: item["currency_code"].to_s.upcase.presence, list_price_minor: minor(item["base_price"]),
                        active: !item["visibility"].to_s.casecmp?("private"))
      end
      SP::ProductPage.new(products: products, next_cursor: page < data["page_count"].to_i ? page + 1 : nil)
    end

    # Orders, most recently updated first. The list has no update time, so an
    # order's details are fetched only when it is new or its status or payout
    # changed since the last import (the "seen" state). Paging stops at a page
    # with no changes once every order has been read ("backfilled"), or early
    # to stay well inside the rate limit; the first import resumes where the
    # last one stopped.
    def fetch_orders(context:, since:, cursor:)
      key = context.credentials["api_key"]
      state = context.state || {}
      seen = state.fetch("seen", {}).dup
      currency = state["currency"] || store_currency(context.http, key)
      backfilled = state["backfilled"]
      page = (cursor || (backfilled ? 1 : state["resume_page"] || 1)).to_i
      @headroom = nil
      data = request(context.http, key, :get, "/orders?#{URI.encode_www_form(limit: PAGE_LIMIT, page: page, sort_field: 'updated_at', sort_order: 'desc')}")
      orders = []
      problems = {}
      changed = false
      stopped = false
      Array(data["results"]).each do |summary|
        id = summary.fetch("id").to_s
        mark = "#{summary['payment_status']}|#{summary['payout_total']}"
        next if seen[id]&.start_with?("#{mark}|")

        changed = true
        if orders.size + problems.size >= DETAILS_PER_RUN || low_headroom?
          stopped = true
          break
        end
        detail = request(context.http, key, :get, "/orders/#{URI.encode_www_form_component(id)}")
        first_gross = seen[id]&.split("|", -1)&.last.presence
        result = order(context.http, key, detail, currency, first_gross)
        if result.is_a?(String) then problems[id] = result else orders << result end
        seen[id] = "#{mark}|#{first_gross || (result.gross_minor unless result.is_a?(String))}"
      end
      last = page >= data["page_count"].to_i
      more = !stopped && !last && (changed || !backfilled)
      state = { "seen" => seen, "currency" => currency, "backfilled" => backfilled || (last && !stopped) }
      state["resume_page"] = page unless state["backfilled"]
      SP::OrderPage.new(orders: orders, next_cursor: more ? page + 1 : nil, state: state, problems: problems)
    end

    # A discount code tied to one social account (02-8, Exact attribution).
    def create_attribution_code(context:, product_ids:, label:, settings:)
      percent = settings.fetch("discount_percent", 10).to_i.clamp(1, 100)
      body = { name: "SignalCraft #{label}", code: label, type: "PERCENTAGE", amount: percent,
               scope: product_ids.any? ? "PRODUCT" : "STORE" }
      body[:product_ids] = product_ids if product_ids.any?
      data = request(context.http, context.credentials["api_key"], :post, "/discount_codes", json: body)
      SP::AttributionCode.new(provider_code_id: data["id"].to_s, code: data["code"] || label, kind: "discount",
                              terms_summary: "#{percent}% off#{product_ids.any? ? " #{product_ids.size} products" : ''}")
    end

    private

    # The order with its buyer, checkout answers and license keys; a String is
    # returned for an order that can't be imported.
    def order(http, key, item, currency, first_gross)
      payout = minor(item["payout_total"])
      return "payout_total missing" if payout.nil?

      # Refunded amounts aren't reported; they're inferred from the drop in
      # payout since the order was first imported.
      first = first_gross&.to_i || payout
      gross, refunded = case item["payment_status"].to_s.upcase
                        when "PAID" then [payout, 0]
                        when "REFUNDED" then [first, first]
                        when "PARTIALLY_REFUNDED" then [first, [first - payout, 0].max]
                        else return "payment_status #{item['payment_status'].to_s[0, 40]}"
                        end
      lines = Array(item["order_items"])
      products = lines.select { |line| line["target_type"] == "DIGITAL_PRODUCT" }
      SP::Order.new(provider_order_id: item.fetch("id").to_s, ordered_at: Time.parse(item.fetch("paid_at").to_s), status: "completed",
                    currency: currency, gross_minor: gross, fee_minor: nil, refunded_minor: refunded,
                    codes: discount_codes(http, key, lines), items: split(products, gross), customer: customer(item),
                    responses: Array(item["checkout_fields"]).map { |field| { "label" => field["label"].to_s, "answer" => field["answer"].to_s } })
    end

    def customer(item)
      user = item["user"] || {}
      SP::Customer.new(provider_customer_id: user["id"]&.to_s, email: item["email"], name: user["name"], username: user["username"])
    end

    # Items carry no prices; the order's amount is split evenly between them (inferred).
    def split(products, gross)
      return [] if products.empty?

      share, rest = gross.divmod(products.size)
      products.each_with_index.map do |line, index|
        SP::OrderItem.new(provider_product_id: line["target_id"].to_s, quantity: 1, gross_minor: share + (index.zero? ? rest : 0),
                          license_key: line.dig("license", "key"))
      end
    end

    # DISCOUNT items name their code by id; the store's codes are read once per call.
    def discount_codes(http, key, lines)
      discounts = lines.select { |line| line["target_type"] == "DISCOUNT" }
      return [] if discounts.empty?

      @codes ||= Array(request(http, key, :get, "/discount_codes?#{URI.encode_www_form(limit: 100)}")["results"])
                 .to_h { |code| [code["id"].to_s, code["code"]] }
      discounts.filter_map { |line| @codes[line["target_id"].to_s] || line["name"] }
    end

    # Orders carry no currency; the store's products do.
    def store_currency(http, key)
      product = Array(request(http, key, :get, "/products?#{URI.encode_www_form(limit: 1, page: 1)}")["results"]).first
      product && product["currency_code"].to_s.upcase.presence
    end

    # Amounts are taken as cents, as the discount-code amounts are documented (inferred).
    def minor(value)
      return nil if value.nil?

      number = BigDecimal(value.to_s)
      (number.frac.zero? ? number : number * 100).round.to_i
    end

    def low_headroom? = !@headroom.nil? && @headroom < RESERVED_REQUESTS

    def request(http, key, verb, path, json: nil)
      options = { headers: { "x-api-key" => key } }
      options[:json] = json if json
      response = http.public_send(verb, "#{self.class.api}#{path}", **options)
      @headroom = Integer(response.headers["x-ratelimit-remaining"], exception: false) || @headroom
      raise SP::ReauthorizationRequired, "Jinxxy did not accept the API key." if response.status == 401
      raise SP::ReauthorizationRequired, "The Jinxxy API key is missing a scope." if response.status == 403
      if response.status == 429
        reset = Integer(response.headers["x-ratelimit-reset"], exception: false)
        raise SP::RateLimited.new("Jinxxy's rate limit was reached.", retry_at: reset ? Time.at(reset).utc : Time.now.utc + 60,
                                                                      delivery_state: "not_submitted")
      end
      raise SP::TransientFailure.new("Jinxxy answered #{response.status}.", delivery_state: "not_submitted") unless response.success?

      JSON.parse(response.body.to_s.presence || "{}")
    rescue JSON::ParserError, Http::Error => e
      raise SP::TransientFailure.new("Jinxxy could not be read (#{e.class.name.split('::').last}).", delivery_state: "not_submitted")
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftJinxxy::Addon
# ============================================================================
#
# SignalcraftJinxxy::Addon (this file)
#   SP
#   API
#   PAGE_LIMIT
#   DETAILS_PER_RUN           Order details fetched per import at most, and the rate-limit headroom (of 120
#                             requests a minute) left for the owner's other tools.
#   RESERVED_REQUESTS
#   api (writers)
#   self.api
#   credential_form(context:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:)
#   capabilities(context:)
#   list_products(context:, cursor:)
#   fetch_orders(context:, since:, cursor:)  Orders, most recently updated first.
#   create_attribution_code(context:, product_ids:, label:, settings:)  A discount code tied to one social
#                             account (02-8, Exact attribution).
#   (private)
#   order(http, key, item, currency, first_gross)  The order with its buyer, checkout answers and license keys;
#                             a String is returned for an order that can't be imported.
#   customer(item)
#   split(products, gross)    Items carry no prices; the order's amount is split evenly between them (inferred).
#   discount_codes(http, key, lines)  DISCOUNT items name their code by id; the store's codes are read once per
#                             call.
#   store_currency(http, key) Orders carry no currency; the store's products do.
#   minor(value)              Amounts are taken as cents, as the discount-code amounts are documented (inferred).
#   low_headroom?
#   request(http, key, verb, path, json: nil)
