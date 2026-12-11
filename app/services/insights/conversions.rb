# frozen_string_literal: true

module Insights
  class Conversions
    MIN_CLICKS = 100
    MIN_ORDERS = 5
    Row = Data.define(:name, :rate)

    def initialize(policy, accounts, from:, to: Time.current)
      @policy = policy
      @accounts = accounts
      @from = from
      @to = to
    end

    def rows
      accounts = @accounts.order(:display_name).pluck(:id, :display_name)
      return [] if accounts.empty?

      links = TrackedLink.where(workspace_id: @policy.workspace_id, social_account_id: accounts.map(&:first))
      # Account-level links may have no target. Target-bound links must belong
      # to a post whose destinations are all available for conversion reporting.
      hidden_targets = PostTarget.where(workspace_id: @policy.workspace_id)
                                 .where.not(social_account_id: @policy.accounts("view_conversions").select(:id))
      private_post_targets = PostTarget.where(workspace_id: @policy.workspace_id, post_id: hidden_targets.select(:post_id))
      links = links.where(post_target_id: nil).or(links.where.not(post_target_id: private_post_targets.select(:id)))

      clicks = links.joins("JOIN link_click_daily ON link_click_daily.tracked_link_id = tracked_links.id")
                    .where("link_click_daily.day" => @from.to_date..@to.to_date)
                    .group(:social_account_id).sum("link_click_daily.human_clicks")
      orders = AttributionAllocation.joins(:store_order)
                                    .where(workspace_id: @policy.workspace_id, tracked_link_id: links.select(:id),
                                           model_version: Attribution::MODEL_VERSION, store_orders: { ordered_at: @from..@to })
                                    .group(:social_account_id).distinct.count(:store_order_id)
      accounts.map do |id, name|
        denominator = clicks.fetch(id, 0)
        numerator = orders.fetch(id, 0)
        rate = (100.0 * numerator / denominator).round if denominator >= MIN_CLICKS && numerator >= MIN_ORDERS
        Row.new(name: name, rate: rate)
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Insights::Conversions
# ============================================================================
#
# Insights::Conversions (this file)
#   MIN_CLICKS, MIN_ORDERS    Below these counts an account's rate is not shown.
#   Row (name, rate)
#   initialize(policy, accounts, from:, to: Time.current)
#   rows                      Each account's conversion rate as a whole percentage: attributed orders per human
#                             click, counting only links on posts whose destinations all allow conversions.
