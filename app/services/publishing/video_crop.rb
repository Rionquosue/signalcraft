# frozen_string_literal: true

module Publishing
  # One fixed frame, stored per attached video and publishing destination.
  module VideoCrop
    KEY = "_video_crop"
    PRESETS = {
      "landscape" => ["Landscape · 16:9", 16, 9, 120],
      "portrait" => ["Vertical · 9:16", 9, 16, 120],
      "square" => ["Square · 1:1", 1, 1, 1080],
      "feed" => ["Portrait · 4:5", 4, 5, 270]
    }.freeze

    module_function

    def clean(raw)
      preset = raw["preset"].to_s
      return if preset.empty?

      x, y = raw.values_at("x", "y").map { |value| Integer(value.to_s, exception: false) }
      unless PRESETS.key?(preset) && [x, y].all? { |value| value&.between?(0, 100) }
        raise TargetOptions::Invalid, "Choose a crop format and a position between 0 and 100."
      end

      { "preset" => preset, "x" => x, "y" => y }
    end

    def preview(asset, crop)
      return unless crop

      asset.processing_requests.where(variant_key: variant(asset, crop).fetch(:variant_key))
           .includes(:result_asset).order(:created_at).last
    end

    def ready_preview(request)
      result = request&.result_asset
      result if request&.completed? && result&.ready? && Media::Library.exist?(result)
    end

    def approved_result(asset, crop)
      result = ready_preview(preview(asset, crop))
      result if result && result.id == crop["approved_asset_id"]
    end

    def request_preview!(asset, crop)
      asset.with_lock do
        request = preview(asset, crop)
        if request&.completed? && !ready_preview(request)
          request.update!(state: "failed", error_code: "result_unavailable")
        end
        Media.request!(asset, **variant(asset, crop))
      end
    end

    def variant(asset, crop)
      _, ratio_width, ratio_height, preferred_scale = PRESETS.fetch(crop.fetch("preset"))
      source_width, source_height = asset.metadata.to_h.values_at("width", "height").map(&:to_i)
      scale = [source_width / ratio_width, source_height / ratio_height, preferred_scale].min
      scale -= scale % 2
      width, height = ratio_width * scale, ratio_height * scale
      if [width, height].min < 16
        raise TargetOptions::Invalid, "This video is too small for the selected crop."
      end

      x, y = crop.values_at("x", "y")
      { operation: "transcode", output_format: "mp4", variant_key: "crop-#{width}x#{height}-#{x}-#{y}",
        parameters: { "width" => width, "height" => height, "fit" => "cover", "crop_x" => x, "crop_y" => y } }
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::VideoCrop
# ============================================================================
#
# Publishing::VideoCrop (this file)
#   KEY                         Host-owned per-destination crop settings.
#   PRESETS                     Frame labels, aspect ratios and output ceilings.
#   clean(raw)                  Validates the submitted frame and position.
#   preview(asset, crop)        Finds the latest request for the selected frame.
#   ready_preview(request)      Resolves an encoded result still in the library.
#   approved_result(asset, crop)  Checks that approval names the current result.
#   request_preview!(asset, crop)  Queues the selected frame under the asset lock.
#   variant(asset, crop)        Builds the bounded FFmpeg request.
