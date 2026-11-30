# frozen_string_literal: true

module Metrics
  # When a published post's metrics are fetched (design specifications/09,
  # Polling schedule): fixed ages after publishing, then never again, and
  # never past the addon's metrics_max_age_days.
  module Schedule
    DEFAULT = [1.hour, 6.hours, 24.hours, 3.days, 7.days, 30.days].freeze
    # Paid reads (02-4): X is polled at 24 hours and 7 days only.
    BY_PLUGIN = { "x" => [24.hours, 7.days] }.freeze

    module_function

    def ages(plugin)
      ages = BY_PLUGIN.fetch(plugin.plugin_id, DEFAULT)
      max_days = plugin.manifest.dig("capabilities", "metrics_max_age_days")
      max_days ? ages.select { |age| age <= max_days.to_i.days } : ages
    end

    def measured?(plugin) = Array(plugin.manifest.dig("capabilities", "metrics")).any?

    # The poll time for `stage`, or nil when the schedule is over.
    def poll_at(plugin, published_at, stage)
      return nil unless measured?(plugin) && published_at

      age = ages(plugin)[stage]
      age && published_at + age
    end
  end
end

#
# ============================================================================
# GLOSSARY: Metrics::Schedule
# ============================================================================
#
# Metrics::Schedule (this file)
#   DEFAULT
#   BY_PLUGIN                 Paid reads (02-4): X is polled at 24 hours and 7 days only.
#   ages(plugin)
#   measured?(plugin)
#   poll_at(plugin, published_at, stage)  The poll time for `stage`, or nil when the schedule is over.
