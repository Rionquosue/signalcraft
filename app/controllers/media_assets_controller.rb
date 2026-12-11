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

    require_page!(@workspace.id, "view_media")
    policy = access_policy(@workspace.id)
    @can_compose = publisher?(@workspace.id)
    @can_manage = policy.workspace_allowed?("manage_media")
    @can_upload = policy.workspace_allowed?("upload_media") && (@can_compose || policy.accounts("edit_drafts").exists?)
    @can_manage_files = policy.workspace_allowed?("manage_library_files")
    @trash = @can_manage_files && params[:trash] == "1"
    filters = @trash ? {} : params.permit(:folder, :kind, :state, :platform, :unused).to_h
    @browser = Media::Browser.new(@workspace, filters, page: params[:page], trash: @trash, policy: policy)
    @usage = Media::Uploads.workspace_usage(@workspace) unless policy.restricted?
  end

  rescue_from Media::LibraryFiles::Error, with: :show_file_error

  def create_folder
    workspace = selected_workspace(params[:workspace_id])
    raise WorkspaceAccess::Forbidden unless workspace
    require_workspace_permission!(workspace.id, "manage_media")

    folder = Media::LibraryFiles.new(current_user).create_folder(parent: params[:parent], name: params[:name])
    redirect_to media_assets_path(workspace_id: workspace.id, folder: folder), notice: "Folder created.", status: :see_other
  end

  def move_file
    asset = editable_asset("manage_library_files")
    path = Media::LibraryFiles.new(current_user).move(asset, folder: params[:folder], name: params[:name])
    folder = File.dirname(path)
    redirect_to media_assets_path(workspace_id: asset.workspace_id, folder: folder == "." ? "/" : folder),
                notice: "File saved in the library.", status: :see_other
  end

  def trash_file
    asset = editable_asset("manage_library_files")
    Media::LibraryFiles.new(current_user).trash(asset)
    redirect_back_or_to media_assets_path(workspace_id: asset.workspace_id), notice: "Moved to Trash.", status: :see_other
  end

  def restore_file
    asset = editable_asset("manage_library_files")
    Media::LibraryFiles.new(current_user).restore(asset)
    redirect_to media_assets_path(workspace_id: asset.workspace_id, trash: "1"), notice: "File restored.", status: :see_other
  end

  # Removes this workspace's index entry; the file stays in the library (11-4).
  def destroy
    asset = editable_asset
    if asset.library_path.to_s.start_with?("#{Media::LibraryFiles::TRASH}/")
      return redirect_back_or_to media_assets_path, alert: "This file is already in Trash."
    end
    if asset.post_media_in_use?
      return redirect_back_or_to media_assets_path, alert: "A draft or scheduled post uses this file. Remove it from the post first."
    end

    asset.transaction do
      asset.variants.each do |variant|
        ProcessingRequest.where(result_asset_id: variant.id).where.not(state: ProcessingRequest::ACTIVE_STATES).delete_all
        variant.destroy!
      end
      # Expired, not deleted: the path stays known, so the library scan
      # doesn't import the file into this workspace again.
      asset.update!(state: "expired", gc_marked_at: nil)
    end
    redirect_back_or_to media_assets_path, notice: "Removed from this workspace. The file stays in the library folder."
  rescue ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotDestroyed
    redirect_back_or_to media_assets_path, alert: "This file is still used by a publication and can't be removed."
  end

  # Checks a file again after the processor gave up (11-5).
  def retry
    asset = editable_asset
    return redirect_back_or_to(media_assets_path, alert: "Only a file whose check failed can be tried again.") unless asset.failed? && asset.original?

    asset.update!(state: "uploaded")
    Media.validate!(asset)
    redirect_back_or_to media_assets_path, notice: "Checking #{asset.file_name || 'the file'} again."
  end

  def protect
    editable_asset.declare_protection!(by: current_user, tool: params[:tool])
    redirect_back_or_to media_assets_path, notice: "Declared protected. It will be published only as uploaded."
  rescue ArgumentError => e
    redirect_back_or_to media_assets_path, alert: e.message
  end

  def unprotect
    editable_asset.withdraw_protection!
    redirect_back_or_to media_assets_path, notice: "Protection declaration withdrawn."
  end

  # Scans the library folder now instead of waiting for the next run.
  def rescan
    workspace = selected_workspace(params[:workspace_id])
    raise WorkspaceAccess::Forbidden unless workspace
    require_workspace_permission!(workspace.id, "manage_library_files")

    MediaLibraryScanJob.perform_later
    redirect_to media_assets_path(workspace_id: workspace.id), notice: "Scanning the library…"
  end

  def show
    asset = accessible(MediaAsset).find_by(id: params[:id], state: "ready") || visible_post_media
    return head :not_found unless asset

    stream_media(asset)
  end

  private

  # A ready asset on a post the member may see, though outside their library scope.
  def visible_post_media
    asset = MediaAsset.where(workspace_id: accessible_workspace_ids).find_by(id: params[:id], state: "ready")
    asset if asset && access_policy(asset.workspace_id).post_media.exists?(id: asset.id)
  end

  def show_file_error(error)
    redirect_back_or_to media_assets_path(workspace_id: params[:workspace_id]), alert: error.message, status: :see_other
  end

  # The asset, if the member's permissions include `permission` (manage_media or manage_library_files).
  def editable_asset(permission = "manage_media")
    asset = accessible(MediaAsset).find(params[:id])
    require_workspace_permission!(asset.workspace_id, permission)
    asset
  end
end

#
# ============================================================================
# GLOSSARY: MediaAssetsController
# ============================================================================
#
# MediaAssetsController (this file)
#   index
#   create_folder             Needs Organise media.
#   move_file                 Renames or moves a library file; needs Library files.
#   trash_file                Moves a library file to Trash; needs Library files.
#   restore_file              Restores a file from Trash; needs Library files.
#   destroy                   Removes this workspace's index entry; the file stays in the library (11-4).
#   retry                     Checks a file again after the processor gave up (11-5).
#   protect
#   unprotect
#   rescan                    Scans the library folder now instead of waiting for the next run.
#   show
#   (private)
#   visible_post_media        A ready asset on a post the member may see, though outside their library scope.
#   show_file_error(error)
#   editable_asset(permission = "manage_media")  The asset, if the member's permissions include `permission`.
