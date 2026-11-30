# frozen_string_literal: true

# Media validation and variants through the FFmpeg service (design
# specifications/02, Validation, previews and processing; 03).
module Media
  # Output format to the media kind of the result.
  OUTPUT_KINDS = {
    "mp4" => "video", "webm" => "video", "jpg" => "image", "png" => "image",
    "m4a" => "audio", "mp3" => "audio", "opus" => "audio"
  }.freeze

  class << self
    # The configured client, or nil when FFMPEG_API_KEY_FILE is not set
    # (media work then waits; text-only publishing is unaffected).
    def client
      settings = SignalCraft.settings
      return nil if settings.ffmpeg_api_key.to_s.empty?

      SignalCraft::FfmpegClient.new(base_url: settings.ffmpeg_base_url, api_key: settings.ffmpeg_api_key)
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
    # already exists for the same variant key.
    def request!(source, operation:, output_format:, variant_key:, parameters: {})
      if operation != "metadata" && source.protection_declared?
        # Protected images are published as uploaded (07); no adjusted copies.
        raise ArgumentError, "a protected image cannot have variants"
      end

      live = source.processing_requests.active.or(source.processing_requests.where(state: "completed"))
      live.find_by(variant_key: variant_key) ||
        ProcessingRequest.create!(workspace_id: source.workspace_id, source_asset: source, operation: operation,
                                  output_format: output_format, parameters: parameters, variant_key: variant_key,
                                  state: "pending", next_attempt_at: Time.current)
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
#   self.client               The configured client, or nil when FFMPEG_API_KEY_FILE is not set (media work then
#                             waits; text-only publishing is unaffected).
#   self.validate!(asset)     Queues validation of an uploaded original: a `metadata` request whose result sets
#                             the asset's verified type, kind and probe data.
#   self.request!(source, operation:, output_format:, variant_key:, parameters:)  Queues one variant of a ready
#                             asset, or returns the live request that already exists for the same variant key.
