# frozen_string_literal: true

# Media validation and variants through the FFmpeg service (design
# specifications/02, Media library and Validation, previews and processing; 03).
module Media
  # Output format to the media kind of the result.
  OUTPUT_KINDS = {
    "mp4" => "video", "webm" => "video", "jpg" => "image", "png" => "image",
    "m4a" => "audio", "mp3" => "audio", "opus" => "audio"
  }.freeze

  # The frame shown for a video on the Media page (11-4).
  THUMBNAIL_KEY = "thumbnail-480"

  class << self
    def thumbnail?(asset) = asset.variant_key.to_s.start_with?("thumbnail-")

    # Queues a 480-pixel-wide frame from about a second in.
    def request_thumbnail!(video)
      meta = video.metadata || {}
      width = 480
      height = meta["width"].to_i.positive? && meta["height"].to_i.positive? ? (480.0 * meta["height"] / meta["width"]).round : 270
      height += 1 if height.odd?
      at = [1.0, meta["duration_seconds"].to_f / 2].min
      request!(video, operation: "thumbnail", output_format: "jpg", variant_key: THUMBNAIL_KEY,
                      parameters: { "timestamp_seconds" => at.round(2), "width" => width, "height" => height, "fit" => "cover" })
    end

    def thumbnail_for(video)
      video.variants.find { |variant| variant.variant_key == THUMBNAIL_KEY && variant.ready? }
    end

    # The configured client, or nil when FFMPEG_API_KEY_FILE is not set
    # (media work then waits; text-only publishing is unaffected).
    def client
      settings = SignalCraft.settings
      return nil if settings.ffmpeg_api_key.to_s.empty?

      SignalCraft::FfmpegClient.new(base_url: settings.ffmpeg_base_url, api_key: settings.ffmpeg_api_key)
    end

    # What a modified version is known to be without probing it: the size
    # requested (addons ask for the source's aspect ratio), else the source's,
    # and the source's duration for video. Addons read it when deciding whether
    # a copy fits, and Bluesky sends it as the aspect ratio.
    def variant_metadata(request)
      kind = OUTPUT_KINDS[request.output_format]
      return nil unless %w[image video].include?(kind)

      source = request.source_asset.metadata || {}
      width, height = (request.parameters || {}).values_at("width", "height")
      width, height = source.values_at("width", "height") unless width && height
      metadata = { "width" => width, "height" => height }
      metadata["duration_seconds"] = source["duration_seconds"] if kind == "video" && source["duration_seconds"]
      metadata.compact.presence
    end

    # Queues validation of an uploaded original: a `metadata` request whose
    # result sets the asset's verified type, kind and probe data.
    def validate!(asset)
      MediaAsset.transaction do
        asset.lock!
        raise ArgumentError, "only an uploaded original can be validated" unless asset.original? && asset.uploaded?

        asset.update!(state: "validating")
        request!(asset, operation: "metadata", output_format: "json", variant_key: "metadata")
      end
    end

    # Queues one variant of a ready asset, or returns the live request that
    # already exists for the same variant key. When another workspace already
    # has this version of the same library file, that file is indexed for
    # this workspace instead (02, Index of modified versions).
    def request!(source, operation:, output_format:, variant_key:, parameters: {})
      if operation != "metadata" && source.protection_declared?
        # Protected images are published as uploaded (07); no adjusted copies.
        raise ArgumentError, "a protected image cannot have variants"
      end

      live = source.processing_requests.active.or(source.processing_requests.where(state: "completed"))
      live.find_by(variant_key: variant_key) ||
        (operation != "metadata" && reuse_variant(source, operation, output_format, variant_key, parameters)) ||
        ProcessingRequest.create!(workspace_id: source.workspace_id, source_asset: source, operation: operation,
                                  output_format: output_format, parameters: parameters, variant_key: variant_key,
                                  state: "pending", next_attempt_at: Time.current)
    end

    # A completed request whose result indexes another workspace's existing
    # file for this version of the same source file; nil when there is none.
    def reuse_variant(source, operation, output_format, variant_key, parameters)
      return nil if source.library_path.nil?

      existing = MediaAsset.where(kind: "variant", state: "ready", variant_key: variant_key, missing_at: nil,
                                  source_asset_id: MediaAsset.where(library_path: source.library_path).select(:id))
                           .where.not(workspace_id: source.workspace_id).order(:ready_at)
                           .find { |asset| Library.exist?(asset) }
      return nil unless existing

      MediaAsset.transaction do
        copy = MediaAsset.create!(
          workspace_id: source.workspace_id, kind: "variant", source_asset: source, source_protection_declared: false,
          variant_key: variant_key, state: "ready", byte_size: existing.byte_size, sha256: existing.sha256,
          content_type: existing.content_type, media_kind: existing.media_kind, metadata: existing.metadata,
          library_path: existing.library_path, ready_at: Time.current
        )
        ProcessingRequest.create!(workspace_id: source.workspace_id, source_asset: source, operation: operation,
                                  output_format: output_format, parameters: parameters, variant_key: variant_key,
                                  state: "completed", result_asset: copy, completed_at: Time.current)
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media
# ============================================================================
#
# Media (this file)
#   OUTPUT_KINDS              Output format to the media kind of the result.
#   THUMBNAIL_KEY             The frame shown for a video on the Media page (11-4).
#   self.thumbnail?(asset)
#   self.request_thumbnail!(video)  Queues a 480-pixel-wide frame from about a second in.
#   self.thumbnail_for(video)
#   self.client               The configured client, or nil when FFMPEG_API_KEY_FILE is not set (media work then
#                             waits; text-only publishing is unaffected).
#   self.validate!(asset)     Queues validation of an uploaded original: a `metadata` request whose result sets
#                             the asset's verified type, kind and probe data.
#   self.request!(source, operation:, output_format:, variant_key:, parameters:)  Queues one variant of a ready
#                             asset, or returns the live request that already exists for the same variant key.
#   self.reuse_variant(source, operation, output_format, variant_key, parameters)  A completed request whose
#                             result indexes another workspace's existing file for this version of the same
#                             source file; nil when there is none.
