# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require "uri"

module SignalCraft
  # HTTP client for the FFmpeg service, contract 1.1 (design specifications/03).
  #
  # Uploads are streamed from an enumerator of byte strings (the asset's file
  # in the media library), and downloads are yielded in segments, so no call
  # holds a whole media file in memory. Every request carries the bearer key
  # in a header, never in the URL. Unknown response fields are ignored.
  class FfmpegClient
    API = "/v1"

    # Asynchronous job errors that may succeed on resubmission. Every other
    # code, including ones added to the contract later, is final (03, Error model).
    RETRYABLE_JOB_ERRORS = %w[processing_timeout resource_limit processing_failed].freeze
    # Synchronous HTTP errors worth retrying with backoff.
    RETRYABLE_HTTP_CODES = %w[idempotency_in_progress result_not_ready internal_error].freeze
    RETRYABLE_HTTP_STATUSES = [429, 500, 502, 503, 504].freeze
    NETWORK_ERRORS = [
      IOError, EOFError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError
    ].freeze

    Result = Struct.new(:content_type, :size_bytes, :sha256, keyword_init: true)
    JobError = Struct.new(:code, :message, :field, keyword_init: true) do
      def retryable? = RETRYABLE_JOB_ERRORS.include?(code)
    end

    # One job resource. `retry_after` is the server's polling hint in seconds.
    Job = Struct.new(:id, :status, :instance_id, :created_at, :completed_at, :expires_at, :result, :error, :etag,
                     :retry_after, keyword_init: true) do
      def pending? = %w[queued processing cancelling].include?(status)
      def completed? = status == "completed"
      def failed? = status == "failed"
      # Cancelled by the server (shutdown or drain), expired or deleted: nothing to download.
      def gone? = %w[cancelled expired deleted].include?(status)
    end

    # A synchronous failure: an HTTP error response or a network failure
    # (status nil, code "unavailable").
    class Error < StandardError
      attr_reader :status, :code, :field, :retry_after, :request_id

      def initialize(message, status: nil, code: nil, field: nil, retryable: nil, retry_after: nil, request_id: nil)
        super(message)
        @status = status
        @code = code
        @field = field
        @retryable = retryable
        @retry_after = retry_after
        @request_id = request_id
      end

      def retryable? = @retryable
      # The job is unknown here, e.g. lost in a processor restart (404).
      def not_found? = status == 404
      # Expired or deleted tombstone (410).
      def gone? = status == 410
    end

    attr_reader :base_url

    def initialize(base_url:, api_key:, open_timeout: 5, read_timeout: 60, write_timeout: 60)
      raise ArgumentError, "the FFmpeg API key is not configured" if api_key.to_s.empty?

      @base_url = URI(base_url.to_s.chomp("/"))
      @api_key = api_key
      @timeouts = { open_timeout: open_timeout, read_timeout: read_timeout, write_timeout: write_timeout }
    end

    # Installed operations, formats, limits, API version and instance_id.
    def capabilities
      parse_json(request(Net::HTTP::Get.new(path("/capabilities"))))
    end

    # Submits one job. `chunks` yields the input bytes in order and must add up
    # to `size` bytes with the given SHA-256 (hex); the server verifies both.
    # The same idempotency key and request return the original job.
    def submit(operation:, output_format:, parameters:, size:, sha256:, chunks:, idempotency_key:, filename: nil,
               content_type: nil)
      spec = { operation: operation, input: { size_bytes: size, sha256: sha256 }, parameters: parameters,
               output_format: output_format }
      body = Multipart.new(spec, chunks, size, filename: filename, content_type: content_type)
      post = Net::HTTP::Post.new(path("/jobs"))
      post["Idempotency-Key"] = idempotency_key
      post["Content-Type"] = body.content_type
      post["Content-Length"] = body.length.to_s
      post.body_stream = body
      to_job(request(post, expect: [202]))
    end

    # Current job state. With the ETag of an earlier response, returns nil
    # when nothing has changed (304).
    def job(id, etag: nil)
      get = Net::HTTP::Get.new(job_path(id))
      get["Accept"] = "application/json"
      get["If-None-Match"] = etag if etag
      response = request(get, expect: [200, 304])
      response.code == "304" ? nil : to_job(response)
    end

    # Streams the completed result to the block, from byte `offset` onwards
    # (one byte range, for resuming). Returns the Result headers describe.
    def download(id, offset: 0, &block)
      get = Net::HTTP::Get.new("#{job_path(id)}/download")
      get["Range"] = "bytes=#{offset}-" if offset.positive?
      result = nil
      request(get, expect: offset.positive? ? [206] : [200]) do |response|
        if offset.positive? && !response["Content-Range"].to_s.start_with?("bytes #{offset}-")
          raise Error.new("download resumed at the wrong offset", status: 206, code: "range_mismatch", retryable: true)
        end
        result = Result.new(content_type: response["Content-Type"], size_bytes: Integer(response["Content-Length"]),
                            sha256: response["ETag"].to_s.delete('"'))
        received = 0
        response.read_body do |segment|
          received += segment.bytesize
          block.call(segment)
        end
        # A connection closed early can look like a clean end of the body.
        if received != result.size_bytes
          raise Error.new("download ended after #{received} of #{result.size_bytes} bytes", code: "truncated_download",
                                                                                            retryable: true)
        end
      end
      result
    end

    # Cancels and removes a job. Returns :deleting (202, removal still in
    # progress), :deleted (204) or :not_found (404, nothing left to remove).
    def delete(id)
      response = request(Net::HTTP::Delete.new(job_path(id)), expect: [202, 204, 404])
      { "202" => :deleting, "204" => :deleted, "404" => :not_found }.fetch(response.code)
    end

    private

    def path(suffix) = "#{API}#{suffix}"

    def job_path(id)
      raise ArgumentError, "invalid job ID" unless id.to_s.match?(/\A[A-Za-z0-9_-]{1,128}\z/)

      path("/jobs/#{id}")
    end

    def request(req, expect: [200], &block)
      req["Authorization"] = "Bearer #{@api_key}"
      req["User-Agent"] = "SignalCraft"
      response = nil
      Net::HTTP.start(@base_url.host, @base_url.port, use_ssl: @base_url.scheme == "https", **@timeouts) do |http|
        http.request(req) do |res|
          response = res
          raise error_for(res) unless expect.include?(res.code.to_i)

          block ? block.call(res) : res.read_body
        end
      end
      response
    rescue *NETWORK_ERRORS => e
      raise Error.new("FFmpeg service unreachable: #{e.class}", code: "unavailable", retryable: true)
    end

    def error_for(response)
      body = begin
        JSON.parse(response.read_body.to_s).fetch("error", {})
      rescue JSON::ParserError, TypeError
        {}
      end
      status = response.code.to_i
      code = body["code"] || "http_#{status}"
      retry_after = response["Retry-After"]&.then { |v| Integer(v, exception: false) }
      Error.new("FFmpeg service returned #{status} #{code}", status: status, code: code, field: body["field"],
                                                              retry_after: retry_after, request_id: body["request_id"],
                                                              retryable: RETRYABLE_HTTP_STATUSES.include?(status) ||
                                                                RETRYABLE_HTTP_CODES.include?(code))
    end

    def parse_json(response)
      JSON.parse(response.body)
    rescue JSON::ParserError
      raise Error.new("FFmpeg service returned invalid JSON", status: response.code.to_i, code: "malformed_response",
                                                              retryable: true)
    end

    def to_job(response)
      data = parse_json(response)
      result = data["result"]&.then do |r|
        Result.new(content_type: r["content_type"], size_bytes: r["size_bytes"], sha256: r["sha256"])
      end
      error = data["error"]&.then { |e| JobError.new(code: e["code"], message: e["message"], field: e["field"]) }
      Job.new(id: data["job_id"], status: data["status"], instance_id: data["instance_id"],
              created_at: data["created_at"], completed_at: data["completed_at"], expires_at: data["expires_at"],
              result: result, error: error, etag: response["ETag"],
              retry_after: response["Retry-After"]&.then { |v| Integer(v, exception: false) })
    end

    # A multipart/form-data body with the `request` part followed by the
    # `file` part, read by Net::HTTP as a stream (03, Create request).
    class Multipart
      attr_reader :content_type, :length

      def initialize(spec, chunks, size, filename:, content_type:)
        boundary = "signalcraft-#{SecureRandom.hex(16)}"
        @content_type = "multipart/form-data; boundary=#{boundary}"
        name = (filename.to_s.empty? ? "input" : filename.to_s).gsub(/["\\\r\n]/, "_")[0, 255]
        head = +"--#{boundary}\r\n"
        head << "Content-Disposition: form-data; name=\"request\"\r\nContent-Type: application/json\r\n\r\n"
        head << JSON.generate(spec) << "\r\n--#{boundary}\r\n"
        head << "Content-Disposition: form-data; name=\"file\"; filename=\"#{name}\"\r\n"
        head << "Content-Type: #{content_type}\r\n" if content_type.to_s.match?(%r{\A[\w.+-]+/[\w.+-]+\z})
        head << "\r\n"
        tail = "\r\n--#{boundary}--\r\n".b
        @parts = Enumerator.new do |parts|
          parts << head.b
          chunks.each { |chunk| parts << chunk }
          parts << tail
        end
        @length = head.bytesize + size + tail.bytesize
        @buffer = +"".b
      end

      # IO#read contract used by Net::HTTP's body_stream.
      def read(length = nil, outbuf = nil)
        while (length.nil? || @buffer.bytesize < length) && (part = next_part)
          @buffer << part.b
        end
        data = length ? @buffer.slice!(0, length) : @buffer.slice!(0..)
        return nil if data.empty? && length&.positive?

        outbuf ? outbuf.replace(data) : data
      end

      private

      def next_part
        @parts.next
      rescue StopIteration
        nil
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::FfmpegClient
# ============================================================================
#
# SignalCraft::FfmpegClient (this file)
#   API
#   RETRYABLE_JOB_ERRORS      Asynchronous job errors that may succeed on resubmission.
#   RETRYABLE_HTTP_CODES      Synchronous HTTP errors worth retrying with backoff.
#   RETRYABLE_HTTP_STATUSES
#   NETWORK_ERRORS
#   Result (content_type, size_bytes, sha256)
#   JobError (code, message, field)
#   retryable?
#   Job (id, status, instance_id, created_at, completed_at, expires_at, result, error, etag, retry_after)  One
#                             job resource.
#   pending?
#   completed?
#   failed?
#   gone?                     Cancelled by the server (shutdown or drain), expired or deleted: nothing to
#                             download.
#   base_url (readers)
#   initialize(base_url:, api_key:, open_timeout:, read_timeout:, write_timeout:)
#   capabilities              Installed operations, formats, limits, API version and instance_id.
#   submit                    Submits one job.
#   job(id, etag: nil)        Current job state.
#   download(id, offset: 0, &block)  Streams the completed result to the block, from byte `offset` onwards (one
#                             byte range, for resuming).
#   delete(id)                Cancels and removes a job.
#   (private)
#   path(suffix)
#   job_path(id)
#   request(req, expect: [200], &block)
#   error_for(response)
#   parse_json(response)
#   to_job(response)
#
# SignalCraft::FfmpegClient::Error
#   status, code, field, retry_after, request_id (readers)
#   initialize(message, status:, code:, field:, retryable:, retry_after:, request_id:)
#   retryable?
#   not_found?                The job is unknown here, e.g.
#   gone?                     Expired or deleted tombstone (410).
#
# SignalCraft::FfmpegClient::Multipart
#   content_type, length (readers)
#   initialize(spec, chunks, size, filename:, content_type:)
#   read(length = nil, outbuf = nil)  IO#read contract used by Net::HTTP's body_stream.
#   (private)
#   next_part
