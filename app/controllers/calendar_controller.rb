# frozen_string_literal: true

# Calendar (design specifications/05): a month of scheduled and published
# targets, with a detailed list for the selected day in the display timezone.
class CalendarController < ApplicationController
  include WorkspaceAccess

  STATES = %w[scheduled preparing publishing awaiting_provider retry_wait published needs_attention].freeze

  def show
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace
    require_page!(@workspace.id, "view_calendar")
    @can_publish = publisher?(@workspace.id)

    @zone = ActiveSupport::TimeZone[current_user.timezone.presence || @workspace.default_timezone] || Time.zone
    @today = @zone.today
    @selected_day = parse_date(params[:date]) || parse_date("#{params[:month]}-01") || @today
    @month = @selected_day.beginning_of_month
    @range = @month.beginning_of_week(:monday)..@month.end_of_month.end_of_week(:monday)
    from = @zone.local(@range.first.year, @range.first.month, @range.first.day)
    to = @zone.local(@range.last.year, @range.last.month, @range.last.day).end_of_day
    scope = access_policy(@workspace.id).target_scope.where(post_id: access_policy(@workspace.id).posts.select(:id)).where(state: STATES)
    scope = scope.where(social_account_id: params[:account_id]) if params[:account_id].present?
    targets = scope.includes(:post, social_account: :plugin)
                   .where("coalesce(published_at, due_at) BETWEEN ? AND ?", from, to)
                   .order(Arel.sql("coalesce(published_at, due_at)"))
    @by_day = targets.group_by { |target| (target.published_at || target.due_at).in_time_zone(@zone).to_date }
  end

  private

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue Date::Error
    nil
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
#   (private)
#   parse_date(value)
