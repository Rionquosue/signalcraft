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
end
