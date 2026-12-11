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

    require_page!(@workspace.id, "view_insights")
    @days = PERIODS.fetch(params[:days].to_s, 30)
    policy = access_policy(@workspace.id)
    @finance = policy.workspace_allowed?("view_finance")
    @accounts = policy.accounts
    if policy.restricted?
      conversions = policy.accounts("view_conversions")
      @accounts = @accounts.or(conversions)
      conversions = conversions.where(id: params[:account_id]) if params[:account_id].present?
      @conversion_rates = Insights::Conversions.new(policy, conversions, from: @days.days.ago).rows
    end
    @accounts = @accounts.includes(:plugin).order(:display_name)
    scope = policy.target_scope.where(post_id: policy.posts.select(:id), state: "published")
                  .where("published_at >= ?", @days.days.ago)
    scope = scope.where(social_account_id: params[:account_id]) if params[:account_id].present?
    @targets = scope.includes(social_account: :plugin, post: []).order(published_at: :desc).limit(200).to_a
    ids = @targets.map(&:id)
    @metrics = latest_metrics(ids)
    if @finance
      @clicks = TrackedLink.where(post_target_id: ids).joins("JOIN link_click_daily d ON d.tracked_link_id = tracked_links.id")
                           .group(:post_target_id).sum("d.human_clicks")
    end
    if @finance && @workspace.store_accounts.exists?
      @revenue = Insights::Revenue.new(@workspace, from: @days.days.ago, min_posts: SignalCraft.settings.insights_min_posts,
                                                   min_orders: SignalCraft.settings.insights_min_orders, accounts: policy.accounts)
    end
    @can_record_costs = policy.workspace_allowed?("manage_costs")
  end

  # A manual monthly cost (09, Costs per source); needs Record monthly costs.
  def create_cost
    workspace = selectable_workspaces.find(params.require(:workspace_id))
    require_workspace_permission!(workspace.id, "manage_costs")

    scope = params[:scope].to_s
    account = workspace.social_accounts.find_by(id: scope.delete_prefix("account:")) if scope.start_with?("account:")
    plugin_id = scope.delete_prefix("platform:") if scope.start_with?("platform:")
    month = Date.strptime(params[:month].to_s, "%Y-%m") rescue nil
    amount = (BigDecimal(params[:amount].to_s) * 100).round rescue nil
    entry = CostEntry.new(workspace: workspace, social_account: account, plugin_id: plugin_id, period_start: month,
                          amount_minor: amount, currency: params[:currency].to_s.upcase.presence || workspace.reporting_currency,
                          note: params[:note].to_s[0, 500].presence, creator: current_user)
    if month && entry.save
      redirect_to insights_path(workspace_id: workspace.id), notice: "Cost recorded."
    else
      redirect_to insights_path(workspace_id: workspace.id), alert: "Enter a month, an amount and a currency."
    end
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

#
# ============================================================================
# GLOSSARY: InsightsController
# ============================================================================
#
# InsightsController (this file)
#   PERIODS
#   show
#   create_cost               A manual monthly cost (09, Costs per source); needs Record monthly costs.
#   (private)
#   latest_metrics(ids)       target id => { metric_key => [value, provider_name] } from each target's newest
#                             snapshot per metric.
