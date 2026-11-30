# frozen_string_literal: true

require "test_helper"

# The FFmpeg service client over real HTTP (design specifications/03).
class FfmpegClientTest < ActiveSupport::TestCase
  setup do
    start_ffmpeg!
    @client = @ffmpeg.client
    @bytes = Random.bytes(70_000)
  end

  def submit(key: "key-#{SecureRandom.hex(8)}", **spec)
    @client.submit(operation: "transcode", output_format: "mp4", parameters: { "quality" => 23 },
                   size: @bytes.bytesize, sha256: Digest::SHA256.hexdigest(@bytes),
                   chunks: @bytes.scan(/.{1,4096}/mo), idempotency_key: key, filename: "clip.mov",
                   content_type: "video/quicktime", **spec)
  end

  test "streams a two-part multipart upload the service accepts" do
    job = submit
    assert_equal "queued", job.status
    assert_equal @ffmpeg.instance_id, job.instance_id
    upload = @ffmpeg.uploads.sole
    assert_equal({ "operation" => "transcode", "output_format" => "mp4", "parameters" => { "quality" => 23 },
                   "input" => { "size_bytes" => 70_000, "sha256" => Digest::SHA256.hexdigest(@bytes) } },
                 upload[:spec])
    assert_equal @bytes, upload[:bytes]
    assert_includes upload[:headers], 'filename="clip.mov"'
    assert_includes upload[:headers], "Content-Type: video/quicktime"
  end

  test "the same idempotency key returns the original job" do
    assert_equal submit(key: "same-key-123456789").id, submit(key: "same-key-123456789").id
  end

  test "a filename cannot break out of its header" do
    submit(filename: "a\"\r\nX-Evil: 1.mov")
    refute_includes @ffmpeg.uploads.sole[:headers], "\r\nX-Evil"
  end

  test "polls, honours ETags and downloads with resumable ranges" do
    @ffmpeg.pending_polls = 1
    job = submit
    polled = @client.job(job.id)
    assert polled.pending?
    assert_equal 2, polled.retry_after
    done = @client.job(job.id)
    assert done.completed?
    assert_nil @client.job(job.id, etag: done.etag), "304 when unchanged"
    assert_equal @bytes.bytesize, done.result.size_bytes

    tail = +"".b
    result = @client.download(job.id, offset: 1000) { |segment| tail << segment }
    assert_equal @bytes.reverse.byteslice(1000..), tail
    assert_equal "bytes=1000-", @ffmpeg.requests.last[:range]
    assert_equal Digest::SHA256.hexdigest(@bytes.reverse), result.sha256
  end

  test "maps HTTP errors to codes and retry advice" do
    @ffmpeg.fail_next(422, "invalid_parameter", field: "parameters.width")
    error = assert_raises(SignalCraft::FfmpegClient::Error) { submit }
    assert_equal ["invalid_parameter", "parameters.width", false], [error.code, error.field, error.retryable?]

    @ffmpeg.fail_next(503, "capacity_exhausted", retry_after: 7)
    error = assert_raises(SignalCraft::FfmpegClient::Error) { submit }
    assert error.retryable?
    assert_equal 7, error.retry_after

    @ffmpeg.fail_next(409, "idempotency_in_progress", retry_after: 1)
    assert assert_raises(SignalCraft::FfmpegClient::Error) { submit }.retryable?

    error = assert_raises(SignalCraft::FfmpegClient::Error) { @client.job("0" * 32) }
    assert error.not_found?
  end

  test "a wrong key or an unreachable service is reported, never raised raw" do
    bad = SignalCraft::FfmpegClient.new(base_url: @ffmpeg.url, api_key: "wrong")
    assert_equal "invalid_authentication", assert_raises(SignalCraft::FfmpegClient::Error) { bad.capabilities }.code

    @ffmpeg.stop
    down = assert_raises(SignalCraft::FfmpegClient::Error) { @client.capabilities }
    assert_equal ["unavailable", true], [down.code, down.retryable?]
  end

  test "deletes jobs idempotently and rejects job IDs that are not opaque tokens" do
    job = submit
    assert_equal :deleted, @client.delete(job.id)
    assert_equal :not_found, @client.delete("0" * 32)
    assert_raises(ArgumentError) { @client.job("../capabilities") }
  end

  test "unknown asynchronous error codes are not retryable" do
    error = SignalCraft::FfmpegClient::JobError.new(code: "something_new")
    refute error.retryable?
    assert SignalCraft::FfmpegClient::JobError.new(code: "processing_timeout").retryable?
  end
end

#
# ============================================================================
# GLOSSARY: FfmpegClientTest
# ============================================================================
#
# FfmpegClientTest (this file)
#   submit(key: "key-#{SecureRandom.hex(8)
#   test "streams a two-part multipart upload the service accepts"
#   test "the same idempotency key returns the original job"
#   test "a filename cannot break out of its header"
#   test "polls, honours ETags and downloads with resumable ranges"
#   test "maps HTTP errors to codes and retry advice"
#   test "a wrong key or an unreachable service is reported, never raised raw"
#   test "deletes jobs idempotently and rejects job IDs that are not opaque tokens"
#   test "unknown asynchronous error codes are not retryable"
