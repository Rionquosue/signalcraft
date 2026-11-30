# frozen_string_literal: true

require "test_helper"

class Media::LibraryScanTest < ActiveSupport::TestCase
  def put(path, bytes = Random.bytes(500))
    file = Media::Library.root.join(path)
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(file, bytes)
    File.utime((Time.current - 2.minutes).to_time, (Time.current - 2.minutes).to_time, file)
    bytes
  end

  def scan = Media::LibraryScan.new.run

  test "new files in subfolders become originals in every workspace's index and are validated" do
    put "food/tortilla.png"
    put ".private/secret.png"
    put "food/.DS_Store"
    result = scan

    assets = MediaAsset.where(library_path: "food/tortilla.png")
    assert_equal Workspace.count, result.imported
    assert_equal Workspace.pluck(:id).sort, assets.pluck(:workspace_id).sort
    assert assets.all? { |asset| asset.validating? && asset.processing_requests.sole.metadata? }
    assert_equal ["food/tortilla.png"], MediaAsset.distinct.pluck(:library_path), "hidden files are skipped"
    assert_equal 0, scan.imported, "a second scan adds nothing"
  end

  test "a file named like a modified version is indexed against its source" do
    put "tortilla.png"
    scan
    source = MediaAsset.find_by!(workspace: workspaces(:studio), library_path: "tortilla.png")
    source.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    put "tortilla_modified_webp_1920x1080.webp"
    scan

    variant = source.variants.sole
    assert_equal ["ready", "image/webp", "tortilla_modified_webp_1920x1080.webp"],
                 [variant.state, variant.content_type, variant.library_path]
    assert_empty variant.targets
  end

  test "a missing file is marked, and found again when it moves" do
    asset = original_asset(bytes = Random.bytes(700), name: "clip.png")
    File.delete(Media::Library.absolute(asset.library_path))
    assert_equal 1, scan.missing
    assert asset.reload.missing?

    put "moved/clip.png", bytes
    assert_equal 1, scan.moved
    assert_equal ["moved/clip.png", false], [asset.reload.library_path, asset.missing?]
  end

  test "files still being written are left for the next scan" do
    File.binwrite(Media::Library.root.join("fresh.png"), "new")
    assert_equal 0, scan.imported
  end
end

#
# ============================================================================
# GLOSSARY: Media::LibraryScanTest
# ============================================================================
#
# Media::LibraryScanTest (this file)
#   put(path, bytes = Random.bytes(500)
#   scan
#   test "new files in subfolders become originals in every workspace's index and are validated"
#   test "a file named like a modified version is indexed against its source"
#   test "a missing file is marked, and found again when it moves"
#   test "files still being written are left for the next scan"
