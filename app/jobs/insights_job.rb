# frozen_string_literal: true

# Nightly Insights work (config/recurring.yml; design specifications/09):
# ECB reference rates, then attribution for the last window plus a day.
class InsightsJob < ApplicationJob
  queue_as :maintenance

  def perform
    begin
      Insights::Fx.refresh!
    rescue SignalCraft::HttpClient::Error, Date::Error => e
      Rails.logger.warn("[insights] exchange rates not refreshed: #{e.message}")
    end
    Workspace.active.find_each { |workspace| Insights::Attribution.new(workspace).recompute! }
  end
end

#
# ============================================================================
# GLOSSARY: InsightsJob
# ============================================================================
#
# InsightsJob (this file)
#   perform
