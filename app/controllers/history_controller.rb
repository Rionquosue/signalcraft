# frozen_string_literal: true

# History (design specifications/05, Navigation): published, failed,
# cancelled and uncertain targets, newest first, with their attempts.
class HistoryController < ApplicationController
  include WorkspaceAccess

  STATES = %w[published failed cancelled needs_attention].freeze
  PER_PAGE = 50

  def index
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    require_page!(@workspace.id, "view_history")

    @accounts = access_policy(@workspace.id).accounts.order(:display_name)
    scope = access_policy(@workspace.id).target_scope.where(post_id: access_policy(@workspace.id).posts.select(:id)).where(state: STATES.include?(params[:state]) ? params[:state] : STATES)
    scope = scope.where(social_account_id: params[:account_id]) if params[:account_id].present?
    # Cancelled publications of archived posts are clutter; published ones stay.
    scope = scope.joins(:post).where("post_targets.state <> 'cancelled' OR posts.archived_at IS NULL")
    @page = [params[:page].to_i, 1].max
    @targets = scope.includes(:post, social_account: :plugin, publish_attempts: [])
                    .order(updated_at: :desc).offset((@page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    @more = @targets.size > PER_PAGE
    @targets = @targets.first(PER_PAGE)
  end
end

#
# ============================================================================
# GLOSSARY: HistoryController
# ============================================================================
#
# HistoryController (this file)
#   STATES
#   PER_PAGE
#   index
