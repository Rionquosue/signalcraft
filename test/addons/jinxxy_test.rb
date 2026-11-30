# frozen_string_literal: true

require "test_helper"

# The Jinxxy store addon (design specifications/02-8): import, signed
# webhooks, refunds and attribution codes, against a fake API.
class JinxxyAddonTest < ActionDispatch::IntegrationTest
  setup do
    @api = FakeJinxxy.new
    SignalcraftJinxxy::Addon.api = @api.origin
    install_addon!("jinxxy")
    @http = loopback_http
    sign_in_as users(:bob)
    with_addon_http(@http) do
      post stores_path, params: { workspace_id: workspaces(:studio).id, plugin_id: "jinxxy", credentials: { api_key: FakeJinxxy::KEY } }
    end
    @store = StoreAccount.find_by!(provider_store_id: "store_9")
  end

  teardown do
    @api.stop
    SignalcraftJinxxy::Addon.api = nil
  end

  def import! = with_addon_http(@http) { Stores::Importer.new(@store.reload).run }

  def webhook_url
    post webhook_store_path(@store)
    [css_select("#webhook_url").first["value"], css_select("#webhook_secret").first["value"]]
  end

  def deliver(url, secret, event, at: Time.current, signature: nil)
    body = JSON.generate(event)
    timestamp = at.to_i.to_s
    signature ||= OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
    post URI(url).path, params: body, headers: { "Content-Type" => "application/json", "X-Jinxxy-Timestamp" => timestamp,
                                                 "X-Jinxxy-Signature" => signature }
  end

  test "imports orders without customer or license data; refunds update the same order" do
    @api.orders = [FakeJinxxy.order("o1", total: 2500)]
    import!
    order = @store.store_orders.sole
    assert_equal ["USD", 2500, "completed"], [order.currency, order.gross_minor, order.status]
    refute_match(/fan@example|A Fan/, StoreOrder.all.map(&:attributes).to_s)

    @api.orders = [FakeJinxxy.order("o1", total: 2500, refunded: 2500)]
    import!
    assert_equal ["refunded", 0], [order.reload.status, order.net_minor]
    assert_equal 1, @store.store_orders.count
  end

  test "signed webhooks add orders once; bad signatures, stale events and unknown tokens are refused" do
    url, secret = webhook_url
    event = { "id" => "evt_1", "type" => "order.created", "data" => FakeJinxxy.order("o2", total: 1200) }
    delete session_path

    deliver(url, secret, event)
    assert_response :ok
    deliver(url, secret, event)
    assert_response :ok
    assert_equal 1, @store.store_orders.count
    assert_equal 1, WebhookEvent.count

    deliver(url, secret, event.merge("id" => "evt_2"), signature: "0" * 64)
    assert_response :unauthorized
    deliver(url, secret, event.merge("id" => "evt_3"), at: 10.minutes.ago)
    assert_response :unauthorized
    post "/integrations/jinxxy/webhooks/#{'x' * 43}", params: "{}"
    assert_response :not_found
  end

  test "an attribution code is created at Jinxxy and credits one account" do
    import!
    with_addon_http(@http) do
      post codes_store_path(@store), params: { social_account_id: social_accounts(:studio_bluesky).id, code: "bsky10",
                                               discount_percent: 15, product_ids: [@store.store_products.sole.id] }
    end
    code = @store.attribution_codes.sole
    assert_equal ["BSKY10", "discount", social_accounts(:studio_bluesky)], [code.code, code.kind, code.social_account]
    assert_equal({ "code" => "BSKY10", "discount_percent" => 15, "product_ids" => ["p1"] }, @api.codes.sole)
  end
end

#
# ============================================================================
# GLOSSARY: JinxxyAddonTest
# ============================================================================
#
# JinxxyAddonTest (this file)
#   import!
#   webhook_url
#   deliver(url, secret, event, at:, signature:)
#   test "imports orders without customer or license data; refunds update the same order"
#   test "signed webhooks add orders once; bad signatures, stale events and unknown tokens are refused"
#   test "an attribution code is created at Jinxxy and credits one account"
