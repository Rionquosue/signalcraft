# frozen_string_literal: true

require "test_helper"

class Media::UploadsTest < ActiveSupport::TestCase
  def upload(bytes, name)
    session = Media::Uploads.start!(workspace: workspaces(:studio), user: users(:alice), byte_size: bytes.bytesize,
                                    content_type: "image/png", filename: name)
    chunk = session.chunk_size
    (0...bytes.bytesize).step(chunk).each_with_index { |offset, seq| Media::Uploads.store_chunk!(session, seq, bytes.byteslice(offset, chunk)) }
    Media::Uploads.complete!(session)
  end

  test "a completed upload is stored under its own name and its chunks are deleted" do
    asset = upload(bytes = Random.bytes(1000), "tortilla.png")

    assert_equal ["validating", "tortilla.png"], [asset.state, asset.library_path]
    assert_equal bytes, File.binread(Media::Library.absolute("tortilla.png"))
    assert_equal 0, MediaChunk.where(media_asset_id: asset.id).count
  end

  test "different bytes under a taken name get _2; the same bytes reuse the file" do
    first = upload(bytes = Random.bytes(1000), "tortilla.png")
    second = upload(Random.bytes(1000), "tortilla.png")
    again = upload(bytes, "copy of tortilla.png")

    assert_equal ["tortilla.png", "tortilla_2.png", "tortilla.png"], [first, second, again].map(&:library_path)
    assert_equal %w[tortilla.png tortilla_2.png], Dir.children(Media::Library.root).reject { |n| n.start_with?(".") }.sort
  end

  test "uploading bytes the workspace already has links to the existing file (11-5)" do
    first = upload(bytes = Random.bytes(1000), "tortilla.png")
    first.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    again = upload(bytes, "copy.png")

    assert_equal first, again
    assert_equal "expired", MediaAsset.where.not(id: first.id).sole.state
  end

  test "an upload can go into a library folder, never outside it (11-4)" do
    session = Media::Uploads.start!(workspace: workspaces(:studio), user: users(:alice), byte_size: 10, filename: "a.png")
    Media::Uploads.store_chunk!(session, 0, "0123456789")
    assert_equal "food/a.png", Media::Uploads.complete!(session, folder: "food").library_path
    assert_equal "b.png", Media::Library.folder_path("../../etc", "b.png").then { |p| File.basename(p) }
    assert_equal "b.png", Media::Library.folder_path(".hidden", "b.png")
  end
end

#
# ============================================================================
# GLOSSARY: Media::UploadsTest
# ============================================================================
#
# Media::UploadsTest (this file)
#   upload(bytes, name)
#   test "a completed upload is stored under its own name and its chunks are deleted"
#   test "different bytes under a taken name get _2; the same bytes reuse the file"
#   test "uploading bytes the workspace already has links to the existing file (11-5)"
#   test "an upload can go into a library folder, never outside it (11-4)"
