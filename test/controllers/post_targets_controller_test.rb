# frozen_string_literal: true

require "test_helper"

# Editing one platform's copy (design specifications/05, Editing a queued post for one platform).
class PostTargetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @target = post_targets(:launch_bluesky)
    @sibling = post_targets(:launch_bluesky_again)
    sign_in_as users(:bob)
  end

  test "saving text for one platform changes only that target" do
    due_at = @target.due_at

    patch post_target_path(@target), params: { post_target: { body: "Short copy" } }

    assert_redirected_to edit_post_path(@target.post, target: @target.id)
    assert_equal "Short copy", @target.reload.body_override
    assert_equal due_at, @target.due_at
    assert_nil @sibling.reload.body_override
  end

  test "submitting the shared text unchanged keeps inheriting" do
    patch post_target_path(@target), params: { post_target: { body: @target.post.body } }
    assert_not @target.reload.body_overridden?
    assert_equal 1, @target.revision
  end

  test "the platform tab marks edited text and offers reset to shared" do
    @target.edit_for_platform!(by: users(:bob), body: "Own")
    get edit_post_path(@target.post, target: @target.id)
    assert_select ".platform .badge", "Edited for Bluesky"
    assert_select "form[action='#{body_post_target_path(@target)}']"

    delete body_post_target_path(@target)
    assert_not @target.reload.body_overridden?
  end

  test "an in-flight target offers a copy instead of editing" do
    @target.update!(state: "publishing")
    get edit_post_path(@target.post, target: @target.id)
    assert_select ".platform textarea", 0
    assert_select ".platform button", "Copy to new draft"

    patch post_target_path(@target), params: { post_target: { body: "Too late" } }
    assert_nil @target.reload.body_override

    assert_difference -> { Post.count } do
      post copy_post_target_path(@target)
    end
    assert @target.reload.publishing?
  end

  test "a missed fixed-time target can be published now" do
    @target.update!(state: "needs_attention", attention_reason: "schedule_missed")
    use_fake_addon!

    assert_enqueued_with(job: DispatchJob) { post publish_now_post_target_path(@target) }
    assert @target.reload.scheduled?
    assert @target.now?
  end

  test "targets in other workspaces are not found" do
    sign_in_as users(:alice)
    other_post = Post.create!(workspace: workspaces(:other), body: "x")
    registration = plugin_app_registrations(:bsky)
    account = SocialAccount.create!(workspace: workspaces(:other), plugin_id: "bluesky", plugin_app_registration: registration,
                                    provider_account_id: "did:plc:x", display_name: "X", credentials: "{}",
                                    connection_status: "connected")
    target = PostTarget.create!(workspace: workspaces(:other), post: other_post, social_account: account, mode: "queue",
                                state: "draft")
    patch post_target_path(target), params: { post_target: { body: "nope" } }
    assert_response :not_found
  end
  test "one platform's media can differ while the others keep the shared media and every target its slot" do
    asset = lambda do |name|
      original_asset.tap { |a| a.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current, original_filename: name) }
    end
    shared = asset.call("shared.png")
    own = asset.call("own.png")
    daily_slots!(channel_queues(:studio_bluesky), "09:00")
    first = new_target(body: "Shared")
    second = PostTarget.create!(workspace: first.workspace, post: first.post, social_account: first.social_account, occurrence: 2,
                                mode: "queue", state: "draft", creator: users(:alice))
    first.post.update_shared_media!([{ media_asset: shared }], by: users(:bob))
    first.reload.schedule!(by: users(:alice), mode: "queue")
    due_before = first.reload.due_at

    patch post_target_path(first), params: { post_target: { body: "Only here" },
                                             target_media: { own.id => { selected: "1", position: "1", alt_text: "Own" },
                                                             shared.id => { selected: "0" } } }
    first.reload
    assert first.media_overridden?
    assert_equal [[own.id, "Own"]], first.effective_media.map { |m| [m.media_asset_id, m.alt_text] }
    assert_equal "Only here", first.effective_body
    assert_equal due_before, first.due_at
    assert_equal [shared.id], second.reload.effective_media.map(&:media_asset_id)

    delete media_post_target_path(first)
    assert_equal [shared.id], first.reload.effective_media.map(&:media_asset_id)
  end
end

#
# ============================================================================
# GLOSSARY: PostTargetsControllerTest
# ============================================================================
#
# PostTargetsControllerTest (this file)
#   test "saving text for one platform changes only that target"
#   test "submitting the shared text unchanged keeps inheriting"
#   test "the platform tab marks edited text and offers reset to shared"
#   test "an in-flight target offers a copy instead of editing"
#   test "a missed fixed-time target can be published now"
#   test "targets in other workspaces are not found"
#   test "one platform's media can differ while the others keep the shared media and every target its slot"
