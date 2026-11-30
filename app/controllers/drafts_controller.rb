# frozen_string_literal: true

# Drafts (design specifications/05): shared posts with targets that are not
# scheduled yet, last edited first, with each target's readiness.
class DraftsController < ApplicationController
  include WorkspaceAccess

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    @posts = @workspace.posts.active.joins(:post_targets).where(post_targets: { state: "draft" }).distinct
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
