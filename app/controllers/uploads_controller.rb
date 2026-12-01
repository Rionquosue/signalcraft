# frozen_string_literal: true

# Chunked uploads (design specifications/02, Chunked upload protocol). A JSON
# API used by the upload Stimulus controller; each chunk is one raw
# application/octet-stream body. Sessions belong to the user who started them.
class UploadsController < ApplicationController
  include WorkspaceAccess

  before_action :set_session, except: :create
  rescue_from Media::Uploads::Error do |error|
    render json: { error: error.message }, status: error.status
  end

  def create
    workspace = current_user.workspaces.active.find(params.require(:workspace_id))
    require_publisher!(workspace.id)
    session = Media::Uploads.start!(workspace: workspace, user: current_user, byte_size: params[:byte_size],
                                    content_type: params[:content_type], filename: params[:filename])
    render json: session_json(session), status: :created
  rescue WorkspaceAccess::Forbidden
    render json: { error: "Your role in this workspace can't upload media." }, status: :forbidden
  end

  def show
    render json: session_json(@upload).merge(received: Media::Uploads.received(@upload))
  end

  def chunk
    data = request.body.read(@upload.chunk_size + 1).to_s.b
    result = Media::Uploads.store_chunk!(@upload, params[:sequence], data)
    head(result == :stored ? :created : :no_content)
  end

  def complete
    asset = Media::Uploads.complete!(@upload, folder: params[:folder].presence)
    render json: { asset_id: asset.id, state: asset.state, duplicate: asset.id != @upload.media_asset_id,
                   file_name: asset.file_name }
  end

  private

  def set_session
    @upload = UploadSession.in_progress.or(UploadSession.where.not(completed_at: nil))
                           .find_by(id: params[:id], user: current_user)
    render json: { error: "This upload has expired or does not exist." }, status: :not_found unless @upload
  end

  def session_json(session)
    { id: session.id, asset_id: session.media_asset_id, chunk_size: session.chunk_size,
      expected_chunks: session.expected_chunks, expires_at: session.expires_at.iso8601 }
  end
end

#
# ============================================================================
# GLOSSARY: UploadsController
# ============================================================================
#
# UploadsController (this file)
#   create
#   show
#   chunk
#   complete
#   (private)
#   set_session
#   session_json(session)
