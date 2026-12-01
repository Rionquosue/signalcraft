# frozen_string_literal: true

# The Queue landing page (design specifications/05, Queue view; 06, The
# publishing desk): one column per account showing its publication targets,
# not shared posts, or one chronological list. An account filter narrows
# either view.
class DashboardController < ApplicationController
  include WorkspaceAccess

  # Targets shown on the queue; published, failed and cancelled ones belong
  # to History.
  QUEUE_STATES = %w[scheduled preparing publishing awaiting_provider retry_wait blocked needs_attention].freeze

  def show
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    @can_publish = publisher?(@workspace.id)
    # Owners see storage use (11-5).
    @media_usage = Media::Uploads.workspace_usage(@workspace) if membership_for(@workspace.id).owner?
    @view = params[:view] == "list" ? "list" : "columns"
    @all_accounts = @workspace.social_accounts.includes(:plugin, channel_queue: :queue_slots).order(:display_name).to_a
    chosen = Array(params[:accounts]).map(&:to_s) & @all_accounts.map(&:id)
    @accounts = chosen.any? ? @all_accounts.select { |account| chosen.include?(account.id) } : @all_accounts
    # Cards read the account's plugin and queue (status labels) and the media count.
    targets = @workspace.post_targets.where(state: QUEUE_STATES)
                        .includes(:queue_entry, { post_target_media: :media_asset }, { post: { post_media: :media_asset } },
                                  social_account: %i[plugin channel_queue])
                        .order(Arel.sql("due_at IS NULL, due_at"))
    targets = targets.where(social_account_id: @accounts.map(&:id))
    @targets = targets.to_a
    @targets_by_account = @targets.group_by(&:social_account_id)
    @waiting_ids = @accounts.filter_map(&:channel_queue).to_h { |queue| [queue.id, queue.waiting_entries.map(&:id)] }
  end
end

#
# ============================================================================
# GLOSSARY: DashboardController
# ============================================================================
#
# DashboardController (this file)
#   QUEUE_STATES              Targets shown on the queue; published, failed and cancelled ones belong to
#                             History.
#   show
