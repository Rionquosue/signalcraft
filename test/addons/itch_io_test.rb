# frozen_string_literal: true

require "test_helper"

# The itch.io store addon and the host's store import (design specifications/
# 02-7, 04 Commerce addon contract, 09 Orders and profit).
class ItchIoAddonTest < ActionDispatch::IntegrationTest
  setup do
    @api = FakeItch.new
    SignalcraftItchIo::Addon.api = @api.origin
    install_addon!("itch_io")
    @http = loopback_http
    sign_in_as users(:bob)
  end

  teardown do
    @api.stop
    SignalcraftItchIo::Addon.api = nil
  end

  def connect!(key: FakeItch::KEY)
    with_addon_http(@http) do
      post stores_path, params: { workspace_id: workspaces(:studio).id, plugin_id: "itch_io", credentials: { api_key: key } }
    end
    StoreAccount.find_by(provider_store_id: "77")
  end

  def import!(store) = with_addon_http(@http) { Stores::Importer.new(store.reload).run }

  def purchase(id, price, at:, currency: "USD", quantity: 1)
    { "id" => id, "price" => price, "currency" => currency, "quantity" => quantity, "created_at" => at.utc.iso8601,
      "email" => "buyer#{id}@example.com", "status" => "complete" }
  end

  test "connects with a key, warning when it is unscoped" do
    @api.scopes = []
    store = connect!
    assert_equal ["Studio Games", "connected"], [store.display_name, store.connection_status]
    assert_match(/unscoped personal API key/, flash[:alert])
  end

  test "imports products and orders with parsed prices, estimated fees and their buyers" do
    store = connect!
    @api.purchases[101] = [purchase(1, "$5.00", at: 2.hours.ago), purchase(2, "$1,234.50", at: 1.hour.ago, quantity: 2)]
    assert_equal 2, import!(store)

    product = store.store_products.sole
    assert_equal ["Moon Garden", "https://studio.itch.io/moon-garden", 500], [product.name, product.url, product.list_price_minor]
    first, second = store.store_orders.order(:ordered_at).to_a
    assert_equal [500, 246_900], [first.gross_minor, second.gross_minor]
    # 10% share + 3.5% payment + 30 cents fixed, estimated.
    assert_equal [98, true], [first.fee_minor, first.fee_estimated]
    assert_equal [2, 246_900], [second.store_order_items.sole.quantity, second.store_order_items.sole.gross_minor]
    assert_equal ["buyer1@example.com", "buyer2@example.com"], [first.customer.email, second.customer.email]
    raw = Customer.connection.select_value("SELECT email FROM customers WHERE id = '#{first.customer_id}'")
    refute_includes raw, "buyer1"
  end

  test "re-importing never duplicates; later imports read from an hour before the newest purchase" do
    store = connect!
    @api.purchases[101] = [purchase(1, "$5.00", at: 3.hours.ago)]
    import!(store)
    @api.purchases[101] << purchase(2, "$5.00", at: 30.minutes.ago)
    travel 20.minutes
    assert_equal 1, import!(store), "only the new purchase changes anything"
    assert_equal 2, store.store_orders.count
    assert store.reload.addon_state.dig("newest_purchase_at", "101").present?
  end

  test "an unreadable price is skipped and reported, never imported as zero" do
    store = connect!
    @api.purchases[101] = [purchase(1, "free?!", at: 1.hour.ago), purchase(2, "€4,50", at: 1.hour.ago, currency: "EUR")]
    import!(store)
    assert_equal [["2", 450]], store.store_orders.pluck(:provider_order_id, :gross_minor)
    assert_match(/1: unreadable/, store.reload.last_import_error)
  end

  test "a rejected key asks for reconnection" do
    store = connect!
    store.update!(credentials: { api_key: "revoked" }.to_json)
    import!(store)
    assert store.reload.reauthorization_required?
  end

  test "links to a connected store's product pages are tracked and tied to the product" do
    store = connect!
    import!(store)
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "link_placement" => "in_post" }))
    target = new_target(body: "Play it: https://studio.itch.io/moon-garden")
    target.post.update!(body: "Play it: https://studio.itch.io/moon-garden")
    Publishing::Snapshot.build(target.reload)
    assert_equal store.store_products.sole, StoreProduct.find(TrackedLink.sole.store_product_id)
  end

  test "price parsing handles separators and zero-decimal currencies" do
    price = SignalcraftItchIo::Price
    assert_equal 100, price.minor("$1.00", "USD")
    assert_equal 123_456, price.minor("1.234,56 €", "EUR")
    assert_equal 500, price.minor("¥500", "JPY")
    assert_equal 1000, price.minor("$10", "USD")
    assert_raises(price::Unparseable) { price.minor("", "USD") }
  end
end

#
# ============================================================================
# GLOSSARY: ItchIoAddonTest
# ============================================================================
#
# ItchIoAddonTest (this file)
#   connect!(key: FakeItch::KEY)
#   import!(store)
#   purchase(id, price, at:, currency:, quantity:)
#   test "connects with a key, warning when it is unscoped"
#   test "imports products and orders with parsed prices, estimated fees and their buyers"
#   test "re-importing never duplicates; later imports read from an hour before the newest purchase"
#   test "an unreadable price is skipped and reported, never imported as zero"
#   test "a rejected key asks for reconnection"
#   test "links to a connected store's product pages are tracked and tied to the product"
#   test "price parsing handles separators and zero-decimal currencies"
