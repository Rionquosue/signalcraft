# frozen_string_literal: true

require "json"
require "openssl"
require "time"

module SignalcraftJinxxy
  # The Jinxxy commerce addon (design specifications/02-8; contract in 04).
  #
  # The Creator API is only partly documented: the paths, order fields and
  # webhook signature below follow the sheet's sources and are marked there
  # to confirm. Customer and license holder details are discarded here.
  class Addon
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    API = "https://api.creators.jinxxy.com/v1"
    # To confirm (02-8): signature header (hex HMAC-SHA-256 of "timestamp.body")
    # and timestamp header; events older than 5 minutes are rejected.
    SIGNATURE_HEADER = "x-jinxxy-signature"
    TIMESTAMP_HEADER = "x-jinxxy-timestamp"
    MAX_EVENT_AGE = 300
    PAGE_LIMIT = 100

    class << self
      attr_writer :api

      def api = @api || API
    end

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [SP::CredentialField.new(key: "api_key", label: "Creator API key", type: "secret", required: true,
                               help: "From the Jinxxy creator dashboard, with products, orders and discount-code access.")]
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      key = callback_payload["api_key"].to_s
      request(context.http, key, :get, "/me")
      SP::CredentialSet.new(credentials: { "api_key" => key }, expires_at: nil, scopes: [])
    end

    def account_identity(context:)
      me = request(context.http, context.credentials["api_key"], :get, "/me")
      SP::StoreIdentity.new(provider_store_id: (me["id"] || me["username"]).to_s, display_name: me["display_name"] || me["username"],
                            store_url: me["store_url"] || (me["username"] && "https://jinxxy.com/#{me['username']}"))
    end

    def capabilities(context:) = { "webhooks" => true, "refunds_visible" => true, "fees_reported" => false, "attribution_codes" => "discount" }

    # --- Importing -----------------------------------------------------------------

    def list_products(context:, cursor:)
      data = request(context.http, context.credentials["api_key"], :get, "/products?#{URI.encode_www_form(limit: PAGE_LIMIT, page: cursor || 1)}")
      products = Array(data["results"] || data["products"]).map do |item|
        SP::Product.new(provider_product_id: item.fetch("id").to_s, name: item["name"], url: item["url"],
                        currency: item["currency"].to_s.upcase.presence, list_price_minor: item["price"], active: item["visibility"] != "private")
      end
      SP::ProductPage.new(products: products, next_cursor: products.size == PAGE_LIMIT ? (cursor || 1).to_i + 1 : nil)
    end

    # Orders updated since the saved cursor, so refunds update existing orders.
    def fetch_orders(context:, since:, cursor:)
      updated_since = context.state["orders_updated_since"] || since&.utc&.iso8601
      params = { limit: PAGE_LIMIT, page: cursor || 1 }
      params[:updated_since] = updated_since if updated_since
      data = request(context.http, context.credentials["api_key"], :get, "/orders?#{URI.encode_www_form(params)}")
      raw = Array(data["results"] || data["orders"])
      orders = raw.map { |item| order(item) }
      newest = raw.filter_map { |item| item["updated_at"] || item["created_at"] }.max
      SP::OrderPage.new(orders: orders, next_cursor: raw.size == PAGE_LIMIT ? (cursor || 1).to_i + 1 : nil,
                        state: newest ? { "orders_updated_since" => [updated_since, newest].compact.max } : nil, problems: {})
    end

    # Verifies the signature over the raw body and rejects stale events.
    def verify_webhook(raw_body:, headers:, webhook_secret:, now:)
      timestamp = headers[TIMESTAMP_HEADER].to_s
      signature = headers[SIGNATURE_HEADER].to_s
      return nil if timestamp.empty? || signature.empty? || (now.to_i - timestamp.to_i).abs > MAX_EVENT_AGE

      expected = OpenSSL::HMAC.hexdigest("SHA256", webhook_secret, "#{timestamp}.#{raw_body}")
      return nil unless signature.bytesize == expected.bytesize && OpenSSL.fixed_length_secure_compare(signature, expected)

      event = JSON.parse(raw_body)
      order_data = event.dig("data", "order") || (event["type"].to_s.start_with?("order") ? event["data"] : nil)
      SP::VerifiedOrderEvent.new(provider_event_id: event.fetch("id").to_s, order: order_data && order(order_data))
    rescue JSON::ParserError, KeyError
      nil
    end

    # A discount code tied to one social account (02-8, Exact attribution).
    def create_attribution_code(context:, product_ids:, label:, settings:)
      percent = settings.fetch("discount_percent", 10).to_i.clamp(1, 100)
      data = request(context.http, context.credentials["api_key"], :post, "/discount_codes",
                     json: { code: label, discount_percent: percent, product_ids: product_ids })
      SP::AttributionCode.new(provider_code_id: data["id"].to_s, code: data["code"] || label, kind: "discount",
                              terms_summary: "#{percent}% off#{product_ids.any? ? " #{product_ids.size} products" : ''}")
    end

    private

    # Only identifiers, amounts, status, codes and time are kept.
    def order(item)
      currency = item.fetch("currency").to_s.upcase
      items = Array(item["items"] || item["line_items"]).map do |line|
        SP::OrderItem.new(provider_product_id: (line["product_id"] || line.dig("product", "id")).to_s,
                          quantity: [line["quantity"].to_i, 1].max, gross_minor: Integer(line["total"] || line["price"]))
      end
      gross = item["total"] ? Integer(item["total"]) : items.sum(&:gross_minor)
      codes = Array(item["discount_codes"] || item["codes"]).map { |code| code.is_a?(Hash) ? code["code"] : code }.compact
      SP::Order.new(provider_order_id: item.fetch("id").to_s, ordered_at: Time.parse(item.fetch("created_at").to_s), status: "completed",
                    currency: currency, gross_minor: gross, fee_minor: item["fee"]&.then { |f| Integer(f) },
                    refunded_minor: item["refunded_total"].to_i, codes: codes, items: items)
    end

    def request(http, key, verb, path, json: nil)
      options = { headers: { "x-api-key" => key } }
      options[:json] = json if json
      response = http.public_send(verb, "#{self.class.api}#{path}", **options)
      raise SP::ReauthorizationRequired, "Jinxxy did not accept the API key." if [401, 403].include?(response.status)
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
#   SIGNATURE_HEADER          To confirm (02-8): signature header (hex HMAC-SHA-256 of "timestamp.body") and
#                             timestamp header; events older than 5 minutes are rejected.
#   TIMESTAMP_HEADER
#   MAX_EVENT_AGE
#   PAGE_LIMIT
#   api (writers)
#   self.api
#   credential_form(context:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:)
#   capabilities(context:)
#   list_products(context:, cursor:)
#   fetch_orders(context:, since:, cursor:)  Orders updated since the saved cursor, so refunds update existing
#                             orders.
#   verify_webhook(raw_body:, headers:, webhook_secret:, now:)  Verifies the signature over the raw body and
#                             rejects stale events.
#   create_attribution_code(context:, product_ids:, label:, settings:)  A discount code tied to one social
#                             account (02-8, Exact attribution).
#   (private)
#   order(item)               Only identifiers, amounts, status, codes and time are kept.
#   request(http, key, verb, path, json: nil)
