# frozen_string_literal: true

require "test_helper"

class RepostReviewTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  class MediaAddon < FakeSocialAddon
    def prepare_media(context:, media:, checkpoint:)
      SignalCraft::SocialPublisher::MediaResult.ready({ "asset_id" => media.asset_id })
    end
  end

  setup do
    use_fake_addon!("RepostReviewTest::MediaAddon")
    sign_in_as users(:bob)
  end

  test "confirmed images get a service badge and a later match requires destination approval" do
    image = original_asset("image", name: "posted.png")
    image.update!(state: "ready", media_kind: "image", content_type: "image/png", ready_at: Time.current)
    first = new_target(body: "Original caption")
    first.post.update_shared_media!([{ media_asset: image }], by: users(:bob))
    first.publish_now!(by: users(:bob))
    perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run }
    assert first.reload.published?, first.attributes.slice("state", "blocked_reason").inspect
    assert_equal [image.sha256.unpack1("H*")], PublishedFingerprint.confirmed.sole.media_hashes

    get media_assets_path
    assert_select "#media_asset_#{image.id} [aria-label='Already posted on'] [data-platform='bluesky']"

    copy = new_target(body: "A different caption")
    copy.post.update_shared_media!([{ media_asset: image }], by: users(:bob))
    assert_raises(PostTarget::ScheduleError) { copy.publish_now!(by: users(:bob)) }
    get edit_post_path(copy.post, target: copy.id)
    assert_select "h3", "Post again?"
    form = css_select("form[action='#{approve_repost_post_target_path(copy)}']").sole
    assert_select "a", text: "View earlier post"
    proof = form.at_css("input[name=review]")["value"]
    post form["action"], params: { review: proof }
    assert_response :redirect
    assert_nil copy.reload.scheduling_problem
    copy.edit_for_platform!(by: users(:bob), body: "Updated caption")
    assert_match(/Post again/, copy.scheduling_problem)
    post form["action"], params: { review: proof }
    assert_match(/changed/, flash[:alert])
  end

  test "normalized text, prior post URLs and visual neighbors all search local confirmed history" do
    original = original_asset("video", name: "posted.mp4", type: "video/mp4")
    original.update!(state: "ready", media_kind: "video", content_type: "video/mp4", ready_at: Time.current)
    first = new_target(body: "An original caption")
    first.post.update_shared_media!([{ media_asset: original }], by: users(:bob))
    first.publish_now!(by: users(:bob))
    perform_enqueued_jobs { Publishing::Dispatcher.new(owner: "test").run }
    assert first.reload.published?, first.attributes.slice("state", "blocked_reason").inspect
    get media_assets_path
    assert_select "#media_asset_#{original.id} [data-platform='bluesky']"
    assert Publishing::RepostReview.pending?(new_target(body: "  AN original   caption "))
    assert Publishing::RepostReview.pending?(new_target(body: "Look at #{first.remote_url}."))

    similar = original_asset("variant", name: "cropped.mp4", type: "video/mp4")
    similar.update!(state: "ready", media_kind: "video", content_type: "video/mp4", ready_at: Time.current)
    MediaFingerprint.create!(workspace: original.workspace, sha256: similar.sha256.unpack1("H*"), media_kind: "video",
                             descriptor: { "algorithm" => "orb-v1", "frames" => [] },
                             similar_hashes: [original.sha256.unpack1("H*")])
    get media_assets_path
    assert_select "#media_asset_#{similar.id} [aria-label='Possible repost on'] [data-platform='bluesky']"
    copy = new_target(body: "Different text")
    copy.post.update_shared_media!([{ media_asset: similar }], by: users(:bob))
    assert_equal [first.id], Publishing::RepostReview.find_matches(copy).map { |match| match.publish_attempt.post_target_id }
  end
end

# GLOSSARY: RepostReviewTest
#   MediaAddon            A fake addon whose media preparation succeeds at once.
#   prepare_media         Returns the asset as ready.
#   test cases            Local confirmation, icons, similarity, and stale approvals.
