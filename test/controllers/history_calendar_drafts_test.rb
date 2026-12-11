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

  test "the calendar shows a month with short previews and the selected day's publications" do
    body = "A long announcement for the October release"
    published!(body, at: Time.zone.parse("2026-10-21 02:00 UTC"))
    published!("Another day", at: Time.zone.parse("2026-10-22 15:00 UTC"))

    get calendar_path
    assert_response :success
    assert_select "select[name=month] option[selected]", "October 2026"
    assert_select ".calendar-weekday", 7
    assert_select ".day", 35
    assert_select '.day[data-date="2026-10-20"] .calendar-preview', "A long announceme..."
    assert_select "#calendar-posts", /No posts for this day/

    day = css_select('.day[data-date="2026-10-20"] .calendar-day-link').sole
    get day["href"].split("#").first
    assert_select '.day[data-date="2026-10-20"] a[aria-current=date]'
    assert_select "#calendar-posts .calendar-post", 1
    assert_select "#calendar-posts time", "22:00" # America/Toronto, EDT
    assert_select "#calendar-posts a", body

    form = css_select('form[data-controller="submit-on-change"]').sole
    assert_equal "change->submit-on-change#submit", form.at_css("select[name=month]")["data-action"]
    get form["action"], params: { month: "2026-11", workspace_id: form.at_css('input[name="workspace_id"]')["value"] }
    assert_select "select[name=month] option[selected]", "November 2026"
    assert_select "#calendar-posts-heading", "Sunday, 1 November 2026"
  end

  test "drafts list posts with targets that are not scheduled" do
    target = new_target(body: "Still writing")
    target.update_columns(state: "draft")
    get drafts_path
    assert_response :success
    assert_select ".draft-grid .draft-card textarea[readonly]", /Still writing/
    assert_select ".draft-carousel", count: 0
    assert_select "a", text: "Continue editing"
  end

  test "draft cards show shared and distinct platform attachments before the text box" do
    target = new_target(body: "A draft with attachments")
    first = original_asset("first", name: "cover.png")
    second = original_asset("second", name: "clip.mp4", type: "video/mp4")
    first.update!(state: "ready", media_kind: "image", content_type: "image/png", ready_at: Time.current)
    second.update!(state: "ready", media_kind: "video", content_type: "video/mp4", ready_at: Time.current)
    target.post.update_shared_media!([{ media_asset: first, alt_text: "Front cover" }], by: users(:alice))
    target.edit_for_platform!(by: users(:alice), media: [{ media_asset: first }, { media_asset: second }])

    get drafts_path
    assert_response :success
    assert_select ".draft-slide", count: 2
    assert_select ".draft-slide img[src=?][alt=?]", media_asset_path(first), "Front cover"
    assert_select ".draft-slide video[src=?][preload=none]", media_asset_path(second)
    assert_select ".draft-carousel + textarea[readonly]", /A draft with attachments/
  end

  test "archiving a settled post hides it from Drafts and its cancellations from History, and Undo restores it" do
    draft = new_target(body: "Old idea")
    cancelled = new_target(body: "Changed my mind")
    cancelled.update_columns(state: "cancelled")
    kept = published!("Out already")

    post archive_post_path(draft.post)
    assert_redirected_to drafts_path(workspace_id: draft.workspace_id)
    follow_redirect!
    assert_select ".banner", /Post archived/
    assert_select "form[action=?] button", restore_post_path(draft.post), text: "Undo"
    assert_select ".preview-text", text: /Old idea/, count: 0
    assert draft.reload.draft?, "draft publications stay drafts"

    post archive_post_path(cancelled.post)
    post archive_post_path(kept.post)
    get history_path
    assert_select ".preview-text", text: /Changed my mind/, count: 0
    assert_select ".preview-text", /Out already/

    post restore_post_path(draft.post)
    assert_redirected_to edit_post_path(draft.post)
    assert_nil draft.post.reload.archived_at
    assert_equal %w[post.archived post.restored],
                 AuditEvent.where(subject_id: draft.post_id).order(:occurred_at, :id).pluck(:action)
  end

  test "a post with a scheduled publication can't be archived, and an archived post is read-only" do
    scheduled = new_target(body: "Going out Friday")
    scheduled.update_columns(state: "scheduled", due_at: 1.day.from_now)
    post archive_post_path(scheduled.post)
    assert_redirected_to edit_post_path(scheduled.post)
    assert_nil scheduled.post.reload.archived_at

    draft = new_target(body: "Shelved")
    post archive_post_path(draft.post)
    patch autosave_post_path(draft.post), params: { body: "Edited", lock_version: draft.post.reload.lock_version }, as: :json
    assert_response :unprocessable_content
    assert_equal "Shelved", draft.post.reload.body
    get edit_post_path(draft.post)
    assert_select "form[action=?] button", restore_post_path(draft.post), text: "Restore"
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
#   test "the calendar shows a month with short previews and the selected day's publications"
#   test "drafts list posts with targets that are not scheduled"
#   test "draft cards show shared and distinct platform attachments before the text box"
#   test "archiving a settled post hides it from Drafts and its cancellations from History, and Undo restores it"
#   test "a post with a scheduled publication can't be archived, and an archived post is read-only"
