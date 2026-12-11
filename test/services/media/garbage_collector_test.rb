# frozen_string_literal: true

require "test_helper"

class Media::GarbageCollectorTest < ActiveSupport::TestCase
  def ready(asset)
    asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    asset
  end

  def variant_of(source, name)
    MediaAsset.create!(workspace: source.workspace, kind: "variant", source_asset: source, source_protection_declared: false,
                       variant_key: name, state: "ready", byte_size: 3, sha256: Digest::SHA256.digest(name),
                       content_type: "image/jpeg", media_kind: "image", ready_at: Time.current,
                       library_path: library_file("#{name}.jpg", "abc"))
  end

  test "unused entries are marked after 7 days and deleted 7 days later; versions' files go, originals' stay" do
    original = ready(original_asset(name: "old.png"))
    version = variant_of(original, "old_modified_jpg_10x10")
    travel 8.days
    result = Media::GarbageCollector.new.run
    assert_equal 1, result.marked, "the version first; the original still has a version"
    assert version.reload.gc_marked_at

    travel 8.days
    Media::GarbageCollector.new.run
    refute MediaAsset.exists?(version.id)
    refute Media::Library.absolute("old_modified_jpg_10x10.jpg").exist?, "an unused version's file is removed"

    travel 8.days
    Media::GarbageCollector.new.run
    travel 8.days
    Media::GarbageCollector.new.run
    assert original.reload.expired?, "an original's entry is expired, not deleted"
    assert Media::Library.absolute("old.png").exist?, "originals are never deleted from the folder"
    File.utime((Time.current - 1.hour).to_time, (Time.current - 1.hour).to_time, Media::Library.absolute("old.png"))
    assert_equal 0, Media::LibraryScan.new.run.imported, "the scan doesn't bring it back"
    assert AuditEvent.where(action: "media.gc").exists?
  end

  test "using an entry clears its mark and keeps it" do
    asset = ready(original_asset)
    travel 8.days
    Media::GarbageCollector.new.run
    assert asset.reload.gc_marked_at

    target = post_targets(:launch_bluesky)
    PostMedia.create!(workspace_id: target.workspace_id, post: target.post, media_asset: asset, position: 0)
    assert_nil asset.reload.gc_marked_at
    travel 8.days
    Media::GarbageCollector.new.run
    assert MediaAsset.exists?(asset.id)
  end

  test "an approved crop survives cleanup until the destination clears its approval" do
    target = post_targets(:launch_bluesky)
    original = ready(original_asset(name: "source.png"))
    approved = variant_of(original, "crop-180x320-50-50")
    stale = variant_of(original, "crop-180x320-0-50")
    target.update!(provider_options: { Publishing::VideoCrop::KEY => { original.id => { "approved_asset_id" => approved.id } } })

    travel 8.days
    Media::GarbageCollector.new.run
    assert_nil approved.reload.gc_marked_at
    assert stale.reload.gc_marked_at

    target.update!(provider_options: {})
    Media::GarbageCollector.new.run
    assert approved.reload.gc_marked_at
  end

  test "recent uploads are never marked" do
    original_asset
    assert_equal 0, Media::GarbageCollector.new.run.marked
  end
end

#
# ============================================================================
# GLOSSARY: Media::GarbageCollectorTest
# ============================================================================
#
# Media::GarbageCollectorTest (this file)
#   ready(asset)
#   variant_of(source, name)
#   test "unused entries are marked after 7 days and deleted 7 days later; versions' files go, originals' stay"
#   test "using an entry clears its mark and keeps it"
#   test "an approved crop survives cleanup until the destination clears its approval"
#   test "recent uploads are never marked"
