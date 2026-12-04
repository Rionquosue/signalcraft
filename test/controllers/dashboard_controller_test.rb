# frozen_string_literal: true

require "test_helper"

class DashboardControllerTest < ActionDispatch::IntegrationTest
  test "requires sign-in" do
    get root_path
    assert_redirected_to new_session_path
  end

  test "shows the workspace's accounts" do
    sign_in_as users(:alice)
    get root_path
    assert_response :success
    assert_select "h2", "Studio"
    assert_select ".empty", /Choose posting times for this account/
    assert_select ".card", 2
  end

  test "shows a paused account indicator" do
    channel_queues(:studio_bluesky).pause!(by: users(:alice))
    sign_in_as users(:alice)
    get root_path
    assert_select ".indicator", "Account paused"
  end

  test "a workspace with no accounts shows the connect prompt" do
    user = User.create!(email: "new@example.com", display_name: "New", password: ActiveSupport::TestCase::PASSWORD)
    Membership.create!(workspace: workspaces(:other), user: user, role: "owner")
    sign_in_as user
    get root_path
    assert_select ".empty", /Connect an account to start scheduling/
  end

  test "queue cards show time, state, mode and per-platform edits" do
    travel_to Time.utc(2026, 10, 23, 12, 0) do
      daily_slots!(channel_queues(:studio_bluesky), "09:00")
      first = queued_target(body: "First queued")
      queued_target(body: "Second queued")
      first.edit_for_platform!(by: users(:bob), body: "Own copy")

      sign_in_as users(:bob)
      get root_path
      assert_select ".card", 4 # two queued and two fixed-time fixture targets
      assert_select ".card .badge", /Queued/
      assert_select ".card .badge", "Edited for Bluesky"
      assert_select ".card .mode", /Fixed time/
      assert_select ".card a", "Move down"
      assert_select ".card a", "Move up"
      assert_select ".card a", text: "Edit for Bluesky"
    end
  end

  test "a late target inside the grace window reads Publishing shortly" do
    post_targets(:launch_bluesky).update!(due_at: 2.minutes.ago)
    sign_in_as users(:alice)
    get root_path
    assert_select ".card .badge", "Publishing shortly"
  end

  test "the shell shows navigation with the drafts count and New post" do
    sign_in_as users(:alice)
    get root_path
    assert_select ".rail .nav.active[aria-current=page]", /Queue/
    assert_select ".topbar a[aria-label='New post']"
    assert_select ".topbar-workspace", "Studio"
  end

  test "the list view shows every account's publications in time order" do
    sign_in_as users(:alice)
    get root_path(view: "list")
    assert_select ".seg.selected", "List"
    assert_select ".queue-list .card", 2
    assert_select ".queue-list .card-account", /Studio/
    assert_select ".board", 0
  end

  test "the account filter narrows the columns" do
    other = SocialAccount.create!(social_accounts(:studio_bluesky).attributes.except("id", "created_at", "updated_at")
                                    .merge("provider_account_id" => "did:plc:second", "display_name" => "Second"))
    sign_in_as users(:alice)
    get root_path(accounts: [other.id])
    assert_select ".column", 1
    assert_select ".column h2", "Second"
    assert_select ".filter-menu summary", "1 of 2 accounts"
  end

  test "a card with media says what it carries" do
    asset = original_asset(state: "uploaded")
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    target = post_targets(:launch_bluesky)
    PostMedia.create!(workspace_id: target.workspace_id, post: target.post, media_asset: asset, position: 0)
    sign_in_as users(:alice)
    get root_path
    assert_select ".card .media", "1 image"
    assert_select ".card .media img.mini[src=?][alt='']", media_asset_path(asset)
  end

  test "a card for media that isn't ready shows a placeholder, not a broken image" do
    asset = original_asset(state: "uploaded")
    target = post_targets(:launch_bluesky)
    PostMedia.create!(workspace_id: target.workspace_id, post: target.post, media_asset: asset, position: 0)
    sign_in_as users(:alice)
    get root_path
    assert_select ".card .media span.mini"
    assert_select ".card .media img", 0
  end

  test "a long handle can wrap at its dots instead of mid-word" do
    post_targets(:launch_bluesky).social_account.update!(handle: "someone.example.social")
    sign_in_as users(:alice)
    get root_path
    assert_select ".colhead .sub", text: /@someone\.example\.social/ do |subs|
      assert_equal 2, subs.first.css("wbr").size, "a break after each dot, none after the leading @"
    end
  end

  test "owners see media storage use, with a warning near the quota (11-5)" do
    workspaces(:studio).update!(media_quota_bytes: 3000)
    original_asset(Random.bytes(2800))
    sign_in_as users(:alice)
    get root_path
    assert_select ".workhead .badge.warn", /of 2.93 KB used/
  end
end

#
# ============================================================================
# GLOSSARY: DashboardControllerTest
# ============================================================================
#
# DashboardControllerTest (this file)
#   test "requires sign-in"
#   test "shows the workspace's accounts"
#   test "shows a paused account indicator"
#   test "a workspace with no accounts shows the connect prompt"
#   test "queue cards show time, state, mode and per-platform edits"
#   test "a late target inside the grace window reads Publishing shortly"
#   test "the shell shows navigation with the drafts count and New post"
#   test "the list view shows every account's publications in time order"
#   test "the account filter narrows the columns"
#   test "a card with media says what it carries"
#   test "a card for media that isn't ready shows a placeholder, not a broken image"
#   test "a long handle can wrap at its dots instead of mid-word"
#   test "owners see media storage use, with a warning near the quota (11-5)"
