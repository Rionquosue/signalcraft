# frozen_string_literal: true

# Recurring metrics pass (config/recurring.yml; design specifications/09,
# Polling schedule).
class MetricsPollingJob < ApplicationJob
  queue_as :metrics

  def perform
    Metrics::Poller.new.run
  end
end

#
# ============================================================================
# GLOSSARY: MetricsPollingJob
# ============================================================================
#
# MetricsPollingJob (this file)
#   perform
