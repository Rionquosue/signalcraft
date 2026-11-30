# frozen_string_literal: true

require "test_helper"

class MediaProbeTest < ActiveSupport::TestCase
  def describe(data, declared = nil) = Media::Probe.describe(data, declared_type: declared)

  test "the detected container decides the type; the declared type only picks among allowed ones" do
    video = { "format" => "mov,mp4,m4a,3gp,3g2,mj2", "video_codec" => "h264", "still_image" => false }
    assert_equal ["video/mp4", "video"], describe(video).to_h.values_at(:content_type, :media_kind)
    assert_equal "video/quicktime", describe(video, "video/quicktime").content_type
    assert_equal "video/mp4", describe(video, "image/svg+xml").content_type
    assert_equal ["audio/mp4", "audio"], describe(video.except("video_codec")).to_h.values_at(:content_type, :media_kind)
    assert_equal "image/jpeg", describe("format" => "jpeg_pipe").content_type
  end

  test "unknown containers are not accepted and extra keys are not stored" do
    assert_nil describe("format" => "avi")
    assert_nil describe("format" => "mp3", "video_codec" => "mjpeg")
    assert_equal({ "format" => "png_pipe" }, describe("format" => "png_pipe", "path" => "/tmp/x").metadata)
  end
end

#
# ============================================================================
# GLOSSARY: MediaProbeTest
# ============================================================================
#
# MediaProbeTest (this file)
#   describe(data, declared = nil)
#   test "the detected container decides the type; the declared type only picks among allowed ones"
#   test "unknown containers are not accepted and extra keys are not stored"
