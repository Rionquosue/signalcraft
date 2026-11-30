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
