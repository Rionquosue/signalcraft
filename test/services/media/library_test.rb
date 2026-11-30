# frozen_string_literal: true

require "test_helper"

class Media::LibraryTest < ActiveSupport::TestCase
  test "modified versions are named after their source, format and size" do
    assert_equal "tortilla_modified_webp_1920x1080.webp",
                 Media::Library.modified_name("tortilla.png", format: "webp", width: 1920, height: 1080)
    assert_equal "food/interview_modified_mp3.mp3", Media::Library.modified_name("food/interview.wav", format: "mp3")
    assert_match Media::Library::MODIFIED_NAME, "tortilla_modified_webp_1920x1080_2.webp"
  end

  test "names are made safe and keep their extension" do
    assert_equal "passwd", Media::Library.safe_name("../../etc/passwd", fallback: "x")
    assert_equal "hidden.png", Media::Library.safe_name(".hidden.png", fallback: "x")
    assert_equal "upload", Media::Library.safe_name("", fallback: "upload")
    long = Media::Library.safe_name("#{'é' * 300}.png", fallback: "x")
    assert long.bytesize <= 247 && long.valid_encoding? && long.end_with?(".png")
  end

  test "a taken name gets _2, and paths cannot leave the library" do
    assert_equal "photo.png", library_file("photo.png", "a")
    assert_equal "photo_2.png", library_file("photo.png", "b")
    assert_raises(ArgumentError) { Media::Library.absolute("../outside") }
  end

  test "reads a byte range and reports a missing file" do
    asset = original_asset("0123456789".b)
    assert_equal "2345", Media::Library.reader(asset, offset: 2, length: 4).to_a.join
    File.delete(Media::Library.absolute(asset.library_path))
    assert_raises(Media::Library::Missing) { Media::Library.reader(asset) }
  end
end

#
# ============================================================================
# GLOSSARY: Media::LibraryTest
# ============================================================================
#
# Media::LibraryTest (this file)
#   test "modified versions are named after their source, format and size"
#   test "names are made safe and keep their extension"
#   test "a taken name gets _2, and paths cannot leave the library"
#   test "reads a byte range and reports a missing file"
