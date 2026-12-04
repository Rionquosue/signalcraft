# frozen_string_literal: true

require "test_helper"

# The composer (design specifications/05, Composer and independent publishing times;
# UI acceptance scenarios 1, 2, 11 and 12).
class PostsControllerTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 10, 23, 12, 0)

  setup do
    travel_to NOW
    daily_slots!(channel_queues(:studio_bluesky), "09:00")
    @second = SocialAccount.create!(workspace: workspaces(:studio), plugin_id: "bluesky",
                                    plugin_app_registration: plugin_app_registrations(:bsky),
                                    provider_account_id: "did:plc:second", display_name: "Second",
                                    credentials: "{}", connection_status: "connected")
    sign_in_as users(:bob)
  end

  def create_post(accounts = [social_accounts(:studio_bluesky), @second], body: "Shared launch text")
    before = Post.ids
    post posts_path, params: { workspace_id: workspaces(:studio).id, account_ids: accounts.map(&:id),
                               post: { body: body } }
    Post.where.not(id: before).sole
  end

  def targets_of(post_record)
    [post_record.post_targets.find_by!(social_account: social_accounts(:studio_bluesky)),
     post_record.post_targets.find_by!(social_account: @second)]
  end

  def schedule(post_record, rows, commit: "schedule", **extra)
    patch post_path(post_record), params: { post: { body: post_record.body }, schedule: rows, commit_action: commit,
                                            **extra }
  end

  test "the composer lists the workspace's accounts" do
    get new_post_path(workspace_id: workspaces(:studio).id)
    assert_response :success
    assert_select "input[name='account_ids[]']", 2
  end

  test "creating a post makes one draft target per selected account" do
    record = create_post
    assert_redirected_to edit_post_path(record)
    assert_equal 2, record.post_targets.count
    assert record.post_targets.all?(&:draft?)

    follow_redirect!
    assert_select ".tab", 2
    assert_select "table.schedule tbody tr", 2
  end

  test "each account is scheduled independently from one draft" do
    record = create_post
    queued, fixed = targets_of(record)

    schedule(record, { queued.id => { mode: "queue" },
                       fixed.id => { mode: "manual", local_at: "2026-10-24T12:30", timezone: "America/Toronto" } })

    assert_redirected_to root_path(workspace_id: record.workspace_id)
    assert queued.reload.scheduled?
    assert_equal Time.utc(2026, 10, 23, 13, 0), queued.due_at
    assert_equal Time.utc(2026, 10, 24, 16, 30), fixed.reload.due_at
    assert_equal 1, Post.count - posts.count # one shared draft, not one per account
  end

  test "one invalid row stops the combined action and offers ready targets only" do
    record = create_post
    good, bad = targets_of(record)

    schedule(record, { good.id => { mode: "queue" },
                       bad.id => { mode: "manual", local_at: "2027-03-14T02:30", timezone: "America/Toronto" } })

    assert_response :unprocessable_content
    assert_select "tr.invalid .error-text", /does not exist/
    assert_select "button[value=schedule_ready]", "Schedule 1 ready only"
    assert good.reload.draft?

    schedule(record, { good.id => { mode: "queue" },
                       bad.id => { mode: "manual", local_at: "2027-03-14T02:30", timezone: "America/Toronto" } },
             commit: "schedule_ready")
    assert good.reload.scheduled?
    assert bad.reload.draft?
  end

  test "a repeated wall time asks which occurrence is meant" do
    record = create_post([social_accounts(:studio_bluesky)])
    target = record.post_targets.sole
    row = { mode: "manual", local_at: "2026-11-01T01:30", timezone: "America/Toronto" }

    schedule(record, { target.id => row })
    assert_response :unprocessable_content
    assert_select "select[name='schedule[#{target.id}][utc_offset]'] option", 2

    schedule(record, { target.id => row.merge(utc_offset: "-18000") })
    assert_equal Time.utc(2026, 11, 1, 6, 30), target.reload.due_at
  end

  test "publishing now asks for confirmation and names the accounts" do
    record = create_post
    now_target, later = targets_of(record)
    rows = { now_target.id => { mode: "now" }, later.id => { mode: "queue" } }

    schedule(record, rows)
    assert_response :unprocessable_content
    assert_select ".confirm", /Studio.*will publish now/m
    assert now_target.reload.draft?

    assert_enqueued_with(job: DispatchJob) { schedule(record, rows, confirmed_now: "1") }
    assert now_target.reload.now?
    assert now_target.scheduled?
    assert later.reload.scheduled?
  end

  test "text-only posts cannot be scheduled to providers that require media" do
    plugin = plugins(:bluesky)
    plugin.update!(manifest: plugin.manifest.merge("capabilities" => { "requires_media" => true }))
    record = create_post([social_accounts(:studio_bluesky)])

    schedule(record, { record.post_targets.sole.id => { mode: "queue" } })

    assert_response :unprocessable_content
    assert_select ".error-text", "Needs a photo or video"
  end

  test "saving a draft keeps the chosen mode and time without scheduling" do
    record = create_post([social_accounts(:studio_bluesky)])
    target = record.post_targets.sole

    schedule(record, { target.id => { mode: "manual", local_at: "2026-10-30T10:00", timezone: "America/Toronto" } },
             commit: "draft")

    target.reload
    assert target.draft?
    assert target.manual?
    assert_equal Time.utc(2026, 10, 30, 10, 0), target.scheduled_local_at
  end

  test "editing the shared text reaches only targets without their own text" do
    record = create_post
    own, inheriting = targets_of(record)
    own.edit_for_platform!(by: users(:bob), body: "Own words")

    patch post_path(record), params: { post: { body: "New shared text" }, commit_action: "draft" }

    assert_equal "Own words", own.reload.effective_body
    assert_equal "New shared text", inheriting.reload.effective_body
  end

  test "viewers cannot compose" do
    viewer = User.create!(email: "viewer@example.com", display_name: "Viewer", password: ActiveSupport::TestCase::PASSWORD)
    Membership.create!(workspace: workspaces(:studio), user: viewer, role: "viewer")
    sign_in_as viewer

    get new_post_path(workspace_id: workspaces(:studio).id)
    assert_redirected_to root_path
    assert_no_difference -> { Post.count } do
    before = Post.ids
      post posts_path, params: { workspace_id: workspaces(:studio).id, account_ids: [@second.id] }
    end
  end

  test "posts in other workspaces are not found" do
    other = Post.create!(workspace: workspaces(:other), body: "Private")
    get edit_post_path(other)
    assert_response :not_found
  end
  def ready_asset(name)
    asset = original_asset
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current,
                  original_filename: name)
    asset
  end

  test "shared media is attached in the chosen order with alt text" do
    first, second, unused = ready_asset("a.png"), ready_asset("b.png"), ready_asset("c.png")
    foreign = original_asset
    foreign.update_columns(workspace_id: workspaces(:other).id)
    record = create_post([social_accounts(:studio_bluesky)])
    get edit_post_path(record)
    assert_select "#shared-media .media-item", 3

    patch post_path(record), params: { commit_action: "draft", media: {
      first.id => { selected: "1", position: "2", alt_text: "Second" },
      second.id => { selected: "1", position: "1", alt_text: " " },
      unused.id => { selected: "0", position: "3" },
      foreign.id => { selected: "1", position: "4" }
    } }

    record.reload
    assert_equal [[second.id, nil], [first.id, "Second"]], record.post_media.map { |m| [m.media_asset_id, m.alt_text] }
    assert_equal 2, record.revision
    assert_equal [second.id, first.id], record.post_targets.sole.effective_media.map(&:media_asset_id)
  end

  test "media satisfies providers that require it" do
    plugin = plugins(:bluesky)
    plugin.update!(manifest: plugin.manifest.merge("capabilities" => { "requires_media" => true }))
    record = create_post([social_accounts(:studio_bluesky)])
    asset = ready_asset("a.png")
    record.update_shared_media!([{ media_asset: asset }], by: users(:bob))

    schedule(record, { record.post_targets.sole.id => { mode: "queue" } })
    assert record.post_targets.sole.reload.scheduled?
  end

  test "autosave saves the shared text and refuses a stale version (11-2)" do
    record = create_post
    version = record.reload.lock_version
    patch autosave_post_path(record), params: { body: "Autosaved", lock_version: version }, as: :json
    assert_response :success
    assert_equal "Autosaved", record.reload.body
    assert_equal record.lock_version, response.parsed_body["lock_version"]

    patch autosave_post_path(record), params: { body: "Stale", lock_version: version }, as: :json
    assert_response :conflict
    assert_equal ["conflict", "Autosaved"], response.parsed_body.values_at("error", "body")
    assert_equal "Autosaved", record.reload.body
  end

  test "autosave of one platform's text changes only that target (11-2)" do
    record = create_post
    bluesky, second = targets_of(record)
    patch post_target_path(bluesky), params: { post_target: { body: "Only here" }, lock_version: bluesky.lock_version }, as: :json
    assert_response :success
    assert_equal ["Only here", "Shared launch text"], [bluesky.reload.effective_body, second.reload.effective_body]

    patch post_target_path(bluesky), params: { post_target: { body: "Old tab" }, lock_version: 0 }, as: :json
    assert_response :conflict
  end

  test "the schedule table offers one time for every account (11-2)" do
    record = create_post
    get edit_post_path(record)
    assert_select "[data-controller=schedule-all] button", "Use this time for all"
    assert_select "tr[data-schedule-row]", 2
    assert_select "[data-controller=autosave] textarea[data-autosave-target=field]", 2
  end

  test "Use in new post brings the chosen media into the new draft (11-4)" do
    asset = original_asset
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    get new_post_path(workspace_id: workspaces(:studio).id, media_ids: [asset.id])
    assert_select "input[name='media_ids[]'][value=?]", asset.id

    post posts_path, params: { workspace_id: workspaces(:studio).id, account_ids: [social_accounts(:studio_bluesky).id],
                               media_ids: [asset.id], post: { body: "With a photo" } }
    assert_equal [asset], Post.find_by!(body: "With a photo").post_media.map(&:media_asset)
  end


  test "the New post page's first autosave creates the draft, which the form then completes (11-2)" do
    before = Post.count
    post posts_path(workspace_id: workspaces(:studio).id), params: { body: "Typed before choosing", lock_version: 0 }, as: :json
    assert_response :created
    draft = Post.find(response.parsed_body["post_id"])
    assert_equal autosave_post_path(draft), response.parsed_body["autosave_url"]
    get drafts_path
    assert_select "main", /Typed before choosing/

    post posts_path, params: { workspace_id: workspaces(:studio).id, post_id: draft.id,
                               account_ids: [social_accounts(:studio_bluesky).id], post: { body: "Typed and finished" } }
    assert_equal before + 1, Post.count, "no second post"
    assert_equal ["Typed and finished", 1], [draft.reload.body, draft.post_targets.count]
  end

end

#
# ============================================================================
# GLOSSARY: PostsControllerTest
# ============================================================================
#
# PostsControllerTest (this file)
#   NOW
#   create_post(accounts)
#   targets_of(post_record)
#   schedule(post_record, rows, commit:, **extra)
#   test "the composer lists the workspace's accounts"
#   test "creating a post makes one draft target per selected account"
#   test "each account is scheduled independently from one draft"
#   test "one invalid row stops the combined action and offers ready targets only"
#   test "a repeated wall time asks which occurrence is meant"
#   test "publishing now asks for confirmation and names the accounts"
#   test "text-only posts cannot be scheduled to providers that require media"
#   test "saving a draft keeps the chosen mode and time without scheduling"
#   test "editing the shared text reaches only targets without their own text"
#   test "viewers cannot compose"
#   test "posts in other workspaces are not found"
#   ready_asset(name)
#   test "shared media is attached in the chosen order with alt text"
#   test "media satisfies providers that require it"
#   test "autosave saves the shared text and refuses a stale version (11-2)"
#   test "autosave of one platform's text changes only that target (11-2)"
#   test "the schedule table offers one time for every account (11-2)"
#   test "Use in new post brings the chosen media into the new draft (11-4)"
#   test "the New post page's first autosave creates the draft, which the form then completes (11-2)"
