# frozen_string_literal: true

require "test_helper"

# Processing requests driven against a fake FFmpeg service (design
# specifications/02, Validation, previews and processing; 03, Client recovery).
class MediaProcessorTest < ActiveSupport::TestCase
  setup { start_ffmpeg! }

  # Runs passes, moving the clock past each wait, until nothing is active.
  def process!(limit: 30)
    limit.times do
      Media::Processor.new(client: @ffmpeg.client).run
      break unless ProcessingRequest.active.exists?

      travel_to(ProcessingRequest.active.minimum(:next_attempt_at) + 1.second)
    end
  end

  def transcode(asset, variant_key: "mp4-720")
    Media.request!(asset, operation: "transcode", output_format: "mp4", variant_key: variant_key,
                          parameters: { "width" => 1280, "height" => 720 })
  end

  test "validating an original sets its verified type, kind and probe data" do
    asset = original_asset
    request = Media.validate!(asset)
    assert asset.reload.validating?

    process!
    asset.reload
    assert_equal ["ready", "image/png", "image"], [asset.state, asset.content_type, asset.media_kind]
    assert_equal({ "format" => "png_pipe", "width" => 64, "height" => 48, "still_image" => true,
                   "duration_seconds" => 0 }, asset.metadata)
    assert request.reload.completed?
    assert request.remote_deleted_at, "remote copy deleted after commit"
    assert_equal stored_bytes(asset), @ffmpeg.uploads.sole[:bytes]
  end

  test "media the service cannot read rejects the original" do
    @ffmpeg.outcome = ->(*) { { error: "unsupported_media", body: "", content_type: nil } }
    asset = original_asset
    request = Media.validate!(asset)
    process!

    assert_equal ["rejected", "unsupported_media"], [asset.reload.state, asset.rejection_code]
    assert_equal ["failed", "unsupported_media", false], [request.reload.state, request.error_code, request.retryable]
    Media::RemoteCleanup.new(client: @ffmpeg.client).run
    assert request.reload.remote_deleted_at
  end

test "an identical copy of a ready original is rejected as a duplicate" do
    bytes = Random.bytes(2000)
    first = original_asset(bytes)
    Media.validate!(first)
    process!
    second = original_asset(bytes)
    Media.validate!(second)
    process!
  
    assert first.reload.ready?
    assert_equal ["rejected", "duplicate_media"], [second.reload.state, second.rejection_code]
  end
  
  test "a variant is streamed into a new verified asset" do
    source = original_asset(Random.bytes(5000))
    source.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    @ffmpeg.pending_polls = 2
    request = transcode(source)
    process!

    variant = request.reload.result_asset
    assert request.completed?
    assert_equal ["variant", "ready", "video", "video/mp4"], [variant.kind, variant.state, variant.media_kind,
                                                             variant.content_type]
    assert_equal stored_bytes(source).reverse, stored_bytes(variant)
    assert_equal Digest::SHA256.digest(stored_bytes(variant)), variant.sha256
    assert_equal request, transcode(source), "the same variant key returns the existing request"
    assert_equal "photo_modified_mp4_1280x720.mp4", variant.library_path, "stored beside its source with the modified name"
    assert_empty Dir.children(Media::Library.root.join(Media::Library::INCOMING)), "no partial file left behind"
  end

  test "a modified version records its size, and a video copy its source's duration" do
    source = original_asset(Random.bytes(5000))
    source.update!(state: "ready", content_type: "video/webm", media_kind: "video", ready_at: Time.current,
                   metadata: { "width" => 1920, "height" => 1080, "duration_seconds" => 8.0 })
    resized = transcode(source)
    kept = Media.request!(source, operation: "transcode", output_format: "mp4", variant_key: "mp4-same", parameters: { "quality" => 23 })
    process!

    assert_equal({ "width" => 1280, "height" => 720, "duration_seconds" => 8.0 }, resized.reload.result_asset.metadata)
    assert_equal({ "width" => 1920, "height" => 1080, "duration_seconds" => 8.0 }, kept.reload.result_asset.metadata)
  end

  test "a modified version in a subfolder stays beside its source; a second one with the same name gets _2" do
    source = original_asset(Random.bytes(5000), name: "food/tortilla.png")
    source.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    first = transcode(source)
    second = transcode(source, variant_key: "mp4-720-trim")
    process!

    # Both jobs are due at once, so either may finish first and take the plain name.
    assert_equal ["food/tortilla_modified_mp4_1280x720.mp4", "food/tortilla_modified_mp4_1280x720_2.mp4"],
                 [first.reload.result_asset.library_path, second.reload.result_asset.library_path].sort
  end

  test "another workspace reuses an existing modified version of the same file without processing" do
    source = original_asset(Random.bytes(5000))
    source.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current)
    transcode(source)
    process!
    other = MediaAsset.create!(source.attributes.except("id", "workspace_id", "created_at", "updated_at")
                                     .merge("workspace_id" => workspaces(:other).id))

    request = transcode(other)
    assert request.completed?
    assert_equal [other.id, workspaces(:other).id, "photo_modified_mp4_1280x720.mp4"],
                 [request.result_asset.source_asset_id, request.result_asset.workspace_id, request.result_asset.library_path]
    assert_equal 1, @ffmpeg.uploads.size, "processed once"
  end

  test "a retryable failure is resubmitted under a new idempotency key" do
    failures = 1
    @ffmpeg.outcome = lambda do |_spec, input|
      (failures -= 1) >= 0 ? { error: "processing_timeout", body: "", content_type: nil } : { body: input, content_type: "video/mp4" }
    end
    request = transcode(original_asset)
    first_key = request.idempotency_key
    process!

    assert request.reload.completed?
    refute_equal first_key, request.idempotency_key
    assert_equal 2, request.attempt_count
    assert_equal 2, @ffmpeg.requests.count { |r| r[:method] == "POST" }
  end

  test "retryable failures stop after the attempt limit" do
    @ffmpeg.outcome = ->(*) { { error: "resource_limit", body: "", content_type: nil } }
    request = transcode(original_asset)
    process!

    assert_equal ["failed", "resource_limit", true], [request.reload.state, request.error_code, request.retryable]
    assert_equal Media::Processor::MAX_ATTEMPTS, @ffmpeg.uploads.size
  end

  test "a job lost in a processor restart is resubmitted from the stored original" do
    @ffmpeg.pending_polls = 1
    request = transcode(original_asset)
    Media::Processor.new(client: @ffmpeg.client).run
    assert request.reload.submitted?
    @ffmpeg.restart!

    process!
    assert request.reload.completed?
    assert_equal 2, @ffmpeg.uploads.size
  end

  test "a cut download resumes with a byte range" do
    request = transcode(original_asset(Random.bytes(4_500_000), chunk: 1_000_000))
    @ffmpeg.cut_downloads(1)
    process!

    assert request.reload.completed?
    ranges = @ffmpeg.requests.select { |r| r[:path].end_with?("/download") }.map { |r| r[:range] }
    assert_equal 2, ranges.size
    assert_nil ranges.first
    assert_match(/\Abytes=[1-9]\d*-\z/, ranges.last)
    assert_equal stored_bytes(request.source_asset).reverse, stored_bytes(request.result_asset)
  end

  test "synchronous validation errors fail the request without retrying" do
    @ffmpeg.fail_next(422, "invalid_parameter", field: "parameters.width")
    request = transcode(original_asset)
    process!

    assert_equal ["failed", "invalid_parameter"], [request.reload.state, request.error_code]
    assert_equal 1, @ffmpeg.requests.size
  end

  test "capacity errors back off and keep the request" do
    @ffmpeg.fail_next(503, "capacity_exhausted", retry_after: 30)
    request = transcode(original_asset)
    Media::Processor.new(client: @ffmpeg.client).run

    assert request.reload.pending?
    assert_operator request.next_attempt_at, :>=, 30.seconds.from_now
    process!
    assert request.reload.completed?
  end

  test "a busy service does not use up the request's attempts" do
    request = transcode(original_asset)
    (Media::Processor::MAX_ATTEMPTS + 2).times do
      @ffmpeg.fail_next(429, "rate_limited", retry_after: 3)
      Media::Processor.new(client: @ffmpeg.client).run
      assert request.reload.pending?, request.error_code
      assert_equal 0, request.attempt_count
      assert_operator request.next_attempt_at, :>=, 5.seconds.from_now
      request.update_columns(next_attempt_at: Time.current)
    end
    process!
    assert request.reload.completed?
  end

  test "a worker whose lease was taken over writes nothing" do
    request = transcode(original_asset)
    stale = Media::Processor.new(client: @ffmpeg.client)
    claimed = stale.claim(request.id)
    ProcessingRequest.where(id: request.id).update_all(next_attempt_at: 1.hour.from_now) # another worker's lease

    refute stale.advance(claimed)
    assert request.reload.pending?
    assert_nil request.remote_job_id
  end

  test "protected images get no variants, and nothing runs without an API key" do
    protected_image = original_asset
    protected_image.declare_protection!(by: users(:bob))
    assert_raises(ArgumentError) { transcode(protected_image) }

    assert_equal 0, Media::Processor.new(client: nil).run
  end

  test "a request active past the deadline is abandoned and its original can be checked again (11-5)" do
    asset = original_asset
    request = Media.validate!(asset)
    travel 2.hours
    Media::Processor.new(client: @ffmpeg.client).run

    assert_equal ["abandoned", "deadline_exceeded"], request.reload.values_at(:state, :error_code)
    assert asset.reload.failed?
  end

  test "a validated video gets a 480-pixel thumbnail frame, which isn't listed as a version (11-4)" do
    @ffmpeg.outcome = lambda do |spec, input|
      if spec["operation"] == "metadata"
        { body: JSON.generate("format" => "mov,mp4,m4a,3gp,3g2,mj2", "width" => 1920, "height" => 1080, "video_codec" => "h264",
                              "duration_seconds" => 12), content_type: "application/json" }
      else
        { body: input.reverse, content_type: "image/jpeg" }
      end
    end
    video = original_asset(Random.bytes(4000), type: "video/mp4", name: "clip.mp4")
    Media.validate!(video)
    process!

    thumbnail = Media.thumbnail_for(video.reload)
    assert thumbnail, "thumbnail made"
    request = ProcessingRequest.find_by!(result_asset: thumbnail)
    assert_equal ["thumbnail", { "timestamp_seconds" => 1.0, "width" => 480, "height" => 270, "fit" => "contain" }],
                 [request.operation, request.parameters]
    assert_equal "clip_modified_jpg_480x270.jpg", thumbnail.library_path
    assert Media.thumbnail?(thumbnail)
  end

  test "a large image gets a 480-pixel preview in its own format; small and protected images don't (05, 07)" do
    @ffmpeg.outcome = lambda do |spec, input|
      if spec["operation"] == "metadata"
        size = input.bytesize > 3000 ? [3001, 2000] : [400, 300]
        { body: JSON.generate("format" => "png_pipe", "width" => size[0], "height" => size[1], "video_codec" => "png"),
          content_type: "application/json" }
      else
        { body: input.reverse, content_type: "image/png" }
      end
    end
    large = original_asset(Random.bytes(4000), type: "image/png", name: "poster.png")
    small = original_asset(Random.bytes(2000), type: "image/png", name: "icon.png")
    protected_image = original_asset(Random.bytes(4001), type: "image/png", name: "art.png")
    protected_image.declare_protection!(by: users(:alice))
    [large, small, protected_image].each { |asset| Media.validate!(asset) }
    process!

    thumbnail = Media.thumbnail_for(large.reload)
    assert thumbnail, "preview made"
    request = ProcessingRequest.find_by!(result_asset: thumbnail)
    assert_equal ["resize", "png", { "width" => 480, "height" => 320, "fit" => "contain" }],
                 [request.operation, request.output_format, request.parameters]
    assert_nil Media.thumbnail_for(small.reload), "already small"
    assert_nil Media.thumbnail_for(protected_image.reload), "protected images are shown as uploaded"
    assert_equal 0, ProcessingRequest.where(source_asset: [small, protected_image], variant_key: Media::THUMBNAIL_KEY).count
  end

  test "an image from before thumbnails gets one from the catch-up pass, once" do
    asset = original_asset(Random.bytes(4000), type: "image/jpeg", name: "old.jpg")
    asset.update!(state: "ready", content_type: "image/jpeg", media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => 1000, "height" => 750 })
    small = original_asset(Random.bytes(3000), type: "image/jpeg", name: "small.jpg")
    small.update!(state: "ready", content_type: "image/jpeg", media_kind: "image", ready_at: Time.current,
                  metadata: { "width" => 300, "height" => 200 })

    made = Media.request_missing_thumbnails!
    assert_equal [[asset.id, "jpg", { "width" => 480, "height" => 360, "fit" => "contain" }]],
                 made.map { |request| [request.source_asset_id, request.output_format, request.parameters] }
    made.first.update!(state: "failed", error_code: "ffmpeg_failed")
    assert_empty Media.request_missing_thumbnails!, "a failed thumbnail is not asked for again"
  end

  test "thumbnail geometry stays within encoder limits" do
    assert_equal({ "width" => 16, "height" => 16 }, Media.thumbnail_size({ "width" => 16, "height" => 16 }))
    assert_equal({ "width" => 16, "height" => 18 }, Media.thumbnail_size({ "width" => 17, "height" => 19 }))
    assert_equal({ "width" => 480, "height" => 16 }, Media.thumbnail_size({ "width" => 4096, "height" => 32 }))
    assert_equal({ "width" => 256, "height" => 4096 }, Media.thumbnail_size({ "width" => 512, "height" => 8192 }))
  end

  test "a prior geometry failure is retried once with corrected parameters" do
    video = original_asset(Random.bytes(4000), type: "video/mp4", name: "tiny.mp4")
    video.update!(state: "ready", content_type: "video/mp4", media_kind: "video", ready_at: Time.current,
                  metadata: { "width" => 16, "height" => 16, "duration_seconds" => 1 })
    prior = Media.request!(video, operation: "thumbnail", output_format: "jpg", variant_key: Media::THUMBNAIL_KEY,
                           parameters: { "width" => 480, "height" => 480, "fit" => "cover" })
    prior.update!(state: "failed", error_code: "upscale_not_allowed")

    corrected = Media.request_missing_thumbnails!.sole
    assert_equal({ "width" => 16, "height" => 16, "timestamp_seconds" => 0.5, "fit" => "contain" }, corrected.parameters)
    corrected.update!(state: "failed", error_code: "upscale_not_allowed")
    assert_empty Media.request_missing_thumbnails!
  end

  # A PNG header: signature, IHDR length and type, width, height, bit depth, colour type.
  def png_header(width, height, depth:, color:)
    "\x89PNG\r\n\x1A\n".b + [13].pack("N") + "IHDR" + [width, height, depth, color].pack("NNCC") + Random.bytes(100)
  end

  test "an image too big for the FFmpeg service to decode gets no preview and doesn't hold up others" do
    deep = original_asset(png_header(3000, 3000, depth: 16, color: 6), type: "image/png", name: "deep.png")
    plain = original_asset(png_header(4000, 4000, depth: 8, color: 6), type: "image/png", name: "plain.png")
    [deep, plain].each_with_index do |asset, i|
      asset.update!(state: "ready", content_type: "image/png", media_kind: "image", ready_at: Time.current + i,
                    metadata: { "width" => 3000 + (i * 1000), "height" => 3000 + (i * 1000) })
    end

    refute Media.decodable?(deep), "3000 x 3000 at 8 bytes a pixel is over 64 MiB"
    assert Media.decodable?(plain), "4000 x 4000 at 4 bytes a pixel fits"
    assert_nil Media.request_thumbnail!(deep)
    assert_equal [plain.id], Media.request_missing_thumbnails!(limit: 1).map(&:source_asset_id)
  end

end

#
# ============================================================================
# GLOSSARY: MediaProcessorTest
# ============================================================================
#
# MediaProcessorTest (this file)
#   process!(limit: 30)       Runs passes, moving the clock past each wait, until nothing is active.
#   transcode(asset, variant_key: "mp4-720")
#   test "validating an original sets its verified type, kind and probe data"
#   test "media the service cannot read rejects the original"
#   test "an identical copy of a ready original is rejected as a duplicate"
#   test "a variant is streamed into a new verified asset"
#   test "a modified version records its size, and a video copy its source's duration"
#   test "a modified version in a subfolder stays beside its source; a second one with the same name gets _2"
#   test "another workspace reuses an existing modified version of the same file without processing"
#   test "a retryable failure is resubmitted under a new idempotency key"
#   test "retryable failures stop after the attempt limit"
#   test "a job lost in a processor restart is resubmitted from the stored original"
#   test "a cut download resumes with a byte range"
#   test "synchronous validation errors fail the request without retrying"
#   test "capacity errors back off and keep the request"
#   test "a busy service does not use up the request's attempts"
#   test "a worker whose lease was taken over writes nothing"
#   test "protected images get no variants, and nothing runs without an API key"
#   test "a request active past the deadline is abandoned and its original can be checked again (11-5)"
#   test "a validated video gets a 480-pixel thumbnail frame, which isn't listed as a version (11-4)"
#   test "a large image gets a 480-pixel preview in its own format; small and protected images don't (05, 07)"
#   test "an image from before thumbnails gets one from the catch-up pass, once"
#   test "thumbnail geometry stays within encoder limits"
#   test "a prior geometry failure is retried once with corrected parameters"
#   png_header(width, height, depth:, color:)  A PNG header with the given size, bit depth and colour type.
#   test "an image too big for the FFmpeg service to decode gets no preview and doesn't hold up others"
