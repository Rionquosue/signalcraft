# frozen_string_literal: true

# Sends a validated asset with byte ranges and the safety headers of design
# specifications/02 (Validation, previews and processing): verified
# Content-Type, nosniff, sandbox CSP and inline only for allowlisted types.
module MediaStreaming
  extend ActiveSupport::Concern

  private

  def stream_media(asset, cache_control: "private, max-age=3600")
    return head :not_found unless Media::Library.exist?(asset)

    preview = Media::Preview.new(asset)
    headers["ETag"] = preview.etag
    headers["Cache-Control"] = cache_control
    return head :not_modified if request.headers["If-None-Match"] == preview.etag

    response = preview.respond(request.headers["Range"])
    unless response
      headers["Content-Range"] = "bytes */#{asset.byte_size}"
      return head :range_not_satisfiable
    end

    headers["Accept-Ranges"] = "bytes"
    headers["X-Content-Type-Options"] = "nosniff"
    headers["Content-Security-Policy"] = "sandbox"
    headers["Content-Disposition"] = ActionDispatch::Http::ContentDisposition.format(
      disposition: preview.inline? ? "inline" : "attachment", filename: asset.original_filename || "media"
    )
    headers["Content-Range"] = response.range if response.range
    headers["Content-Length"] = response.length.to_s
    self.status = response.status
    self.content_type = asset.content_type
    self.response_body = response.body
  end
end

#
# ============================================================================
# GLOSSARY: MediaStreaming
# ============================================================================
#
# MediaStreaming (this file)
#   (private)
#   stream_media(asset, cache_control:, max-age)
