# frozen_string_literal: true

require "test_helper"

class ConversionAccessTest < ActionDispatch::IntegrationTest
  test "conversion-only members see rounded rates without raw clicks, orders, or revenue" do
    workspace = workspaces(:studio)
    account = social_accounts(:studio_bluesky)
    group = workspace.access_groups.create!(name: "Conversion viewers", rules: [
      { "permission" => "view_conversions", "effect" => "allow", "account_id" => account.id },
      { "permission" => "view_insights", "effect" => "allow", "account_id" => nil }
    ])
    member = memberships(:bob_studio)
    member.update!(group_managed: true)
    member.access_group_assignments.create!(workspace: workspace, access_group: group)
    install_addon!("itch_io")
    store = StoreAccount.create!(workspace: workspace, plugin_id: "itch_io", provider_store_id: "conversion-store",
                                 display_name: "Conversion Store", credentials: "{}", connection_status: "connected")
    product = store.store_products.create!(workspace: workspace, provider_product_id: "game", name: "Game")
    link = TrackedLink.create!(workspace: workspace, social_account: account, store_product_id: product.id,
                               destination_url: "https://shop.example.com/game")
    connection = TrackedLink.connection
    connection.execute("INSERT INTO link_click_daily (tracked_link_id, day, human_clicks) VALUES (#{connection.quote(link.id)}, CURRENT_DATE, 125)")
    5.times do |index|
      order = store.store_orders.create!(workspace: workspace, provider_order_id: "test-#{index}",
                                         ordered_at: 1.day.ago, status: "completed", currency: "USD", gross_minor: 1234, fee_minor: 0, fee_estimated: false)
      order.store_order_items.create!(store_product: product, quantity: 1, gross_minor: 1234)
      AttributionAllocation.create!(workspace: workspace, store_order: order, store_product_id: product.id,
                                    social_account: account, tracked_link: link, model_version: Insights::Attribution::MODEL_VERSION,
                                    attribution_method: "click_share", share: 1, currency: "USD", net_allocated: 1234)
    end

    sign_in_as users(:bob)
    get insights_path(workspace_id: workspace.id)
    assert_response :success
    assert_select "dt", account.display_name
    assert_select "dd", "4%"
    refute_includes response.body, "Revenue by source"
    refute_includes response.body, "Link clicks (tracked)"
    refute_includes response.body, "Conversion Store"
    connection.execute("UPDATE link_click_daily SET human_clicks = 99 WHERE tracked_link_id = #{connection.quote(link.id)}")
    get insights_path(workspace_id: workspace.id)
    assert_select "dd", "Not enough data"
  end
end

#
# ============================================================================
# GLOSSARY: ConversionAccessTest
# ============================================================================
#
# ConversionAccessTest (this file)
#   test "conversion-only members see rounded rates without raw clicks, orders, or revenue"
