# frozen_string_literal: true

require "digest"

module Media
  # Advances due processing requests through the FFmpeg service (design
  # specifications/02, Validation, previews and processing; 03, Client
  # recovery; 08, processing_requests):
  #
  #   pending/submitting -> submitted -> downloading -> completed
  #
  # A request is claimed by moving its `next_attempt_at` a lease ahead under
  # SKIP LOCKED. That lease value is the fence: every later write requires it
  # to be unchanged, so a worker that outlived its lease writes nothing.
  # The source file is streamed from the media library to the service, and
  # the result streamed into the library's hidden .incoming folder. Once its
  # size and SHA-256 match the service's, it is moved to its modified-version
  # name beside the source (02, Media library) and committed. The remote copy
  # is deleted only after that commit.
  class Processor
    LEASE = 10.minutes
    MAX_ATTEMPTS = 5
    POLL_INTERVAL = 2.seconds
    BUSY_WAIT = 5 # seconds
    METADATA_LIMIT = 1.megabyte
    # Media problems found while validating an original reject it for good.
    REJECTING_ERRORS = %w[invalid_media unsupported_media duration_exceeded dimensions_exceeded duplicate_media].freeze

    class LostLease < StandardError; end

    attr_reader :client, :now

    def initialize(client: Media.client, now: Time.current)
      @client = client
      @now = now
    end

    # Processes due requests one at a time; returns how many were advanced.
    def run(limit: 20)
      return 0 unless client

      abandon_overdue
      ProcessingRequest.due(now).order(:next_attempt_at).limit(limit).pluck(:id).count do |id|
        (request = claim(id)) && advance(request)
      end
    end

    # Requests active longer than the deadline are abandoned (11-5): the
    # remote job is deleted when known, a result in progress fails, and a
    # validation leaves its original failed so it can be tried again.
    def abandon_overdue
      deadline = now - SignalCraft.settings.media_processing_deadline_minutes.minutes
      ProcessingRequest.active.where(created_at: ...deadline).pluck(:id).each do |id|
        ProcessingRequest.transaction do
          request = ProcessingRequest.lock("FOR UPDATE SKIP LOCKED").find_by(id: id)
          next unless request&.active?

          begin
            client.delete(request.remote_job_id) if request.remote_job_id
          rescue SignalCraft::FfmpegClient::Error
            nil
          end
          request.update!(state: "abandoned", error_code: "deadline_exceeded", next_attempt_at: nil, completed_at: Time.current)
          if (result = request.result_asset) && result.uploading?
            result.update!(state: "failed")
            Library.discard(Library.incoming_path(result.id))
          end
          source = request.source_asset
          source.update!(state: "failed") if request.metadata? && source.validating?
        end
      end
    end

    # Locks the request with SKIP LOCKED and takes the lease. Nil when
    # another worker holds it or it is no longer due.
    def claim(id)
      ProcessingRequest.transaction do
        request = ProcessingRequest.lock("FOR UPDATE SKIP LOCKED").find_by(id: id)
        next nil unless request&.active? && request.next_attempt_at && request.next_attempt_at <= now

        request.update!(next_attempt_at: lease_until)
        request
      end
    end

    def advance(request)
      @request = request
      @lease = request.next_attempt_at
      case request.state
      when "pending", "submitting" then submit
      when "submitted" then poll
      when "downloading" then download
      end
      true
    rescue SignalCraft::FfmpegClient::Error => e
      handle_http_error(e)
      true
    rescue LostLease
      false
    end

    private

    attr_reader :request

    def lease_until = (now + LEASE).change(usec: 0)

    # Writes only while this worker's lease is still the request's.
    def fenced_update!(**attributes)
      # Stored to the microsecond, so the next fence compares equal.
      attributes[:next_attempt_at] = attributes[:next_attempt_at]&.floor(6) if attributes.key?(:next_attempt_at)
      count = ProcessingRequest.where(id: request.id, next_attempt_at: @lease)
                               .update_all(attributes.merge(updated_at: Time.current))
      raise LostLease if count.zero?

      request.assign_attributes(attributes)
      @lease = attributes.fetch(:next_attempt_at, @lease)
      request.clear_changes_information
    end

    # --- Submission ----------------------------------------------------------------

    def submit
      source = request.source_asset
      unless source.sha256 && %w[uploaded validating ready].include?(source.state)
        return fail!("source_unavailable")
      end

      return fail!("source_unavailable") unless Library.exist?(source)

      fenced_update!(state: "submitting", attempt_count: request.attempt_count + 1)
      job = client.submit(operation: request.operation, output_format: request.output_format,
                          parameters: request.parameters, size: source.byte_size, sha256: source.sha256.unpack1("H*"),
                          chunks: Library.reader(source), idempotency_key: request.idempotency_key,
                          filename: source.original_filename, content_type: source.declared_content_type)
      fenced_update!(state: "submitted", remote_job_id: job.id, remote_instance_id: job.instance_id,
                     remote_deleted_at: nil, next_attempt_at: poll_at(job.retry_after))
    end

    # --- Polling -------------------------------------------------------------------

    def poll
      job = client.job(request.remote_job_id)
      if job.pending?
        fenced_update!(next_attempt_at: poll_at(job.retry_after))
      elsif job.completed?
        request.metadata? ? finish_metadata(job) : start_download(job)
      elsif job.failed?
        job_failed(job.error)
      else
        resubmit(job.status) # cancelled by a server shutdown, or already expired
      end
    end

    def job_failed(error)
      code = error&.code || "processing_failed"
      error&.retryable? ? resubmit(code, backoff: true) : fail!(code)
    end

    # Starts a fresh remote job under a new idempotency key, or fails with
    # `reason` once the attempts are used up. The old remote job is deleted
    # first when possible; otherwise it expires on its own.
    def resubmit(reason, backoff: false)
      return fail!(reason, retryable: true) if request.attempt_count >= MAX_ATTEMPTS

      forget_remote_job
      fenced_update!(state: "pending", idempotency_key: ProcessingRequest.new_idempotency_key, remote_job_id: nil,
                     remote_instance_id: nil, next_attempt_at: backoff ? backoff_at : now)
    end

    def forget_remote_job
      client.delete(request.remote_job_id) if request.remote_job_id
    rescue SignalCraft::FfmpegClient::Error
      nil
    end

    # --- Results -------------------------------------------------------------------

    def finish_metadata(job)
      body = +"".b
      client.download(request.remote_job_id) do |segment|
        body << segment
        raise SignalCraft::FfmpegClient::Error.new("metadata too large", code: "output_too_large") if
          body.bytesize > METADATA_LIMIT
      end
      verify!(job.result, body.bytesize, Digest::SHA256.hexdigest(body))
      source = request.source_asset
      description = Probe.describe(JSON.parse(body), declared_type: source.declared_content_type)
      return fail!("unsupported_media") unless description

      lease = @lease
      ProcessingRequest.transaction do
        source.lock!
        fenced_update!(state: "completed", completed_at: Time.current, next_attempt_at: nil, error_code: nil)
        if source.validating?
          source.update!(state: "ready", content_type: description.content_type, media_kind: description.media_kind,
                         metadata: description.metadata, ready_at: Time.current)
        end
      end
      source.reload
      Media.request_thumbnail!(source) if source.ready? && source.media_video? && !source.protection_declared?
      delete_remote
    rescue JSON::ParserError
      fail!("malformed_result")
    rescue ActiveRecord::RecordNotUnique
      # The workspace already has a ready original with these bytes; reuse it
      # instead (deduplication, 02). The transaction rolled back, so the lease is unchanged.
      @lease = lease
      request.reload
      fail!("duplicate_media")
    end

    def start_download(job)
      result = job.result
      asset = request.result_asset
      unless asset&.uploading?
        asset = MediaAsset.create!(workspace_id: request.workspace_id, kind: "variant", source_asset: request.source_asset,
                                   source_protection_declared: false, variant_key: request.variant_key, state: "uploading",
                                   byte_size: result.size_bytes, original_filename: nil)
      end
      fenced_update!(state: "downloading", result_asset_id: asset.id)
      download(job)
    end

    # Streams the result into the library's .incoming folder, resuming after
    # the bytes already received, then verifies it, moves it to its
    # modified-version name and commits it.
    def download(job = client.job(request.remote_job_id))
      return resubmit(job.status) unless job.completed?

      asset = request.result_asset
      expected = job.result
      incoming = Library.incoming_path(asset.id)
      File.open(incoming, "ab") do |file|
        client.download(request.remote_job_id, offset: file.size) { |segment| file.write(segment) }
      end
      size, sha256 = Library.digest(incoming)
      # A corrupt result is fetched again from the start.
      verify!(expected, size, sha256) { Library.discard(incoming) }

      path = Library.place!(incoming, modified_name)
      ProcessingRequest.transaction do
        asset.update!(state: "ready", sha256: [sha256].pack("H*"), byte_size: size, content_type: expected.content_type,
                      media_kind: Media::OUTPUT_KINDS.fetch(request.output_format), ready_at: Time.current,
                      library_path: path, metadata: variant_metadata)
        fenced_update!(state: "completed", completed_at: Time.current, next_attempt_at: nil, error_code: nil)
      end
      delete_remote
    end

    # What a modified version is known to be without probing it: the size
    # requested (addons ask for the source's aspect ratio), else the source's,
    # and the source's duration for video. Addons read it when deciding whether
    # a copy fits, and Bluesky sends it as the aspect ratio.
    def variant_metadata
      kind = Media::OUTPUT_KINDS[request.output_format]
      return nil unless %w[image video].include?(kind)

      source = request.source_asset.metadata || {}
      width, height = (request.parameters || {}).values_at("width", "height")
      width, height = source.values_at("width", "height") unless width && height
      metadata = { "width" => width, "height" => height }
      metadata["duration_seconds"] = source["duration_seconds"] if kind == "video" && source["duration_seconds"]
      metadata.compact.presence
    end

    # tortilla.png -> tortilla_modified_webp_1920x1080.webp: the requested
    # size, else the source's own for video and image results; none for audio.
    def modified_name
      source = request.source_asset
      parameters = request.parameters || {}
      width, height = parameters.values_at("width", "height")
      unless width && height
        width, height = (source.metadata || {}).values_at("width", "height") unless Media::OUTPUT_KINDS[request.output_format] == "audio"
      end
      Library.modified_name(source.library_path, format: request.output_format, width: width, height: height)
    end

    def verify!(expected, size, sha256)
      return if expected && expected.size_bytes == size && expected.sha256 == sha256

      yield if block_given?
      raise SignalCraft::FfmpegClient::Error.new("result does not match its checksum", code: "result_checksum_mismatch",
                                                                                        retryable: true)
    end

    # Best effort: the periodic cleanup retries anything left behind.
    def delete_remote
      client.delete(request.remote_job_id)
      request.update_columns(remote_deleted_at: Time.current)
    rescue SignalCraft::FfmpegClient::Error
      nil
    end

    # --- Failures ------------------------------------------------------------------

    def handle_http_error(error)
      if error.not_found? || error.gone? || error.code == "result_unavailable"
        # The job was lost in a processor restart, expired or was removed:
        # resubmit from the library original (03, Client recovery).
        resubmit(error.code)
      elsif busy?(error)
        # The service turned the work away for now (01, Concurrency and
        # capacity): wait as told without using up an attempt. The processing
        # deadline still bounds the wait.
        attempts = request.submitting? ? request.attempt_count - 1 : request.attempt_count
        fenced_update!(state: request.submitting? ? "pending" : request.state, attempt_count: attempts,
                       next_attempt_at: busy_until(error.retry_after))
      elsif error.retryable? && request.attempt_count < MAX_ATTEMPTS
        # Submission already counted its attempt; failed polls and downloads count here.
        attempts = request.submitting? ? request.attempt_count : request.attempt_count + 1
        fenced_update!(state: request.submitting? ? "pending" : request.state, attempt_count: attempts,
                       next_attempt_at: backoff_at(error.retry_after))
      else
        fail!(error.code, retryable: error.retryable?)
      end
    end

    def fail!(code, retryable: false)
      ProcessingRequest.transaction do
        fenced_update!(state: "failed", error_code: code.to_s[0, 64], retryable: retryable, next_attempt_at: nil,
                       completed_at: Time.current)
        request.result_asset&.then do |asset|
          next unless asset.uploading?

          asset.update!(state: "failed")
          Library.discard(Library.incoming_path(asset.id))
        end
        reject_source(code) if request.metadata?
      end
    end

    def reject_source(code)
      source = request.source_asset
      source.reload.lock!
      return unless source.validating?

      if REJECTING_ERRORS.include?(code)
        source.update!(state: "rejected", rejection_code: code)
      else
        source.update!(state: "failed")
      end
    end

    def poll_at(retry_after = nil)
      now + (retry_after || POLL_INTERVAL).to_f + rand * 0.5
    end

    # 429 (this consumer's job or rate limit) and 503 capacity_exhausted
    # (03, Synchronous HTTP errors) are back-pressure, not failures.
    def busy?(error)
      error.status == 429 || (error.status == 503 && error.code == "capacity_exhausted")
    end

    # Retry-After, at least BUSY_WAIT, with jitter so waiting requests spread out.
    def busy_until(retry_after)
      delay = [retry_after.to_i, BUSY_WAIT].max
      now + delay + rand * delay * 0.5
    end

    # Capped exponential backoff with jitter: about 10 s, 20 s, 40 s, 80 s, 160 s.
    def backoff_at(retry_after = nil)
      delay = [10 * (2**[request.attempt_count - 1, 0].max), 300].min
      now + [delay, retry_after.to_i].max + rand * delay * 0.2
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Processor
# ============================================================================
#
# Media::Processor (this file)
#   LEASE
#   MAX_ATTEMPTS
#   POLL_INTERVAL
#   METADATA_LIMIT
#   REJECTING_ERRORS          Media problems found while validating an original reject it for good.
#   client, now (readers)
#   initialize(client: Media.client, now: Time.current)
#   run(limit: 20)            Processes due requests one at a time; returns how many were advanced.
#   abandon_overdue           Requests active longer than the deadline are abandoned (11-5): the remote job is
#                             deleted when known, a result in progress fails, and a validation leaves its
#                             original failed so it can be tried again.
#   claim(id)                 Locks the request with SKIP LOCKED and takes the lease.
#   advance(request)
#   (private)
#   request (readers)
#   lease_until
#   fenced_update!(**attributes)  Writes only while this worker's lease is still the request's.
#   submit
#   poll
#   job_failed(error)
#   resubmit(reason, backoff: false)  Starts a fresh remote job under a new idempotency key, or fails with
#                             `reason` once the attempts are used up.
#   forget_remote_job
#   finish_metadata(job)
#   start_download(job)
#   download(job = client.job(request.remote_job_id)  Streams the result into the library's .incoming folder,
#                             resuming after the bytes already received, then verifies it, moves it to its
#                             modified-version name and commits it.
#   modified_name             tortilla.png -> tortilla_modified_webp_1920x1080.webp: the requested size, else
#                             the source's own for video and image results; none for audio.
#   verify!(expected, size, sha256)
#   delete_remote             Best effort: the periodic cleanup retries anything left behind.
#   handle_http_error(error)
#   fail!(code, retryable: false)
#   reject_source(code)
#   poll_at(retry_after = nil)
#   backoff_at(retry_after = nil)  Capped exponential backoff with jitter: about 10 s, 20 s, 40 s, 80 s, 160 s.
