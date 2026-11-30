# frozen_string_literal: true

# Insights (design specifications/05 and 09). Post performance: each
# published target's latest platform metrics under the provider's own names
# ("not reported" when absent, never zero; views never summed across
# platforms) next to human clicks on its tracked links.
class InsightsController < ApplicationController
  include WorkspaceAccess

  PERIODS = { "7" => 7, "30" => 30, "90" => 90 }.freeze

  def show
    @workspace = selected_workspace(params[:workspace_id])
    return unless @workspace

    @days = PERIODS.fetch(params[:days].to_s, 30)
    @accounts = @workspace.social_accounts.includes(:plugin).order(:display_name)
    scope = @workspace.post_targets.where(state: "published").where("published_at >= ?", @days.days.ago)
    scope = scope.where(social_account_id: params[:account_id]) if params[:account_id].present?
    @targets = scope.includes(social_account: :plugin, post: []).order(published_at: :desc).limit(200).to_a
    ids = @targets.map(&:id)
    @metrics = latest_metrics(ids)
    @clicks = TrackedLink.where(post_target_id: ids).joins("JOIN link_click_daily d ON d.tracked_link_id = tracked_links.id")
                         .group(:post_target_id).sum("d.human_clicks")
  end

  private

  # target id => { metric_key => [value, provider_name] } from each target's newest snapshot per metric.
  def latest_metrics(ids)
    return {} if ids.empty?

    rows = PostMetricSnapshot.where(post_target_id: ids)
                             .select("DISTINCT ON (post_target_id, metric_key) post_target_id, metric_key, value, provider_name, captured_at")
                             .order(:post_target_id, :metric_key, captured_at: :desc)
    rows.each_with_object(Hash.new { |h, k| h[k] = {} }) do |row, result|
      result[row.post_target_id][row.metric_key] = [row.value, row.provider_name]
    end
  end
end
