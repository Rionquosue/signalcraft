# frozen_string_literal: true

# The Media page and validated media previews (design specifications/02,
# Validation, previews and processing; 05, Media upload). Raw uploads are
# never served: only assets the processor has validated.
class MediaAssetsController < ApplicationController
  include WorkspaceAccess
  include MediaStreaming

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

    stream_media(asset)
  end
end

#
# ============================================================================
# GLOSSARY: MediaAssetsController
# ============================================================================
#
# MediaAssetsController (this file)
#   index
#   show
