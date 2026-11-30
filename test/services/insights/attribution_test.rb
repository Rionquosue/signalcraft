# frozen_string_literal: true

require "test_helper"

# Attribution model version 1 and currency conversion (design specifications/09).
class InsightsAttributionTest < ActiveSupport::TestCase
  setup do
    install_addon!("itch_io")
    @workspace = workspaces(:studio)
    @store = StoreAccount.create!(workspace: @workspace, plugin_id: "itch_io", provider_store_id: "s1", display_name: "Store",
                                  credentials: "{}", connection_status: "connected")
    @product = @store.store_products.create!(workspace: @workspace, provider_product_id: "g1", name: "Game", url: "https://shop.example.com/game")
    @now = Time.zone.parse("2026-11-20 12:00 UTC")
    @second_account = SocialAccount.create!(workspace: @workspace, plugin_id: "bluesky", plugin_app_registration: plugin_app_registrations(:bsky),
                                            provider_account_id: "did:plc:two", display_name: "Second", credentials: "{}", connection_status: "connected")
  end

  def order!(gross: 1000, refunded: 0, fee: 100, codes: [], at: @now - 1.hour)
    order = @store.store_orders.create!(workspace: @workspace, provider_order_id: SecureRandom.hex(4), ordered_at: at,
                                        status: refunded.zero? ? "completed" : "refunded", currency: "USD", gross_minor: gross,
                                        refunded_minor: refunded, fee_minor: fee, fee_estimated: true, codes: codes)
    order.store_order_items.create!(store_product: @product, quantity: 1, gross_minor: gross)
    order
  end

  def link!(account)
    TrackedLink.create!(workspace: @workspace, social_account: account, store_product_id: @product.id, destination_url: @product.url)
  end

  def click!(link, at, bot: false)
    LinkClick.create!(tracked_link: link, occurred_at: at, visitor_digest: Random.bytes(16), is_bot: bot, bot_reason: bot ? "known_agent" : nil)
  end

  def allocate(order) = Insights::Attribution.new(@workspace, now: @now).allocate(order)

  test "an order with a linked code goes 100% to its account" do
    code = @store.attribution_codes.create!(workspace: @workspace, social_account: @second_account, code: "BSKY10", kind: "discount")
    order = order!(codes: ["bsky10"])
    click!(link!(social_accounts(:studio_bluesky)), @now - 2.hours)
    allocate(order)
    allocation = AttributionAllocation.sole
    assert_equal ["code", @second_account.id, code.id, 1, 900], [allocation.attribution_method, allocation.social_account_id,
                                                                 allocation.attribution_code_id, allocation.share, allocation.net_allocated]
  end

  test "clicks share the line by age with the half-life; bot clicks and clicks outside the window do not count" do
    recent = link!(social_accounts(:studio_bluesky))
    older = link!(@second_account)
    click!(recent, @now - 1.hour)          # age 0 h at the order
    click!(older, @now - 49.hours)         # age 48 h: half the weight
    click!(older, @now - 2.hours, bot: true)
    click!(older, @now - 9.days)           # outside the 7-day window
    allocate(order!)
    shares = AttributionAllocation.order(share: :desc).pluck(:social_account_id, :share, :net_allocated)
    assert_equal [social_accounts(:studio_bluesky).id, @second_account.id], shares.map(&:first)
    assert_in_delta 2 / 3.0, shares[0][1], 1e-6
    assert_in_delta 1 / 3.0, shares[1][1], 1e-6
    assert_equal 1, AttributionAllocation.sum(:share)
    assert_in_delta 900, AttributionAllocation.sum(:net_allocated), 0.001
  end

  test "no clicks means unattributed; a recompute after a refund replaces the allocation" do
    order = order!
    allocate(order)
    assert_equal ["unattributed", nil, 900], AttributionAllocation.sole.then { |a| [a.attribution_method, a.social_account_id, a.net_allocated] }
    order.update!(status: "refunded", refunded_minor: 1000, fee_minor: 0)
    allocate(order)
    assert_equal 0, AttributionAllocation.sole.net_allocated
  end

  test "exchange rates come from the ECB feed and convert through EUR, up to 7 days stale" do
    xml = <<~XML
      <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
        <Cube><Cube time="2026-11-18"><Cube currency="USD" rate="1.1"/><Cube currency="JPY" rate="165"/></Cube></Cube>
      </gesmes:Envelope>
    XML
    server = Puma::Server.new(->(_env) { [200, { "content-type" => "text/xml" }, [xml]] }, nil, min_threads: 0, max_threads: 1, log_writer: Puma::LogWriter.null)
    server.add_tcp_listener("127.0.0.1", 0)
    server.run
    assert_equal 3, Insights::Fx.refresh!(http: loopback_http, url: "http://127.0.0.1:#{server.connected_ports.first}/feed.xml")
    server.stop(true)

    assert_in_delta 1000, Insights::Fx.convert(1100, "USD", "EUR", Date.new(2026, 11, 20)), 0.001
    assert_in_delta 1500, Insights::Fx.convert(1000, "USD", "JPY", Date.new(2026, 11, 18)), 0.001 # 10 USD -> 1500 JPY
    assert_nil Insights::Fx.convert(1000, "USD", "EUR", Date.new(2026, 11, 26)), "more than 7 days stale"
  end
end

#
# ============================================================================
# GLOSSARY: InsightsAttributionTest
# ============================================================================
#
# InsightsAttributionTest (this file)
#   order!(gross:, refunded:, fee:, codes:, at:)
#   link!(account)
#   click!(link, at, bot: false)
#   allocate(order)
#   test "an order with a linked code goes 100% to its account"
#   test "clicks share the line by age with the half-life; bot clicks and clicks outside the window do not
#      count"
#   test "no clicks means unattributed; a recompute after a refund replaces the allocation"
#   test "exchange rates come from the ECB feed and convert through EUR, up to 7 days stale"
