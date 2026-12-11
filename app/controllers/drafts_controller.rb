# frozen_string_literal: true

# Drafts (design specifications/05): shared posts with targets that are not
# scheduled yet, last edited first, with each target's readiness.
class DraftsController < ApplicationController
  include WorkspaceAccess

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    require_page!(@workspace.id, "view_drafts")

    # Shared posts with an unscheduled target, or none chosen yet (an autosaved new post).
    without_targets = access_policy(@workspace.id).posts.active.where.missing(:post_targets)
    @posts = access_policy(@workspace.id).posts.active.where(id: @workspace.posts.joins(:post_targets).where(post_targets: { state: "draft" }).select(:id))
                       .or(access_policy(@workspace.id).posts.active.where(id: without_targets.select(:id)))
                       .includes(post_media: { media_asset: :variants },
                                 post_targets: { social_account: :plugin, post_target_media: { media_asset: :variants } })
                       .order(updated_at: :desc).limit(100)
    @media_by_post = @posts.to_h do |post|
      overrides = post.post_targets.select { |target| target.draft? && target.media_overridden? }
                      .flat_map(&:post_target_media)
      [post.id, (post.post_media.to_a + overrides).uniq(&:media_asset_id)]
    end
  end
end

#
# ============================================================================
# GLOSSARY: DraftsController
# ============================================================================
#
# DraftsController (this file)
#   index
