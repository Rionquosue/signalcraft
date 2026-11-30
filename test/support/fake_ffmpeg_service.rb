# frozen_string_literal: true

require "digest"
require "json"
require "puma"
require "securerandom"

# An in-process stand-in for the FFmpeg service's /v1 API (design
# specifications/03), served by Puma on a loopback port so the client is
# exercised over real HTTP. It validates the multipart upload the way the
# service does (part order, declared size and SHA-256), and tests script the
# outcome of each job.
class FakeFfmpegService
  KEY = "test-ffmpeg-key-#{'x' * 40}".freeze

  attr_reader :jobs, :requests, :uploads
  attr_accessor :outcome, :pending_polls, :instance_id

  def initialize
    @jobs = {}
    @idempotency = {}
    @requests = []
    @uploads = []
    @instance_id = "boot_#{SecureRandom.hex(2)}"
    @pending_polls = 0
    @http_errors = []
    @cut_downloads = 0
    # Default: metadata of a small PNG, or the input bytes reversed as the "result".
    @outcome = lambda do |spec, input|
      if spec["operation"] == "metadata"
        { body: JSON.generate("format" => "png_pipe", "width" => 64, "height" => 48, "still_image" => true,
                              "duration_seconds" => 0), content_type: "application/json" }
      else
        { body: input.reverse, content_type: "video/mp4" }
      end
    end
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def url = "http://127.0.0.1:#{@server.connected_ports.first}"

  def client(**options) = SignalCraft::FfmpegClient.new(base_url: url, api_key: KEY, **options)

  def stop = @server.stop(true)

  # The next request fails with this HTTP status and error code.
  def fail_next(status, code, retry_after: nil, field: nil)
    @http_errors << [status, code, retry_after, field]
  end

  # The next n downloads send half the body, then drop the connection.
  def cut_downloads(n = 1) = @cut_downloads = n

  # A processor restart: every job and idempotency key is lost.
  def restart!
    @jobs.clear
    @idempotency.clear
    @instance_id = "boot_#{SecureRandom.hex(2)}"
  end

  def call(env)
    request = Rack::Request.new(env)
    @requests << { method: request.request_method, path: request.path, range: env["HTTP_RANGE"],
                   idempotency_key: env["HTTP_IDEMPOTENCY_KEY"] }
    return error(401, "invalid_authentication") unless env["HTTP_AUTHORIZATION"] == "Bearer #{KEY}"
    if (status, code, retry_after, field = @http_errors.shift)
      return error(status, code, retry_after: retry_after, field: field)
    end

    case [request.request_method, request.path]
    in ["GET", "/v1/capabilities"] then json(200, "api_version" => "1", "instance_id" => instance_id)
    in ["POST", "/v1/jobs"] then create(env)
    in ["GET", %r{\A/v1/jobs/(\w+)\z}] then status(Regexp.last_match(1), env)
    in ["GET", %r{\A/v1/jobs/(\w+)/download\z}] then download(Regexp.last_match(1), env)
    in ["DELETE", %r{\A/v1/jobs/(\w+)\z}] then delete(Regexp.last_match(1))
    else error(404, "job_not_found")
    end
  end

  private

  def create(env)
    boundary = env["CONTENT_TYPE"].to_s[/boundary=(\S+)/, 1] or return error(415, "malformed_request")
    body = env["rack.input"].read.b
    parts = body.split("--#{boundary}".b)
    return error(400, "malformed_request") unless parts.length == 4 && parts.last.start_with?("--")

    spec_part, file_part = parts[1], parts[2]
    return error(400, "missing_part") unless spec_part.include?('name="request"') && file_part.include?('name="file"')

    spec = JSON.parse(spec_part.split("\r\n\r\n", 2).last.chomp("\r\n"))
    input = file_part.split("\r\n\r\n", 2).last.delete_suffix("\r\n")
    @uploads << { spec: spec, bytes: input, headers: file_part.split("\r\n\r\n", 2).first }
    declared = spec.fetch("input")
    unless input.bytesize == declared["size_bytes"] && Digest::SHA256.hexdigest(input) == declared["sha256"]
      return error(400, "checksum_mismatch")
    end

    key = env["HTTP_IDEMPOTENCY_KEY"]
    if (id = @idempotency[key])
      return json(202, view(@jobs.fetch(id)), "Location" => "/v1/jobs/#{id}")
    end

    id = SecureRandom.hex(16)
    @idempotency[key] = id
    outcome = @outcome.call(spec, input)
    @jobs[id] = { id: id, polls: @pending_polls, outcome: outcome, status: "queued" }
    json(202, view(@jobs[id]), "Location" => "/v1/jobs/#{id}", "Retry-After" => "2")
  end

  def status(id, env)
    job = @jobs[id] or return error(404, "job_not_found")
    return error(410, "job_deleted") if job[:status] == "deleted"

    advance(job)
    etag = %("#{Digest::SHA256.hexdigest(view(job).to_json)[0, 16]}")
    return [304, { "etag" => etag }, []] if env["HTTP_IF_NONE_MATCH"] == etag

    headers = { "ETag" => etag, "Vary" => "Accept" }
    headers["Retry-After"] = "2" if %w[queued processing].include?(job[:status])
    json(200, view(job), headers)
  end

  def advance(job)
    return unless %w[queued processing].include?(job[:status])

    if job[:polls].positive?
      job[:polls] -= 1
      job[:status] = "processing"
    else
      job[:status] = job[:outcome][:error] ? "failed" : "completed"
    end
  end

  def download(id, env)
    job = @jobs[id] or return error(404, "job_not_found")
    return error(409, "result_not_ready") unless job[:status] == "completed"

    body = job[:outcome][:body].b
    start = env["HTTP_RANGE"].to_s[/\Abytes=(\d+)-\z/, 1].to_i
    headers = { "Content-Type" => job[:outcome][:content_type], "Content-Length" => (body.bytesize - start).to_s,
                "ETag" => %("#{Digest::SHA256.hexdigest(body)}"), "Accept-Ranges" => "bytes" }
    headers["Content-Range"] = "bytes #{start}-#{body.bytesize - 1}/#{body.bytesize}" if start.positive?
    payload = body.byteslice(start..)
    if @cut_downloads.positive?
      @cut_downloads -= 1
      half = payload.byteslice(0, payload.bytesize / 2)
      return [start.positive? ? 206 : 200, headers, CutBody.new(half)]
    end
    [start.positive? ? 206 : 200, headers, [payload]]
  end

  def delete(id)
    job = @jobs[id] or return [404, {}, []]
    job[:status] = "deleted"
    [204, {}, []]
  end

  def view(job)
    completed = job[:status] == "completed"
    outcome = job[:outcome]
    {
      "api_version" => "1", "instance_id" => instance_id, "job_id" => job[:id], "status" => job[:status],
      "status_url" => "/v1/jobs/#{job[:id]}", "unknown_future_field" => true,
      "download_url" => completed ? "/v1/jobs/#{job[:id]}/download" : nil,
      "result" => completed ? { "content_type" => outcome[:content_type], "size_bytes" => outcome[:body].bytesize,
                                "sha256" => Digest::SHA256.hexdigest(outcome[:body]) } : nil,
      "error" => job[:status] == "failed" ? { "code" => outcome[:error], "message" => "Failed.", "field" => nil } : nil
    }
  end

  def json(status, body, headers = {})
    [status, { "Content-Type" => "application/json", "Cache-Control" => "no-store" }.merge(headers),
     [JSON.generate(body)]]
  end

  def error(status, code, retry_after: nil, field: nil)
    headers = retry_after ? { "Retry-After" => retry_after.to_s } : {}
    json(status, { "error" => { "code" => code, "message" => code, "field" => field, "retryable" => status >= 500,
                                "request_id" => "req_test" } }, headers)
  end

  # Sends part of the body, then fails so Puma drops the connection.
  class CutBody
    def initialize(part) = @part = part

    def each
      yield @part
      raise IOError, "connection cut by test"
    end
  end
end

#
# ============================================================================
# GLOSSARY: FakeFfmpegService
# ============================================================================
#
# FakeFfmpegService (this file)
#   KEY
#   jobs, requests, uploads (readers)
#   outcome, pending_polls, instance_id (accessors)
#   initialize
#   url
#   client(**options)
#   stop
#   fail_next(status, code, retry_after:, field:)  The next request fails with this HTTP status and error code.
#   cut_downloads(n = 1)      The next n downloads send half the body, then drop the connection.
#   restart!                  A processor restart: every job and idempotency key is lost.
#   call(env)
#   (private)
#   create(env)
#   status(id, env)
#   advance(job)
#   download(id, env)
#   delete(id)
#   view(job)
#   json(status, body, headers = {})
#   error(status, code, retry_after:, field:)
#
# FakeFfmpegService::CutBody
#   initialize(part)
#   each
