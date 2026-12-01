# frozen_string_literal: true

require "test_helper"

# The Jinxxy store addon (design specifications/02-8): polled import,
# refunds, codes on orders, rate-limit care and attribution codes, against a
# fake of the documented API.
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

  test "imports orders with their buyer, checkout answers and license keys; refunds update the same order" do
    @api.orders = [FakeJinxxy.order("o1", payout: 2500, discount: "dc_bsky")]
    import!
    order = @store.store_orders.sole
    assert_equal ["USD", 2500, "completed", ["BSKY10"]], [order.currency, order.gross_minor, order.status, order.codes]
    assert_equal "Avatar Shop", @store.reload.display_name
    customer = order.customer
    assert_equal ["fan@example.com", "A Fan", 1], [customer.email, customer.name, customer.store_orders.count]
    assert_equal ["u1", "afan"], [customer.store_customers.sole.provider_customer_id, customer.store_customers.sole.username]
    assert_equal [{ "label" => "VRChat username", "answer" => "AFanVR" }], order.responses
    assert_equal({ "VRChat username" => "AFanVR" }, customer.responses)
    assert_equal ["LICENSE-KEY"], order.store_order_items.sole.license_keys
    stored = StoreOrder.connection.select_rows("SELECT c.email, c.name, c.responses, o.responses, i.license_keys FROM customers c " \
                                               "JOIN store_orders o ON o.customer_id = c.id JOIN store_order_items i ON i.store_order_id = o.id").flatten.join
    refute_match(/fan@example|A Fan|AFanVR|LICENSE-KEY/, stored)

    @api.orders = [FakeJinxxy.order("o1", payout: 1000, status: "PARTIALLY_REFUNDED")]
    import!
    assert_equal ["partially_refunded", 1500], [order.reload.status, order.refunded_minor]
    @api.orders = [FakeJinxxy.order("o1", payout: 0, status: "REFUNDED")]
    import!
    assert_equal ["refunded", 0], [order.reload.status, order.net_minor]
    assert_equal 1, @store.store_orders.count
  end

  test "one buyer is one customer across orders, and their latest answers win" do
    @api.orders = [FakeJinxxy.order("o1", payout: 100, at: 2.days.ago), FakeJinxxy.order("o2", payout: 100, answer: "NewName")]
    import!
    customer = Customer.sole
    assert_equal [2, { "VRChat username" => "NewName" }], [customer.store_orders.count, customer.responses]
  end

  test "an import with nothing new reads one list page and no order details" do
    @api.orders = [FakeJinxxy.order("o1", payout: 2500), FakeJinxxy.order("o2", payout: 900)]
    import!
    assert_equal 2, @api.details_fetched
    @api.requests.clear
    @store.update!(addon_state: @store.addon_state.merge("products_imported_at" => Time.current.utc.iso8601))
    import!
    assert_equal ["GET /orders"], @api.requests
  end

  test "imports stop early near the rate limit and resume; a 429 delays the import" do
    @api.orders = Array.new(30) { |i| FakeJinxxy.order("o#{i}", payout: 100) }
    import!
    assert_equal SignalcraftJinxxy::Addon::DETAILS_PER_RUN, @store.store_orders.count
    import!
    assert_equal 30, @store.store_orders.count

    @api.orders << FakeJinxxy.order("late", payout: 100)
    @api.remaining = 20
    import!
    assert_equal 30, @store.store_orders.count
    @api.limited = true
    import!
    assert_match(/rate limit/, @store.reload.last_import_error)
    @api.limited = false
    @api.remaining = 120
    import!
    assert_equal 31, @store.store_orders.count
  end

  test "an attribution code is created at Jinxxy and credits one account" do
    import!
    with_addon_http(@http) do
      post codes_store_path(@store), params: { social_account_id: social_accounts(:studio_bluesky).id, code: "bsky10",
                                               discount_percent: 15, product_ids: [@store.store_products.sole.id] }
    end
    code = @store.attribution_codes.sole
    assert_equal ["BSKY10", "discount", social_accounts(:studio_bluesky)], [code.code, code.kind, code.social_account]
    assert_equal({ "name" => "SignalCraft BSKY10", "code" => "BSKY10", "type" => "PERCENTAGE", "amount" => 15,
                   "scope" => "PRODUCT", "product_ids" => ["p1"] }, @api.codes.sole)
  end
end

#
# ============================================================================
# GLOSSARY: JinxxyAddonTest
# ============================================================================
#
# JinxxyAddonTest (this file)
#   import!
#   test "imports orders with their buyer, checkout answers and license keys; refunds update the same order"
#   test "one buyer is one customer across orders, and their latest answers win"
#   test "an import with nothing new reads one list page and no order details"
#   test "imports stop early near the rate limit and resume; a 429 delays the import"
#   test "an attribution code is created at Jinxxy and credits one account"
