# frozen_string_literal: true

require "test_helper"

# The metrics schedule and poller (design specifications/09, Polling schedule).
class MetricsPollerTest < ActiveSupport::TestCase
  SP = SignalCraft::SocialPublisher

  class FlakyMetricsAddon < FakeSocialAddon
    def fetch_metrics(context:, published_posts:)
      raise SP::TransientFailure, "provider down"
    end
  end

  setup do
    Object.const_set(:FlakyMetricsAddon, FlakyMetricsAddon) unless defined?(::FlakyMetricsAddon)
    use_fake_addon!("FlakyMetricsAddon")
    plugins(:bluesky).update!(manifest: plugins(:bluesky).manifest.merge("capabilities" => { "metrics" => %w[likes] }))
  end

  def published_target
    target = new_target
    target.update_columns(state: "published", published_at: 2.hours.ago, remote_post_id: "r1", metrics_next_poll_at: 1.hour.ago)
    target
  end

  test "a failed poll is recorded and delays the next one without touching the publish state" do
    target = published_target
    assert_equal 1, Metrics::Poller.new.run
    poll = PostMetricPoll.sole
    assert_equal ["error", "TransientFailure"], [poll.outcome, poll.error_code]
    target.reload
    assert target.published?
    assert_in_delta 1.hour.from_now, target.metrics_next_poll_at, 5
    assert_equal 0, target.metrics_stage
  end

  test "platforms without metrics, or past metrics_max_age_days, are not scheduled" do
    plugin = plugins(:bluesky)
    plugin.update!(manifest: plugin.manifest.merge("capabilities" => { "metrics" => [] }))
    assert_nil Metrics::Schedule.poll_at(plugin, Time.current, 0)
    plugin.update!(manifest: plugin.manifest.merge("capabilities" => { "metrics" => %w[likes], "metrics_max_age_days" => 3 }))
    assert_equal [1.hour, 6.hours, 24.hours, 3.days], Metrics::Schedule.ages(plugin)
  end
end

#
# ============================================================================
# GLOSSARY: MetricsPollerTest
# ============================================================================
#
# MetricsPollerTest (this file)
#   SP
#   published_target
#   test "a failed poll is recorded and delays the next one without touching the publish state"
#   test "platforms without metrics, or past metrics_max_age_days, are not scheduled"
#
# MetricsPollerTest::FlakyMetricsAddon
#   fetch_metrics(context:, published_posts:)
