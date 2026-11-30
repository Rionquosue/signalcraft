# frozen_string_literal: true

# The Media page and validated media previews (design specifications/02,
# Validation, previews and processing; 05, Media upload). Raw uploads are
# never served: only assets the processor has validated.
class MediaAssetsController < ApplicationController
  include WorkspaceAccess

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    @can_publish = publisher?(@workspace.id)
    @assets = @workspace.media_assets.where(kind: "original").where.not(state: "expired")
                        .includes(:upload_session, :variants).order(created_at: :desc).limit(200)
    @usage = Media::Uploads.workspace_usage(@workspace)
  end

  def show
    asset = accessible(MediaAsset).find_by(id: params[:id], state: "ready")
    return head :not_found unless asset

    preview = Media::Preview.new(asset)
    headers["ETag"] = preview.etag
    headers["Cache-Control"] = "private, max-age=3600"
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
