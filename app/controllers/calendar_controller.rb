# frozen_string_literal: true

# Calendar (design specifications/05): a week or month of scheduled and
# published targets across accounts, in the workspace's display timezone,
# with a list agenda as the accessible and narrow-screen view.
class CalendarController < ApplicationController
  include WorkspaceAccess

  STATES = %w[scheduled preparing publishing awaiting_provider retry_wait published needs_attention].freeze

  def show
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    @can_publish = publisher?(@workspace.id)

    @zone = ActiveSupport::TimeZone[current_user.timezone.presence || @workspace.default_timezone] || Time.zone
    @view = params[:view] == "month" ? "month" : "week"
    anchor = (Date.iso8601(params[:date].to_s) rescue nil) || @zone.today
    @range = if @view == "month"
               anchor.beginning_of_month.beginning_of_week(:monday)..anchor.end_of_month.end_of_week(:monday)
             else
               anchor.beginning_of_week(:monday)..anchor.end_of_week(:monday)
             end
    @anchor = anchor
    from = @zone.local(@range.first.year, @range.first.month, @range.first.day)
    to = @zone.local(@range.last.year, @range.last.month, @range.last.day).end_of_day
    scope = @workspace.post_targets.where(state: STATES)
    scope = scope.where(social_account_id: params[:account_id]) if params[:account_id].present?
    @accounts = @workspace.social_accounts.order(:display_name)
    targets = scope.includes(:post, social_account: :plugin)
                   .where("coalesce(published_at, due_at) BETWEEN ? AND ?", from, to)
                   .order(Arel.sql("coalesce(published_at, due_at)"))
    @by_day = targets.group_by { |target| (target.published_at || target.due_at).in_time_zone(@zone).to_date }
  end
end

#
# ============================================================================
# GLOSSARY: CalendarController
# ============================================================================
#
# CalendarController (this file)
#   STATES
#   show
