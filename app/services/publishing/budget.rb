# frozen_string_literal: true

module Publishing
  # Paid-API budgets per addon and calendar month (design specifications/02,
  # Retries and rate limits; 08, provider_usage). Before submission the
  # estimate is reserved under a lock on the month's row, only if committed +
  # reserved + estimate stays within the addon's monthly_budget_usd
  # (config/plugins/<id>.yml); after the provider
  # answers it moves to committed, and an attempt that sent nothing releases
  # it. An addon is paid when it implements `estimate_cost`; with no budget
  # set for it, it does not publish.
  module Budget
    module_function

    def paid?(addon) = addon.respond_to?(:estimate_cost)

    def limit_micros(plugin_id) = SignalCraft::Plugins::Config.for(plugin_id)&.monthly_budget_micros

    def period_start(now) = now.utc.to_date.beginning_of_month

    # True when reserved; false when the budget is missing or would be exceeded.
    def reserve!(attempt, estimate_micros, now: Time.current)
      limit = limit_micros(attempt.plugin_id)
      return false unless limit

      ProviderUsage.transaction do
        usage = locked_usage(attempt.plugin_id, now)
        next false if usage.committed_cost_micros + usage.reserved_cost_micros + estimate_micros > limit

        usage.update!(reserved_cost_micros: usage.reserved_cost_micros + estimate_micros, updated_at: now)
        attempt.update!(cost_reserved_micros: estimate_micros)
        true
      end
    end

    # The provider was (or may have been) asked: the reservation is spent.
    def commit!(attempt, actual_micros = nil, now: Time.current)
      reserved = attempt.cost_reserved_micros
      return if reserved.zero? && actual_micros.nil?

      ProviderUsage.transaction do
        usage = locked_usage(attempt.plugin_id, now)
        usage.update!(reserved_cost_micros: [usage.reserved_cost_micros - reserved, 0].max,
                      committed_cost_micros: usage.committed_cost_micros + (actual_micros || reserved),
                      billable_requests: usage.billable_requests + 1, updated_at: now)
        attempt.update!(cost_reserved_micros: 0, cost_committed_micros: actual_micros || reserved)
      end
    end

    # Nothing was sent: return the reservation.
    def release!(attempt, now: Time.current)
      reserved = attempt.cost_reserved_micros
      return if reserved.zero?

      ProviderUsage.transaction do
        usage = locked_usage(attempt.plugin_id, now)
        usage.update!(reserved_cost_micros: [usage.reserved_cost_micros - reserved, 0].max, updated_at: now)
        attempt.update!(cost_reserved_micros: 0)
      end
    end

    # Spending that needed no reservation, such as paid metric reads.
    def record_spend!(plugin_id, micros, now: Time.current)
      ProviderUsage.transaction do
        usage = locked_usage(plugin_id, now)
        usage.update!(committed_cost_micros: usage.committed_cost_micros + micros,
                      billable_requests: usage.billable_requests + 1, updated_at: now)
      end
    end

    def locked_usage(plugin_id, now)
      ProviderUsage.insert_all([{ plugin_id: plugin_id, period_start: period_start(now) }],
                               unique_by: %i[plugin_id period_start])
      ProviderUsage.lock.find_by!(plugin_id: plugin_id, period_start: period_start(now))
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::Budget
# ============================================================================
#
# Publishing::Budget (this file)
#   paid?(addon)
#   limit_micros(plugin_id)
#   period_start(now)
#   reserve!(attempt, estimate_micros, now:)  True when reserved; false when the budget is missing or would be
#                             exceeded.
#   commit!(attempt, actual_micros, now:)  The provider was (or may have been) asked: the reservation is spent.
#   release!(attempt, now: Time.current)  Nothing was sent: return the reservation.
#   record_spend!(plugin_id, micros, now: Time.current)  Spending that needed no reservation, such as paid
#                             metric reads.
#   locked_usage(plugin_id, now)
