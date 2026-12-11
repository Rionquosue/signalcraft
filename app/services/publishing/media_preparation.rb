# frozen_string_literal: true

module Publishing
  # Prepares a claimed attempt's media before anything is sent (design
  # specifications/04, Remote media handles and "The host calls prepare_media
  # for each asset before publish"; 02, Validation, previews and processing;
  # 07 for protected images).
  #
  # For each item of the snapshot, in order:
  #   1. the addon may ask for an adjusted copy (`media_variant`), which the
  #      host makes with the FFmpeg service; a protected image never gets one
  #      and is blocked instead;
  #   2. a ready remote handle for this account and asset is reused until it
  #      expires; otherwise the addon's `prepare_media` uploads it, possibly
  #      returning pending with a checkpoint to poll later.
  #
  # Returns a Result: ready with the handles, waiting until a time, or
  # blocked with a reason. Addon errors propagate, marked not submitted.
  class MediaPreparation
    SP = SignalCraft::SocialPublisher
    VARIANT_POLL = 5.seconds
    VARIANT_ROUNDS = 3

    Result = Struct.new(:status, :handles, :wait_until, :reason, :message, keyword_init: true) do
      def ready? = status == :ready
      def waiting? = status == :waiting
    end

    def initialize(attempt, addon:, context:, now: Time.current)
      @attempt = attempt
      @addon = addon
      @context = context
      @now = now
      @account = attempt.post_target.social_account
    end

    def run
      items = Array(@attempt.snapshot["media"])
      return Result.new(status: :ready, handles: []) if items.empty?
      unless @addon.respond_to?(:prepare_media)
        return blocked("media_unavailable", "This provider's addon can't send media yet.")
      end

      handles = []
      waits = []
      prepared_hashes = []
      items.each do |item|
        asset = MediaAsset.find_by(id: item["media_asset_id"], workspace_id: @account.workspace_id)
        unless asset&.ready? && asset.sha256&.unpack1("H*") == item["sha256"]
          return blocked("media_unavailable", "A media file changed or is no longer available.")
        end

        sendable = sendable_asset(asset, item)
        return sendable if sendable.is_a?(Result) && !sendable.waiting?
        next waits << sendable.wait_until if sendable.is_a?(Result)

        prepared_hashes.concat(RepostReview.hashes(sendable))
        handle = remote_handle(sendable, item)
        handle.is_a?(Time) ? waits << handle : handles << { "position" => item["position"], "handle" => handle,
                                                             "alt_text" => item["alt_text"] }
      end
      return Result.new(status: :waiting, wait_until: waits.min) if waits.any?

      PublishedFingerprint.record!(@attempt, additional_hashes: prepared_hashes)
      Result.new(status: :ready, handles: handles)
    rescue SP::Error => e
      raise e.not_submitted!
    end

    # The MediaInput for an asset, streaming from its library file.
    def self.input(asset, alt_text: nil)
      metadata = asset.metadata.presence || recorded_size(asset) || {}
      SP::MediaInput.new(
        asset_id: asset.id, content_type: asset.content_type, byte_size: asset.byte_size,
        sha256: asset.sha256.unpack1("H*"), media_kind: asset.media_kind, width: metadata["width"],
        height: metadata["height"], duration_seconds: metadata["duration_seconds"],
        protection_declared: asset.protection_declared?, alt_text: alt_text,
        opener: ->(offset) { Media::Preview.new(asset).respond(offset.positive? ? "bytes=#{offset}-" : nil, cap: asset.byte_size).body }
      )
    end

    # A copy made before copies recorded their size: worked out from the
    # request that made it.
    def self.recorded_size(asset)
      return nil unless asset.kind == "variant"

      request = ProcessingRequest.find_by(result_asset_id: asset.id)
      request && Media.variant_metadata(request)
    end

    private

    # The asset to send: the original, or the adjusted copy the addon asks for.
    # A copy is offered to the addon again, so one that still misses a limit
    # (a JPEG over the byte cap, which only shows once it's made) gets a
    # further copy, up to VARIANT_ROUNDS times (02-5, size-capped variants).
    def sendable_asset(asset, item)
      return missing(asset) unless Media::Library.exist?(asset)
      current = asset
      crop = @attempt.snapshot.dig("provider_options", VideoCrop::KEY, asset.id)
      if crop && asset.media_video?
        current = VideoCrop.approved_result(asset, crop)
        return blocked("media_unavailable", "Review and approve the cropped video before publishing.") unless current

        MediaAssetTarget.record!(current, @account.plugin_id)
      end
      return current unless @addon.respond_to?(:media_variant)

      VARIANT_ROUNDS.times do
        spec = @addon.media_variant(context: @context, media: self.class.input(current, alt_text: item["alt_text"]))
        return current unless spec

        if asset.protection_declared?
          return blocked("protected_media_incompatible",
                         "This image is declared protected, so it is published only as uploaded, and #{platform} can't accept it as it is.")
        end

        variant = variant_of(current, spec.transform_keys(&:to_sym))
        return variant if variant.is_a?(Result)

        current = variant
      end
      blocked("media_unavailable", "#{platform} needs a smaller copy of this file than could be made.")
    rescue TargetOptions::Invalid => error
      blocked("media_unavailable", error.message)
    end

    # The finished copy `spec` describes, or a Result to wait or block with.
    # A copy that already failed for this publish request blocks it (Media.request!
    # would start another); rescheduling makes a new request, which tries again.
    def variant_of(source, spec)
      latest = source.processing_requests.where(variant_key: spec.fetch(:variant_key)).order(:created_at).last
      if latest && %w[failed abandoned].include?(latest.state) && latest.created_at >= @attempt.publish_intent.created_at
        return blocked("media_unavailable", "An adjusted copy for #{platform} could not be made (#{latest.error_code}).")
      end

      request = Media.request!(source, operation: spec.fetch(:operation), output_format: spec.fetch(:output_format),
                                       parameters: spec.fetch(:parameters, {}), variant_key: spec.fetch(:variant_key))
      case request.state
      when "completed"
        variant = request.result_asset
        return missing(variant) unless Media::Library.exist?(variant)

        # The index of what each modified version is for (02, Index of modified versions).
        MediaAssetTarget.record!(variant, @account.plugin_id)
        variant
      when "failed", "abandoned"
        blocked("media_unavailable", "An adjusted copy for #{platform} could not be made (#{request.error_code}).")
      else Result.new(status: :waiting, wait_until: @now + VARIANT_POLL)
      end
    end

    # A usable handle (Hash), or the Time to look again.
    def remote_handle(asset, item)
      record = RemoteMediaHandle.find_or_initialize_by(social_account_id: @account.id, media_asset_id: asset.id,
                                                       plugin_id: @account.plugin_id) do |handle|
        handle.workspace_id = @account.workspace_id
        handle.state = "pending"
        handle.next_poll_at = @now
      end
      return record.data if record.usable?(now: @now)
      return record.next_poll_at if record.persisted? && record.pending? && record.next_poll_at > @now

      checkpoint = record.persisted? && record.pending? ? record.data : nil
      result = @addon.prepare_media(context: @context, media: self.class.input(asset, alt_text: item["alt_text"]),
                                    checkpoint: checkpoint)
      record.attempt_count += 1
      if result.ready?
        record.update!(state: "ready", handle: JSON.generate(result.remote_handle), expires_at: result.expires_at,
                       next_poll_at: nil)
        result.remote_handle
      else
        poll_at = result.next_poll_at || (@now + VARIANT_POLL)
        record.update!(state: "pending", handle: JSON.generate(result.checkpoint || {}), next_poll_at: poll_at,
                       expires_at: nil)
        poll_at
      end
    end

    def blocked(reason, message) = Result.new(status: :blocked, reason: reason, message: message)

    def missing(asset)
      blocked("media_unavailable", "#{asset.file_name || 'A media file'} is missing from the media library.")
    end

    def platform = @account.plugin.manifest["name"] || @account.plugin_id
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::MediaPreparation
# ============================================================================
#
# Publishing::MediaPreparation (this file)
#   SP
#   VARIANT_POLL
#   VARIANT_ROUNDS            How many further copies are made for a copy that still misses a limit.
#   Result (status, handles, wait_until, reason, message)
#   ready?
#   waiting?
#   initialize(attempt, addon:, context:, now:)
#   run
#   self.input(asset, alt_text: nil)  The MediaInput for an asset, streaming from its library file.
#   self.recorded_size(asset) A copy made before copies recorded their size: worked out from the request that
#                             made it.
#   (private)
#   sendable_asset(asset, item)  The asset to send: the original, or the adjusted copy the addon asks for.
#   variant_of(source, spec)  The finished copy `spec` describes, or a Result to wait or block with.
#   remote_handle(asset, item)  A usable handle (Hash), or the Time to look again.
#   blocked(reason, message)
#   missing(asset)
#   platform
