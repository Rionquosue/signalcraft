# frozen_string_literal: true

# Drafts (design specifications/05): shared posts with targets that are not
# scheduled yet, last edited first, with each target's readiness.
class DraftsController < ApplicationController
  include WorkspaceAccess

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    # Shared posts with an unscheduled target, or none chosen yet (an autosaved new post).
    without_targets = @workspace.posts.active.where.missing(:post_targets)
    @posts = @workspace.posts.active.where(id: @workspace.posts.joins(:post_targets).where(post_targets: { state: "draft" }).select(:id))
                       .or(@workspace.posts.active.where(id: without_targets.select(:id)))
                       .includes(post_targets: { social_account: :plugin }).order(updated_at: :desc).limit(100)
  end
end

#
# ============================================================================
# GLOSSARY: DraftsController
# ============================================================================
#
# DraftsController (this file)
#   index
