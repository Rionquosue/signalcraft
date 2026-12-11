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

  test "crop framing is editable per destination and can be reset to the original" do
    asset = original_asset(type: "video/mp4", name: "clip.mp4")
    asset.update!(state: "ready", content_type: "video/mp4", media_kind: "video", ready_at: Time.current,
                  metadata: { "width" => 1920, "height" => 1080 })
    @target.post.update_shared_media!([{ media_asset: asset }], by: users(:bob))
    key = Publishing::VideoCrop::KEY
    patch post_target_path(@target), params: { video_crop: { asset.id => { preset: "portrait", x: 90, y: 50 } } }
    assert_redirected_to edit_post_path(@target.post, target: @target.id)
    assert_equal({ "preset" => "portrait", "x" => 90, "y" => 50 }, @target.reload.provider_options.dig(key, asset.id))
    assert_nil @sibling.reload.provider_options[key]
    assert_match(/approve/, @target.scheduling_problem)
    assert_equal "pending", asset.processing_requests.sole.state

    get edit_post_path(@target.post, target: @target.id)
    assert_select 'details[data-controller="video-crop"] video[controls]'
    assert_select 'option[selected][value="portrait"]'

    patch post_target_path(@target), params: { video_crop: { asset.id => { preset: "portrait", x: 101, y: 50 } } }
    assert_match(/between 0 and 100/, flash[:alert])
    assert_equal 90, @target.reload.provider_options.dig(key, asset.id, "x")

    patch post_target_path(@target), params: { video_crop: { asset.id => { preset: "", x: 90, y: 50 } } }
    assert_nil @target.reload.provider_options[key]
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

  test "copying to a new draft keeps the text and media" do
    asset = original_asset(state: "uploaded")
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    @target.post.update_shared_media!([{ media_asset: asset, alt_text: "A cat" }], by: users(:bob))
    @target.reload.update!(state: "publishing")

    post copy_post_target_path(@target)
    copy = Post.order(:created_at).last
    assert_equal [[asset.id, "A cat"]], copy.post_media.map { |item| [item.media_asset_id, item.alt_text] }
    assert_equal @target.effective_body, copy.body
  end

  test "an unconfirmed publication offers Resolve, which asks what was found" do
    @target.update!(state: "needs_attention", attention_reason: "publication_unconfirmed")
    get root_path(workspace_id: @target.workspace_id)
    assert_select ".cardactions a[href=?]", resolve_post_target_path(@target), "Resolve…"
    assert_select ".cardactions button", text: "Edit for Bluesky", count: 0

    get resolve_post_target_path(@target)
    assert_response :success
    assert_select "h1", "Was it published?"
    assert_select "input[name=duplicate_risk][type=checkbox]"

    post resolve_post_target_path(@target), params: { outcome: "not_published", next: "publish_again" }
    assert_redirected_to resolve_post_target_path(@target)
    assert @target.reload.attention_publication_unconfirmed?, "nothing changes without the confirmation"

    post resolve_post_target_path(@target), params: { outcome: "published", remote_url: "https://bsky.app/profile/x/post/1" }
    assert @target.reload.published?
    assert_equal "https://bsky.app/profile/x/post/1", @target.remote_url

    get resolve_post_target_path(@target)
    assert_redirected_to root_path(workspace_id: @target.workspace_id)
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
    get crop_preview_post_target_path(target, asset_id: SecureRandom.uuid), as: :json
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

  test "dropping a card on another account previews a copy and only adds one when confirmed (11-3)" do
    daily_slots!(channel_queues(:studio_bluesky), "09:00")
    other = SocialAccount.create!(social_accounts(:studio_bluesky).attributes.except("id", "created_at", "updated_at")
                                    .merge("provider_account_id" => "did:plc:copy", "display_name" => "Copy target"))
    daily_slots!(other.reload.channel_queue, "10:00")
    before = PostTarget.count

    get copy_to_post_target_path(@target, account_id: other.id)
    assert_select "h1", "Add a copy for Copy target?"
    assert_equal before, PostTarget.count, "the preview changes nothing"

    post copy_to_post_target_path(@target), params: { account_id: other.id }
    copy = PostTarget.find_by!(social_account: other, post: @target.post)
    assert copy.scheduled?
    assert @target.reload.scheduled?, "the original stays"
  end

  test "rescheduling from the calendar makes only that target Fixed time (11-3)" do
    zone = @target.workspace.default_timezone
    day = (Time.current + 3.days).in_time_zone(zone).to_date
    get reschedule_post_target_path(@target, date: day.iso8601)
    assert_select "input[name=date][value=?]", day.iso8601

    post reschedule_post_target_path(@target), params: { date: day.iso8601, time: "10:15" }
    @target.reload
    assert @target.manual?
    assert_equal [day, "10:15"], [@target.due_at.in_time_zone(zone).to_date, @target.due_at.in_time_zone(zone).strftime("%H:%M")]
    assert_equal @sibling.due_at, @sibling.reload.due_at
  end
end

#
# ============================================================================
# GLOSSARY: PostTargetsControllerTest
# ============================================================================
#
# PostTargetsControllerTest (this file)
#   test "saving text for one platform changes only that target"
#   test "crop framing is editable per destination and can be reset to the original"
#   test "submitting the shared text unchanged keeps inheriting"
#   test "the platform tab marks edited text and offers reset to shared"
#   test "an in-flight target offers a copy instead of editing"
#   test "copying to a new draft keeps the text and media"
#   test "an unconfirmed publication offers Resolve, which asks what was found"
#   test "a missed fixed-time target can be published now"
#   test "targets in other workspaces are not found"
#   test "one platform's media can differ while the others keep the shared media and every target its slot"
#   test "dropping a card on another account previews a copy and only adds one when confirmed (11-3)"
#   test "rescheduling from the calendar makes only that target Fixed time (11-3)"
