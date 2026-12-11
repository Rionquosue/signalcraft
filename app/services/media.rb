# frozen_string_literal: true

# Media validation and variants through the FFmpeg service (design
# specifications/02, Media library and Validation, previews and processing; 03).
module Media
  # Output format to the media kind of the result.
  OUTPUT_KINDS = {
    "mp4" => "video", "webm" => "video", "jpg" => "image", "png" => "image",
    "m4a" => "audio", "mp3" => "audio", "opus" => "audio"
  }.freeze

  # The small picture shown for a video or a large image on the Media page
  # and on queue cards (11-4; 05, Queue card anatomy).
  THUMBNAIL_KEY = "thumbnail-480"
  THUMBNAIL_WIDTH = 480
  MIN_THUMBNAIL_SIDE = 16
  MAX_THUMBNAIL_SIDE = 4096
  THUMBNAIL_GEOMETRY_ERRORS = %w[invalid_parameter upscale_not_allowed].freeze

  # The FFmpeg service runs FFmpeg with `-max_alloc` set to 64 MiB, so it
  # needs headroom beyond the frame itself. A 16-bit RGBA PNG near
  # 8.4 megapixels can reach that ceiling.
  MAX_DECODED_FRAME_BYTES = 64 * 1024 * 1024

  # Bytes per pixel FFmpeg decodes a PNG to, by IHDR colour type: grey, RGB,
  # palette, grey + alpha, RGBA. 16-bit images take twice as much, except
  # palette images, which are never 16-bit.
  PNG_CHANNELS = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }.freeze

  class << self
    def thumbnail?(asset) = asset.variant_key.to_s.start_with?("thumbnail-")

    # Queues the small picture for a ready original: a 480-pixel-wide frame
    # from about a second into a video, or a 480-pixel-wide copy of an image
    # wider than that (PNG stays PNG to keep transparency). Protected images
    # get none (07): they are shown as uploaded. Returns nil when none is needed.
    def request_thumbnail!(asset)
      return nil if asset.protection_declared?

      meta = asset.metadata || {}
      size = thumbnail_size(meta)
      return unless size

      case asset.media_kind
      when "video"
        timestamp = [1.0, meta["duration_seconds"].to_f / 2].min.round(2)
        operation, format = "thumbnail", "jpg"
        parameters = size.merge("timestamp_seconds" => timestamp, "fit" => "contain")
      when "image"
        return unless meta["width"].to_i > THUMBNAIL_WIDTH && decodable?(asset)

        operation = "resize"
        format = asset.content_type == "image/jpeg" ? "jpg" : "png"
        parameters = size.merge("fit" => "contain")
      else
        return
      end

      # A corrected size can replace an old geometry failure once. An
      # unchanged request must not keep retrying deliberate encoder limits.
      previous_failure = asset.processing_requests.where(variant_key: THUMBNAIL_KEY, state: "failed",
                                                          error_code: THUMBNAIL_GEOMETRY_ERRORS)
                              .order(created_at: :desc).first
      return if previous_failure&.parameters == parameters

      request!(asset, operation: operation, output_format: format, variant_key: THUMBNAIL_KEY, parameters: parameters)
    end

    # Backfill missing previews and retry old geometry failures only when
    # the current sizing rules produce different parameters.
    def request_missing_thumbnails!(limit: 10)
      asked = ProcessingRequest.where(variant_key: THUMBNAIL_KEY)
                               .where.not(state: "failed", error_code: THUMBNAIL_GEOMETRY_ERRORS)
                               .select(:source_asset_id)
      MediaAsset.where(kind: "original", state: "ready", protection_declared: false, missing_at: nil)
                .where("media_kind = 'video' OR (media_kind = 'image' AND (metadata->>'width')::int > ?)", THUMBNAIL_WIDTH)
                .where.not(id: asked).find_each.lazy
                .filter_map { |asset| request_thumbnail!(asset) }.first(limit)
    end

    # Whether the FFmpeg service can decode this image (MAX_DECODED_FRAME_BYTES).
    def decodable?(asset)
      meta = asset.metadata || {}
      meta["width"].to_i * meta["height"].to_i * decoded_bytes_per_pixel(asset) < MAX_DECODED_FRAME_BYTES
    end

    # PNGs from their header; JPEGs decode to at most 3 bytes a pixel; 4 for
    # anything else (WebP, GIF). A PNG that can't be read counts as RGBA.
    def decoded_bytes_per_pixel(asset)
      case asset.content_type
      when "image/jpeg" then 3
      when "image/png" then png_bytes_per_pixel(asset)
      else 4
      end
    end

    def png_bytes_per_pixel(asset)
      header = Library.reader(asset, length: 26).to_a.join
      return 4 unless header.bytesize == 26 && header.start_with?("\x89PNG".b)

      depth = header.getbyte(24)
      PNG_CHANNELS.fetch(header.getbyte(25), 4) * (depth == 16 ? 2 : 1)
    rescue Library::Missing
      4
    end

    # The ready small picture for a video or image, or nil.
    def thumbnail_for(asset)
      asset.variants.find { |variant| variant.variant_key == THUMBNAIL_KEY && variant.ready? }
    end

    # Fit the source within the encoder limits without distortion. The
    # contain filter pads a short side when the source is unusually narrow.
    def thumbnail_size(meta)
      width, height = meta.values_at("width", "height").map(&:to_i)
      return unless width.positive? && height.positive? && [width, height].max >= MIN_THUMBNAIL_SIDE

      scale = [1.0, THUMBNAIL_WIDTH.fdiv(width), MAX_THUMBNAIL_SIDE.fdiv(height)].min
      sides = [width, height].map do |side|
        even = 2 * (side * scale / 2).round
        [[even, side - side % 2].min, MIN_THUMBNAIL_SIDE].max
      end
      { "width" => sides[0], "height" => sides[1] }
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
#   THUMBNAIL_KEY             The small picture shown for a video or a large image on the Media page and on
#                             queue cards (11-4; 05, Queue card anatomy).
#   THUMBNAIL_WIDTH
#   MIN_THUMBNAIL_SIDE, MAX_THUMBNAIL_SIDE  Encoder limits a small picture's sides are kept within.
#   THUMBNAIL_GEOMETRY_ERRORS  Error codes of a thumbnail refused for its size; retried only with corrected sizes.
#   MAX_DECODED_FRAME_BYTES   The largest frame the FFmpeg service can decode (its `-max_alloc`, 64 MiB).
#   PNG_CHANNELS              Bytes per pixel FFmpeg decodes a PNG to, by IHDR colour type.
#   self.thumbnail?(asset)
#   self.request_thumbnail!(asset)  Queues the small picture for a ready original; nil when none is needed.
#   self.request_missing_thumbnails!(limit: 10)  Backfill missing previews or correct a prior geometry failure.
#   self.decodable?(asset)    Whether the FFmpeg service can decode this image (MAX_DECODED_FRAME_BYTES).
#   self.decoded_bytes_per_pixel(asset)  PNGs from their header; 3 for JPEG; 4 for anything else.
#   self.png_bytes_per_pixel(asset)
#   self.thumbnail_for(asset) The ready small picture for a video or image, or nil.
#   self.thumbnail_size(meta)  Even dimensions in the permitted range, preserving aspect ratio when possible.
#   self.client               The configured client, or nil when FFMPEG_API_KEY_FILE is not set (media work then
#                             waits; text-only publishing is unaffected).
#   self.variant_metadata(request)  What a modified version is known to be without probing it: requested or
#                             source size, and the source's duration for video.
#   self.validate!(asset)     Queues validation of an uploaded original: a `metadata` request whose result sets
#                             the asset's verified type, kind and probe data.
#   self.request!(source, operation:, output_format:, variant_key:, parameters:)  Queues one variant of a ready
#                             asset, or returns the live request that already exists for the same variant key.
#   self.reuse_variant(source, operation, output_format, variant_key, parameters)  A completed request whose
#                             result indexes another workspace's existing file for this version of the same
#                             source file; nil when there is none.
