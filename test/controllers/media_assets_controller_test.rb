# frozen_string_literal: true

require "test_helper"

# Validated media previews (design specifications/02, Validation, previews and processing).
class MediaAssetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:bob)
    @bytes = Random.bytes(5000)
    @asset = original_asset(@bytes)
    @asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
  end

  test "serves a validated image inline with the verified type and safety headers" do
    get media_asset_path(@asset)
    assert_response :success
    assert_equal @bytes, response.body.b
    assert_equal "image/png", response.media_type
    assert_equal "nosniff", response.headers["X-Content-Type-Options"]
    assert_equal "sandbox", response.headers["Content-Security-Policy"]
    assert_match(/\Ainline/, response.headers["Content-Disposition"])
  end

  test "serves byte ranges from the library file" do
    get media_asset_path(@asset), headers: { "Range" => "bytes=1000-3099" }
    assert_response :partial_content
    assert_equal "bytes 1000-3099/5000", response.headers["Content-Range"]
    assert_equal @bytes.byteslice(1000, 2100), response.body.b

    get media_asset_path(@asset), headers: { "Range" => "bytes=-10" }
    assert_equal @bytes.byteslice(-10, 10), response.body.b
    get media_asset_path(@asset), headers: { "Range" => "bytes=9000-" }
    assert_response :range_not_satisfiable
  end

  test "a file missing from the library is not found" do
    File.delete(Media::Library.absolute(@asset.library_path))
    get media_asset_path(@asset)
    assert_response :not_found
  end

  test "range responses are capped" do
    response = Media::Preview.new(@asset).respond("bytes=0-", cap: 1024)
    assert_equal ["bytes 0-1023/5000", 1024], [response.range, response.length]
    assert_equal @bytes.byteslice(0, 1024), response.body.to_a.join.b
  end

  test "types outside the allowlist download as attachments" do
    @asset.update!(content_type: "application/json")
    get media_asset_path(@asset)
    assert_match(/\Aattachment/, response.headers["Content-Disposition"])
  end

  test "unvalidated uploads and other workspaces' media are not served" do
    raw = original_asset
    get media_asset_path(raw)
    assert_response :not_found

    @asset.update_columns(workspace_id: workspaces(:other).id)
    get media_asset_path(@asset)
    assert_response :not_found
  end

  test "the Media page lists uploads with their status" do
    raw = original_asset
    raw.update!(state: "rejected", rejection_code: "unsupported_media")
    get media_assets_path
    assert_response :success
    assert_select ".media-item", 2
    assert_select ".media-item", text: /This file type isn't supported/
    assert_select "img[src=?]", media_asset_path(@asset)
  end
end

#
# ============================================================================
# GLOSSARY: MediaAssetsControllerTest
# ============================================================================
#
# MediaAssetsControllerTest (this file)
#   test "serves a validated image inline with the verified type and safety headers"
#   test "serves byte ranges from the library file"
#   test "a file missing from the library is not found"
#   test "range responses are capped"
#   test "types outside the allowlist download as attachments"
#   test "unvalidated uploads and other workspaces' media are not served"
#   test "the Media page lists uploads with their status"
