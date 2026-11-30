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
    case asset.state
    when "uploading" then asset.upload_session&.completed_at ? "Checking media" : "Upload paused · Resume by choosing the file again"
    when "uploaded", "validating" then "Checking media"
    when "ready" then "Ready"
    when "rejected" then REJECTIONS.fetch(asset.rejection_code, "This file can't be used")
    when "failed" then "Checking failed · Upload it again"
    else asset.state.humanize
    end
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
