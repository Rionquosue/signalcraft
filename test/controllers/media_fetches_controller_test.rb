# frozen_string_literal: true

require "test_helper"

# Signed provider fetches (design specifications/02, Signed provider fetches).
class MediaFetchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @bytes = Random.bytes(3000)
    @asset = original_asset(@bytes)
    @asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
  end

  def with_public_origin(url = "https://media.example.test", &block)
    with_settings(public_media_base_url: url, &block)
  end

  def token_of(url) = url.split("/fetch/").last

  test "a signed URL serves exactly one validated asset without a session, until it expires" do
    with_public_origin do
      url = SignedMediaUrl.issue!(@asset, expires_in: 10.minutes)
      assert url.start_with?("https://media.example.test/fetch/")
      refute_includes SignedMediaUrl.sole.attributes.values.map(&:to_s).join, token_of(url)

      get media_fetch_path(token_of(url)), headers: { "Range" => "bytes=0-99" }
      assert_response :partial_content
      assert_equal @bytes.byteslice(0, 100), response.body.b
      assert_equal ["nosniff", "private, no-store"], response.headers.values_at("X-Content-Type-Options", "Cache-Control")
      assert_equal 1, SignedMediaUrl.sole.fetch_count

      travel 11.minutes do
        get media_fetch_path(token_of(url))
        assert_response :not_found
      end
    end
  end

  test "revoked or unknown tokens are not served" do
    with_public_origin do
      url = SignedMediaUrl.issue!(@asset)
      SignedMediaUrl.sole.revoke!
      get media_fetch_path(token_of(url))
      assert_response :not_found
      get media_fetch_path("x" * 43)
      assert_response :not_found
    end
  end

  test "no URLs without a public media origin, and fetch-only providers are blocked then" do
    assert_raises(ArgumentError) { SignedMediaUrl.issue!(@asset) }
    use_fake_addon!
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "media_fetch_by_url" => true }))
    target = new_target
    target.post.update_shared_media!([{ media_asset: @asset }], by: users(:bob))
    assert_equal "fetch_url_unavailable", Publishing::Readiness.blocked_reason(target.reload)
  end

  test "expired URLs are cleaned up a week later" do
    with_public_origin { SignedMediaUrl.issue!(@asset, expires_in: 1.minute) }
    assert_equal 0, SignedMediaUrl.cleanup!(now: 6.days.from_now)
    assert_equal 1, SignedMediaUrl.cleanup!(now: 8.days.from_now)
  end
end

#
# ============================================================================
# GLOSSARY: MediaFetchesControllerTest
# ============================================================================
#
# MediaFetchesControllerTest (this file)
#   with_public_origin(url, &block)
#   token_of(url)
#   test "a signed URL serves exactly one validated asset without a session, until it expires"
#   test "revoked or unknown tokens are not served"
#   test "no URLs without a public media origin, and fetch-only providers are blocked then"
#   test "expired URLs are cleaned up a week later"
