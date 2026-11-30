# frozen_string_literal: true

require "test_helper"

# History, Calendar and Drafts pages (design specifications/05).
class HistoryCalendarDraftsTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.zone.parse("2026-10-21 12:00 UTC")
    sign_in_as users(:bob)
  end

  def published!(body, at: 1.hour.ago, url: "https://bsky.app/profile/x/post/1")
    target = new_target(body: body)
    target.update_columns(state: "published", published_at: at, remote_url: url, remote_post_id: "1")
    target
  end

  test "history lists outcomes with attempts and links to the service" do
    published!("Shipped it")
    failed = new_target(body: "Broken")
    failed.update_columns(state: "failed")
    get history_path
    assert_response :success
    assert_select "li.card", 2
    assert_select "a[href=?]", "https://bsky.app/profile/x/post/1", text: "View on service"

    get history_path(state: "failed")
    assert_select "li.card", 1
    assert_select ".preview-text", /Broken/
  end

  test "history never links to non-web URLs" do
    published!("Odd", url: "javascript:alert(1)")
    get history_path
    assert_select "a", text: "View on service", count: 0
  end

  test "the calendar shows a week of scheduled and published targets in the display timezone" do
    published!("Out already", at: Time.zone.parse("2026-10-20 15:00 UTC"))
    get calendar_path
    assert_response :success
    assert_select ".day", 7
    assert_select ".chip-item", /Out already/
    assert_select ".chip-item .time", "11:00" # America/Toronto, EDT

    get calendar_path(view: "month")
    assert_operator css_select(".day").size, :>=, 28
  end

  test "drafts list posts with targets that are not scheduled" do
    target = new_target(body: "Still writing")
    target.update_columns(state: "draft")
    get drafts_path
    assert_response :success
    assert_select ".preview-text", /Still writing/
    assert_select "a", text: "Continue editing"
  end
end

#
# ============================================================================
# GLOSSARY: HistoryCalendarDraftsTest
# ============================================================================
#
# HistoryCalendarDraftsTest (this file)
#   published!(body, at:, url:)
#   test "history lists outcomes with attempts and links to the service"
#   test "history never links to non-web URLs"
#   test "the calendar shows a week of scheduled and published targets in the display timezone"
#   test "drafts list posts with targets that are not scheduled"
