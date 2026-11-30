# frozen_string_literal: true

module Insights
  # Attribution model version 1 (design specifications/09, Attribution
  # model), per order line:
  #   1. code: the order used a code linked to a social account -> 100%;
  #   2. click_share: human clicks on tracked links to the product in the
  #      window before the order, weighted 0.5 ^ (age_hours / half_life);
  #   3. unattributed: no clicks in the window.
  # Shares per line add up to 1. Recomputing replaces the line's allocations
  # for this model version in one transaction.
  class Attribution
    MODEL_VERSION = 1

    def initialize(workspace, now: Time.current)
      @workspace = workspace
      @now = now
      @window = workspace.attribution_window_days.days
      @half_life = workspace.attribution_half_life_hours.to_f
    end

    # Orders from `from` (default: the window plus one day) up to now.
    def recompute!(from: @now - @window - 1.day)
      orders = StoreOrder.where(workspace_id: @workspace.id, ordered_at: from..@now).includes(:store_order_items)
      orders.find_each { |order| allocate(order) }
      orders.count
    end

    def allocate(order)
      order.reload # net_minor is computed by the database
      rows = order.store_order_items.flat_map { |line| allocations_for(order, line) }
      AttributionAllocation.transaction do
        AttributionAllocation.where(store_order_id: order.id, model_version: MODEL_VERSION).delete_all
        AttributionAllocation.insert_all!(rows) if rows.any?
      end
    end

    private

    def allocations_for(order, line)
      line_net = order.gross_minor.zero? ? 0.to_d : line.gross_minor.to_d / order.gross_minor * order.net_minor
      base = { workspace_id: @workspace.id, store_order_id: order.id, store_product_id: line.store_product_id,
               model_version: MODEL_VERSION, currency: order.currency, computed_at: @now }

      if (code = matching_code(order))
        return [base.merge(attribution_method: "code", social_account_id: code.social_account_id, attribution_code_id: code.id,
                           share: 1, net_allocated: line_net.round(4))]
      end

      weights = click_weights(line.store_product_id, order.ordered_at)
      total = weights.values.sum { |w| w[:weight] }
      if total.zero?
        return [base.merge(attribution_method: "unattributed", share: 1, net_allocated: line_net.round(4))]
      end

      shares = weights.transform_values { |w| (w[:weight] / total).round(8) }
      # Rounding: the largest share absorbs the remainder so shares sum to 1.
      largest = shares.max_by { |_, share| share }.first
      shares[largest] += 1 - shares.values.sum
      weights.map do |link_id, w|
        base.merge(attribution_method: "click_share", tracked_link_id: link_id, social_account_id: w[:account_id],
                   share: shares[link_id], net_allocated: (line_net * shares[link_id]).round(4))
      end
    end

    def matching_code(order)
      return nil if order.codes.empty?

      AttributionCode.active.where(store_account_id: order.store_account_id)
                     .where("lower(code) IN (?)", order.codes.map(&:downcase)).first
    end

    # tracked link id => { weight:, account_id: } over human clicks in the window.
    def click_weights(product_id, ordered_at)
      clicks = LinkClick.joins(:tracked_link)
                        .where(is_bot: false, occurred_at: (ordered_at - @window)..ordered_at,
                               tracked_links: { store_product_id: product_id, workspace_id: @workspace.id })
                        .pluck("link_clicks.tracked_link_id", "tracked_links.social_account_id", "link_clicks.occurred_at")
      clicks.each_with_object({}) do |(link_id, account_id, at), result|
        age_hours = (ordered_at - at) / 3600.0
        entry = result[link_id] ||= { weight: 0.to_d, account_id: account_id }
        entry[:weight] += (0.5**(age_hours / @half_life)).to_d
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Insights::Attribution
# ============================================================================
#
# Insights::Attribution (this file)
#   MODEL_VERSION
#   initialize(workspace, now: Time.current)
#   recompute!(from: @now - @window - 1.day)  Orders from `from` (default: the window plus one day) up to now.
#   allocate(order)
#   (private)
#   allocations_for(order, line)
#   matching_code(order)
#   click_weights(product_id, ordered_at)  tracked link id => { weight:, account_id: } over human clicks in the
#                             window.
