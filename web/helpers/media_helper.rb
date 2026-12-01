# frozen_string_literal: true

# Media status language (design specifications/05, Media upload; Empty,
# loading and error states).
module MediaHelper
  REJECTIONS = {
    "invalid_media" => "This file is damaged or incomplete",
    "unsupported_media" => "This file type isn't supported",
    "duration_exceeded" => "This video is too long",
    "dimensions_exceeded" => "This image or video is too large",
    "duplicate_media" => "This file is already in the library"
  }.freeze

  def media_status(asset)
    return "Missing from the library folder" if asset.missing?

    case asset.state
    when "uploading" then asset.upload_session&.completed_at ? "Checking media" : "Upload paused · Resume by choosing the file again"
    when "uploaded", "validating" then "Checking media"
    when "ready" then "Ready"
    when "rejected" then REJECTIONS.fetch(asset.rejection_code, "This file can't be used")
    when "failed" then "Couldn't check this file"
    else asset.state.humanize
    end
  end

  # "Image · 1200×800 · 245 KB" or "Video · 0:42 · 12 MB"
  def media_facts(asset)
    meta = asset.metadata || {}
    parts = [asset.media_kind&.capitalize]
    parts << "#{meta['width']}×#{meta['height']}" if meta["width"] && meta["height"]
    if (seconds = meta["duration_seconds"]&.to_f)&.positive?
      parts << format("%d:%02d", seconds / 60, seconds % 60)
    end
    parts << number_to_human_size(asset.byte_size)
    parts.compact.join(" · ")
  end

  def media_status_badge(asset)
    tone = if asset.missing? || asset.rejected? || asset.failed? then "warn"
           elsif asset.ready? then "success"
           else "neutral"
           end
    tag.span(media_status(asset), class: ["badge", tone])
  end

  # "3.2 GB of 10 GB used", a warning from 90% (11-5).
  def storage_use(used, quota)
    text = "#{number_to_human_size(used)} of #{number_to_human_size(quota)} used"
    used >= quota * 0.9 ? tag.span(text, class: "badge warn") : text
  end
end

#
# ============================================================================
# GLOSSARY: MediaHelper
# ============================================================================
#
# MediaHelper (this file)
#   REJECTIONS
#   media_status(asset)
#   media_facts(asset)        "Image · 1200×800 · 245 KB" or "Video · 0:42 · 12 MB"
#   media_status_badge(asset)
#   storage_use(used, quota)  "3.2 GB of 10 GB used", a warning from 90% (11-5).
