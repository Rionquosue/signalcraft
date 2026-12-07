# frozen_string_literal: true

module Media
  # Turns the FFmpeg service's sanitized `metadata` result into the asset's
  # verified content type, media kind and stored probe data. The declared
  # type only chooses between the types a detected container allows; it never
  # establishes the format (design specifications/02, Validation).
  module Probe
    KEYS = %w[format duration_seconds width height still_image video_codec audio_codec channels frame_rate].freeze

    # Detected container => [video types, audio types]; the first is the default.
    CONTAINERS = {
      "mov,mp4,m4a,3gp,3g2,mj2" => [%w[video/mp4 video/quicktime], %w[audio/mp4]],
      "matroska,webm" => [%w[video/webm video/x-matroska], %w[audio/webm]],
      "ogg" => [%w[video/ogg], %w[audio/ogg]],
      "mp3" => [[], %w[audio/mpeg]],
      "wav" => [[], %w[audio/wav]],
      "flac" => [[], %w[audio/flac]],
      "aac" => [[], %w[audio/aac]]
    }.freeze
    IMAGES = { "png_pipe" => "image/png", "jpeg_pipe" => "image/jpeg", "webp_pipe" => "image/webp" }.freeze

    Description = Struct.new(:content_type, :media_kind, :metadata, keyword_init: true)

    module_function

    # Returns a Description, or nil when the result is not something the
    # application accepts (the asset is then rejected).
    def describe(raw, declared_type: nil)
      data = raw.is_a?(Hash) ? raw.slice(*KEYS) : {}
      format = data["format"].to_s
      if (image = IMAGES[format])
        return Description.new(content_type: image, media_kind: "image", metadata: data)
      end

      video_types, audio_types = CONTAINERS[format]
      return nil unless video_types

      video = data["video_codec"].present? && !data["still_image"]
      types = video ? video_types : audio_types
      return nil if types.empty?

      type = types.include?(declared_type) ? declared_type : types.first
      Description.new(content_type: type, media_kind: video ? "video" : "audio", metadata: data)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::Probe
# ============================================================================
#
# Media::Probe (this file)
#   KEYS
#   CONTAINERS                Detected container => [video types, audio types]; the first is the default.
#   IMAGES
#   Description (content_type, media_kind, metadata)
#   describe(raw, declared_type: nil)  Returns a Description, or nil when the result is not something the
#                             application accepts (the asset is then rejected).
