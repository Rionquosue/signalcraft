# frozen_string_literal: true

require "json"
require "time"

module SignalcraftItchIo
  # The itch.io commerce addon (design specifications/02-7; contract in 04).
  # Purchases arrive without referrers, refunds or fees, and with the
  # buyer's email, which becomes a customer (11-12).
  class Addon
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient
    API = "https://api.itch.io"
    # Purchases from this long before the newest one seen are read again, to
    # catch late writes; the host deduplicates by purchase ID.
    OVERLAP = 3600
    MAX_PAGES = 20

    class << self
      attr_writer :api

      def api = @api || API
    end

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [SP::CredentialField.new(key: "api_key", label: "API key", type: "secret", required: true,
                               help: "Prefer a key limited to profile:games and game:view:purchases. A personal key from your itch.io settings can do everything your account can.")]
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      key = callback_payload["api_key"].to_s
      info = get(context.http, key, "/credentials/info")
      SP::CredentialSet.new(credentials: { "api_key" => key, "scopes" => Array(info["scopes"]) }, expires_at: nil,
                            scopes: Array(info["scopes"]))
    end

    def account_identity(context:)
      user = get(context.http, context.credentials["api_key"], "/profile").fetch("user")
      SP::StoreIdentity.new(provider_store_id: user.fetch("id").to_s, display_name: user["display_name"].presence || user["username"],
                            store_url: user["url"])
    end

    # An unscoped personal key is a risk worth stating (02-7, Credentials).
    def credential_warning(credentials)
      return nil if Array(credentials["scopes"]).any?

      "This is an unscoped personal API key: it can do everything your itch.io account can. Prefer a key limited to profile:games and game:view:purchases."
    end

    def capabilities(context:) = { "refunds_visible" => false, "fees_reported" => false, "attribution_codes" => "none" }

    # --- Importing -----------------------------------------------------------------

    def list_products(context:, cursor:)
      products = games(context).map do |game|
        SP::Product.new(provider_product_id: game["id"].to_s, name: game["title"], url: game["url"], currency: "USD",
                        list_price_minor: game["min_price"], active: game["published"] != false)
      end
      SP::ProductPage.new(products: products, next_cursor: nil)
    end

    # Reads each game's purchases from an hour before the newest one seen
    # for that game (kept in the import state).
    def fetch_orders(context:, since:, cursor:)
      key = context.credentials["api_key"]
      newest = (context.state["newest_purchase_at"] || {}).dup
      orders = []
      problems = {}
      games(context).each do |game|
        game_id = game["id"].to_s
        from = newest[game_id] && Time.parse(newest[game_id]) - OVERLAP
        (1..MAX_PAGES).each do |page|
          purchases = Array(get(context.http, key, "/games/#{game_id}/purchases?page=#{page}")["purchases"])
          break if purchases.empty?

          purchases.each do |purchase|
            created = Time.parse(purchase["created_at"].to_s) rescue nil
            next if created.nil? || (from && created < from)

            newest[game_id] = [newest[game_id], created.utc.iso8601].compact.max
            orders << order(game_id, purchase, created)
          rescue Price::Unparseable => e
            problems[purchase["id"].to_s] = "unreadable #{e.message}"
          end
          break if from && purchases.all? { |p| (Time.parse(p["created_at"].to_s) rescue from) < from }
        end
      end
      SP::OrderPage.new(orders: orders, next_cursor: nil, state: { "newest_purchase_at" => newest }, problems: problems)
    end

    private

    def games(context) = Array(get(context.http, context.credentials["api_key"], "/profile/games")["games"])

    def order(game_id, purchase, created)
      currency = purchase["currency"].to_s.upcase
      quantity = [purchase["quantity"].to_i, 1].max
      line = Price.minor(purchase["price"], currency) * quantity
      SP::Order.new(provider_order_id: purchase.fetch("id").to_s, ordered_at: created, status: "completed", currency: currency,
                    gross_minor: line, fee_minor: nil, refunded_minor: 0, codes: [],
                    items: [SP::OrderItem.new(provider_product_id: game_id, quantity: quantity, gross_minor: line)],
                    customer: customer(purchase), responses: address(purchase["address"]))
    end

    # The buyer (11-12): email, and their itch.io account when the purchase names one.
    def customer(purchase)
      user = purchase["user"] || purchase["buyer"] || {}
      SP::Customer.new(provider_customer_id: user["id"]&.to_s, email: purchase["email"], name: user["display_name"],
                       username: user["username"])
    end

    # A shipping address, when present, kept as checkout answers.
    def address(value)
      return [] unless value.is_a?(Hash)

      value.filter_map { |label, answer| { "label" => "Address #{label}", "answer" => answer.to_s } if answer.present? }
    end

    def get(http, key, path)
      response = http.get("#{self.class.api}#{path}", headers: { "Authorization" => "Bearer #{key}" })
      data = JSON.parse(response.body.to_s.presence || "{}")
      return data if response.success? && data["errors"].nil?

      if [401, 403].include?(response.status) || Array(data["errors"]).any? { |e| e.to_s.match?(/invalid key|unauthorized/i) }
        raise SP::ReauthorizationRequired, "itch.io did not accept the API key."
      end

      raise SP::TransientFailure.new("itch.io answered #{response.status}.", delivery_state: "not_submitted")
    rescue JSON::ParserError, Http::Error => e
      raise SP::TransientFailure.new("itch.io could not be read (#{e.class.name.split('::').last}).", delivery_state: "not_submitted")
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftItchIo::Addon
# ============================================================================
#
# SignalcraftItchIo::Addon (this file)
#   SP
#   API
#   OVERLAP                   Purchases from this long before the newest one seen are read again, to catch late
#                             writes; the host deduplicates by purchase ID.
#   MAX_PAGES
#   api (writers)
#   self.api
#   credential_form(context:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:)
#   credential_warning(credentials)  An unscoped personal key is a risk worth stating (02-7, Credentials).
#   capabilities(context:)
#   list_products(context:, cursor:)
#   fetch_orders(context:, since:, cursor:)  Reads each game's purchases from an hour before the newest one seen
#                             for that game (kept in the import state).
#   (private)
#   games(context)
#   order(game_id, purchase, created)
#   customer(purchase)        The buyer (11-12): email, and their itch.io account when the purchase names one.
#   address(value)            A shipping address, when present, kept as checkout answers.
#   get(http, key, path)
