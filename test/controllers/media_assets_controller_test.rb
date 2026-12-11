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

  test "the library shows each original with its versions and the platforms they were made for (11-4)" do
    version = MediaAsset.create!(workspace: @asset.workspace, kind: "variant", source_asset: @asset, source_protection_declared: false,
                                 variant_key: "bsky", state: "ready", byte_size: 3, sha256: Digest::SHA256.digest("v"),
                                 content_type: "image/jpeg", media_kind: "image", ready_at: Time.current,
                                 library_path: library_file("photo_modified_jpg_10x10.jpg", "abc"))
    MediaAssetTarget.record!(version, "bluesky")
    get media_assets_path
    assert_select ".media-item .name", "photo.png"
    assert_select ".versions summary", "1 version"
    assert_select ".versions .badge", "Bluesky"
    assert_select ".media-item", /Not used/

    get media_assets_path(platform: "bluesky")
    assert_select ".media-item", 1
    get media_assets_path(state: "missing")
    assert_select ".media-item", 0
  end

  test "folders come from library paths and filter the grid (11-4)" do
    other = original_asset(Random.bytes(100), name: "food/tortilla.png")
    other.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    get media_assets_path
    assert_select ".folders a", text: "food"
    get media_assets_path(folder: "food")
    assert_select ".media-item .name", "tortilla.png"
    assert_select ".media-item", 1
  end

  test "removing from the workspace keeps the file; a file in use can't be removed (11-4)" do
    target = post_targets(:launch_bluesky)
    PostMedia.create!(workspace_id: target.workspace_id, post: target.post, media_asset: @asset, position: 0)
    delete media_asset_path(@asset)
    assert_match(/Remove it from the post first/, flash[:alert])

    PostMedia.where(media_asset: @asset).delete_all
    delete media_asset_path(@asset)
    assert @asset.reload.expired?
    assert Media::Library.absolute("photo.png").exist?
    get media_assets_path
    assert_select ".media-item", 0
  end

  test "owners can create folders and rename, move, trash and restore an original with its version" do
    sign_in_as users(:alice)
    version_path = library_file("photo_modified_jpg_10x10.jpg", "abc")
    version = MediaAsset.create!(workspace: @asset.workspace, kind: "variant", source_asset: @asset,
                                 source_protection_declared: false, variant_key: "bsky", state: "ready",
                                 byte_size: 3, sha256: Digest::SHA256.digest("abc"), media_kind: "image",
                                 content_type: "image/jpeg", library_path: version_path, ready_at: Time.current)

    post media_folders_path, params: { workspace_id: @asset.workspace_id, name: "Campaign" }
    assert_redirected_to media_assets_path(workspace_id: @asset.workspace_id, folder: "Campaign")
    follow_redirect!
    assert_select ".folders a", text: "Campaign"

    patch media_asset_file_path(@asset), params: { folder: "Campaign", name: "cover.png" }
    assert_response :see_other
    assert_equal "Campaign/cover.png", @asset.reload.library_path
    assert_equal "Campaign/cover_modified_jpg_10x10.jpg", version.reload.library_path
    assert_equal @bytes, Media::Library.absolute(@asset.library_path).binread
    assert_not Media::Library.absolute("photo.png").exist?

    delete media_asset_file_path(@asset)
    assert_response :see_other
    trashed_path = @asset.reload.library_path
    assert_match(%r{\A#{Media::LibraryFiles::TRASH}/}, trashed_path)
    assert @asset.expired?
    assert version.reload.expired?
    get media_asset_path(@asset)
    assert_response :not_found
    get media_assets_path(trash: "1")
    assert_select "button", text: "Restore"

    post restore_media_asset_path(@asset)
    assert_response :see_other
    assert_not Media::Library.absolute(trashed_path).exist?
    assert_equal "Campaign/cover.png", @asset.reload.library_path
    assert @asset.ready?
    assert version.reload.ready?
    get media_asset_path(@asset)
    assert_equal @bytes, response.body.b
  end

  test "file actions reject editor access, escaping paths, collisions and trashing referenced media" do
    patch media_asset_file_path(@asset), params: { name: "renamed.png", folder: "" }
    assert_match(/can't make that change/, flash[:alert])
    sign_in_as users(:alice)

    patch media_asset_file_path(@asset), params: { name: "renamed.png", folder: "../outside" }
    assert_match(/non-hidden name/, flash[:alert])
    File.symlink("/tmp", Media::Library.root.join("linked-folder"))
    patch media_asset_file_path(@asset), params: { name: "renamed.png", folder: "linked-folder" }
    assert_match(/Links to other folders/, flash[:alert])

    library_file("taken.png", "keep")
    patch media_asset_file_path(@asset), params: { name: "taken.png", folder: "" }
    assert_match(/already exists/, flash[:alert])
    assert_equal "keep", Media::Library.absolute("taken.png").binread

    target = post_targets(:launch_bluesky)
    PostMedia.create!(workspace_id: target.workspace_id, post: target.post, media_asset: @asset, position: 0)
    delete media_asset_file_path(@asset)
    assert_match(/posts or deliveries/, flash[:alert])
    assert_equal "photo.png", @asset.reload.library_path
    assert @asset.ready?
  end

  test "a file whose check failed can be tried again (11-5)" do
    failed = original_asset(Random.bytes(50), name: "broken.png")
    failed.update!(state: "failed")
    post retry_media_asset_path(failed)
    assert failed.reload.validating?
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
#   test "the library shows each original with its versions and the platforms they were made for (11-4)"
#   test "folders come from library paths and filter the grid (11-4)"
#   test "removing from the workspace keeps the file; a file in use can't be removed (11-4)"
#   test "owners can create folders and rename, move, trash and restore an original with its version"
#   test "file actions reject editor access, escaping paths, collisions and trashing referenced media"
#   test "a file whose check failed can be tried again (11-5)"
