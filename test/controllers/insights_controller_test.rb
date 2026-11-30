# frozen_string_literal: true

require "test_helper"

class InsightsControllerTest < ActionDispatch::IntegrationTest
  setup do
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "metrics" => %w[likes replies quotes] }))
    sign_in_as users(:bob)
  end

  test "shows the latest metric per key with the provider's names, not reported instead of zero, and tracked clicks" do
    target = new_target(body: "Measured")
    target.update_columns(state: "published", published_at: 2.days.ago, remote_post_id: "r1")
    PostMetricSnapshot.create!(post_target: target, metric_key: "likes", captured_at: 1.day.ago, value: 3, provider_name: "likeCount")
    PostMetricSnapshot.create!(post_target: target, metric_key: "likes", captured_at: 1.hour.ago, value: 8, provider_name: "likeCount")
    link = TrackedLink.create!(workspace: target.workspace, social_account: target.social_account, post_target: target,
                               destination_url: "https://shop.example.com/x")
    LinkClick.connection.execute("INSERT INTO link_click_daily (tracked_link_id, day, human_clicks, unique_visitors, bot_clicks) VALUES (#{LinkClick.connection.quote(link.id)}, CURRENT_DATE, 4, 3, 9)")

    get insights_path
    assert_response :success
    row = css_select("#insights_post_target_#{target.id}").first
    assert_includes row.text, "likeCount"
    assert_match(/likeCount\s*8/, row.text.squish)
    assert_match(/Quotes\s*not reported/, row.text.squish)
    assert_match(/Link clicks \(tracked\)\s*4/, row.text.squish)
  end
  test "revenue by source shows attributed revenue, costs and the not-enough-data mark" do
    install_addon!("itch_io")
    workspace = workspaces(:studio)
    store = StoreAccount.create!(workspace: workspace, plugin_id: "itch_io", provider_store_id: "s1", display_name: "Store",
                                 credentials: "{}", connection_status: "connected")
    product = store.store_products.create!(workspace: workspace, provider_product_id: "g1", name: "Game")
    order = store.store_orders.create!(workspace: workspace, provider_order_id: "o1", ordered_at: 1.day.ago, status: "completed",
                                       currency: "USD", gross_minor: 2000, fee_minor: 200, fee_estimated: true)
    order.store_order_items.create!(store_product: product, quantity: 1, gross_minor: 2000)
    code = store.attribution_codes.create!(workspace: workspace, social_account: social_accounts(:studio_bluesky), code: "X1", kind: "discount")
    order.update!(codes: ["X1"])
    Insights::Attribution.new(workspace).allocate(order)
    CostEntry.create!(workspace: workspace, social_account: social_accounts(:studio_bluesky), period_start: Date.current.beginning_of_month,
                      amount_minor: 500, currency: "USD")
    assert code

    get insights_path
    assert_response :success
    table = css_select("table.revenue").last.text.squish
    assert_match(/18\.00 USD/, table)
    assert_match(/5\.00 USD/, table)
    assert_match(/13\.00 USD/, table)
    assert_select ".badge", text: "Not enough data"
  end

  test "owners add monthly costs" do
    sign_in_as users(:alice)
    post insights_costs_path, params: { workspace_id: workspaces(:studio).id, scope: "account:#{social_accounts(:studio_bluesky).id}",
                                        month: "2026-11", amount: "12.50", currency: "usd", note: "Boost" }
    entry = CostEntry.sole
    assert_equal [1250, "USD", Date.new(2026, 11, 1), social_accounts(:studio_bluesky)], [entry.amount_minor, entry.currency, entry.period_start, entry.social_account]
  end
end

#
# ============================================================================
# GLOSSARY: InsightsControllerTest
# ============================================================================
#
# InsightsControllerTest (this file)
#   test "shows the latest metric per key with the provider's names, not reported instead of zero, and tracked
#      clicks"
#   test "revenue by source shows attributed revenue, costs and the not-enough-data mark"
#   test "owners add monthly costs"
