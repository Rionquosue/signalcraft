# frozen_string_literal: true

module Insights
  # Revenue by source (design specifications/09, Comparison and guidance):
  # per platform and per account over a period, posts, human clicks,
  # attributed orders and net revenue in the reporting currency, costs (paid
  # API usage and manual entries), estimated profit and profit per post.
  # Sources below the sample thresholds are marked "not enough data" and left
  # out of "Where to focus". Unattributed revenue and workspace-wide costs are
  # reported separately, never subtracted from a source.
  class Revenue
    Row = Struct.new(:key, :label, :platform, :posts, :clicks, :orders, :revenue, :costs, keyword_init: true) do
      def profit = revenue - costs
      def profit_per_post = posts.positive? ? profit / posts : nil
      def clicks_per_post = posts.positive? ? clicks.to_d / posts : nil
    end

    attr_reader :accounts, :platforms, :unattributed, :workspace_costs, :excluded_orders, :currency

    def initialize(workspace, from:, to: Time.current, min_posts: 5, min_orders: 5, accounts: workspace.social_accounts)
      @workspace = workspace
      @account_scope = accounts
      @from = from
      @to = to
      @min_posts = min_posts
      @min_orders = min_orders
      @currency = workspace.reporting_currency
      @excluded_orders = 0
      build
    end

    def enough_data?(row) = row.posts >= @min_posts && row.orders >= @min_orders

    # The best sources with enough data, by profit per published post.
    def focus(limit: 3) = accounts.select { |row| enough_data?(row) }.sort_by { |row| -row.profit_per_post.to_d }.first(limit)

    private

    def build
      accounts = @account_scope.includes(:plugin).to_a
      posts = @workspace.post_targets.where(state: "published", published_at: @from..@to).group(:social_account_id).count
      clicks = TrackedLink.where(workspace_id: @workspace.id)
                          .joins("JOIN link_click_daily d ON d.tracked_link_id = tracked_links.id")
                          .where("d.day BETWEEN ? AND ?", @from.to_date, @to.to_date)
                          .group(:social_account_id).sum("d.human_clicks")
      revenue, orders = attributed_revenue
      costs = account_costs
      @accounts = accounts.map do |account|
        Row.new(key: account.id, label: account.display_name, platform: account.plugin.manifest["name"] || account.plugin_id,
                posts: posts.fetch(account.id, 0), clicks: clicks.fetch(account.id, 0), orders: orders.fetch(account.id, Set.new).size,
                revenue: revenue.fetch(account.id, 0.to_d), costs: costs.fetch(account.id, 0.to_d))
      end
      partially_hidden_platforms = @workspace.social_accounts.where.not(id: @account_scope.select(:id)).distinct.pluck(:plugin_id)
      platform_costs = manual_costs.reject { |entry| partially_hidden_platforms.include?(entry.plugin_id) }.select { |entry| entry.social_account_id.nil? && entry.plugin_id }.group_by(&:plugin_id)
      @platforms = @accounts.group_by(&:platform).map do |platform, rows|
        plugin_id = accounts.find { |a| (a.plugin.manifest["name"] || a.plugin_id) == platform }.plugin_id
        extra = Array(platform_costs[plugin_id]).sum { |entry| converted(entry.amount_minor, entry.currency, entry.period_start) || 0 }
        Row.new(key: plugin_id, label: platform, platform: platform, posts: rows.sum(&:posts), clicks: rows.sum(&:clicks),
                orders: rows.sum(&:orders), revenue: rows.sum(&:revenue), costs: rows.sum(&:costs) + extra)
      end
      @unattributed = Row.new(key: nil, label: "Unattributed", platform: nil, posts: 0, clicks: 0,
                              orders: orders.fetch(nil, Set.new).size, revenue: revenue.fetch(nil, 0.to_d), costs: 0.to_d)
      @workspace_costs = manual_costs.select { |e| e.social_account_id.nil? && e.plugin_id.nil? }
                                     .sum { |e| converted(e.amount_minor, e.currency, e.period_start) || 0 }
    end

    # account id (nil: unattributed) => revenue in minor units of the reporting currency, and => order ids.
    def attributed_revenue
      revenue = Hash.new(0.to_d)
      orders = Hash.new { |h, k| h[k] = Set.new }
      AttributionAllocation.joins(:store_order)
                           .where(workspace_id: @workspace.id, model_version: Attribution::MODEL_VERSION,
                                  store_orders: { ordered_at: @from..@to })
                           .pluck(:social_account_id, :store_order_id, :net_allocated, :currency, "store_orders.ordered_at")
                           .each do |account_id, order_id, amount, currency, ordered_at|
        value = converted(amount, currency, ordered_at.to_date)
        if value.nil?
          @excluded_orders += 1
          next
        end
        revenue[account_id] += value
        orders[account_id] << order_id
      end
      [revenue, orders]
    end

    # Paid API usage (publishing and metric reads, in US micro-dollars) and
    # manual costs per account.
    def account_costs
      costs = Hash.new(0.to_d)
      PublishAttempt.joins(:post_target).where(post_targets: { workspace_id: @workspace.id }, finished_at: @from..@to)
                    .where("cost_committed_micros > 0").group("post_targets.social_account_id").sum(:cost_committed_micros)
                    .each { |account_id, micros| costs[account_id] += micros_to_minor(micros) }
      PostMetricPoll.joins(:post_target).where(post_targets: { workspace_id: @workspace.id }, polled_at: @from..@to)
                    .where("cost_micros > 0").group("post_targets.social_account_id").sum(:cost_micros)
                    .each { |account_id, micros| costs[account_id] += micros_to_minor(micros) }
      manual_costs.select(&:social_account_id).each do |entry|
        costs[entry.social_account_id] += converted(entry.amount_minor, entry.currency, entry.period_start) || 0
      end
      costs
    end

    def manual_costs
      @manual_costs ||= CostEntry.where(workspace_id: @workspace.id,
                                        period_start: @from.to_date.beginning_of_month..@to.to_date).to_a
    end

    def micros_to_minor(micros)
      converted(micros.to_d / 10_000, "USD", @to.to_date) || 0.to_d # micro-dollars to cents
    end

    def converted(amount_minor, from_currency, date) = Fx.convert(amount_minor, from_currency, @currency, date)
  end
end

#
# ============================================================================
# GLOSSARY: Insights::Revenue
# ============================================================================
#
# Insights::Revenue (this file)
#   Row (key, label, platform, posts, clicks, orders, revenue, costs)
#   profit
#   profit_per_post
#   clicks_per_post
#   accounts, platforms, unattributed, workspace_costs, excluded_orders, currency (readers)
#   initialize(workspace, from:, to:, min_posts:, min_orders:)
#   enough_data?(row)
#   focus(limit: 3)           The best sources with enough data, by profit per published post.
#   (private)
#   build
#   attributed_revenue        account id (nil: unattributed) => revenue in minor units of the reporting
#                             currency, and => order ids.
#   account_costs             Paid API usage (publishing and metric reads, in US micro-dollars) and manual costs
#                             per account.
#   manual_costs
#   micros_to_minor(micros)
#   converted(amount_minor, from_currency, date)
