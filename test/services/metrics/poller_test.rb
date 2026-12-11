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

  class LimitedMetricsAddon < FakeSocialAddon
    def fetch_metrics(context:, published_posts:)
      raise SP::RateLimited.new("slow down", scope: "account", retry_at: 2.hours.from_now)
    end
  end

  setup do
    Object.const_set(:FlakyMetricsAddon, FlakyMetricsAddon) unless defined?(::FlakyMetricsAddon)
    Object.const_set(:LimitedMetricsAddon, LimitedMetricsAddon) unless defined?(::LimitedMetricsAddon)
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

  test "failed polls back off 1, 2 hours, and the third failure moves on to the next stage" do
    target = published_target
    [1.hour, 2.hours].each do |delay|
      travel_to(target.reload.metrics_next_poll_at + 1.second) do
        Metrics::Poller.new.run
        assert_in_delta delay.from_now, target.reload.metrics_next_poll_at, 5
        assert_equal 0, target.metrics_stage
      end
    end
    travel_to(target.reload.metrics_next_poll_at + 1.second) { Metrics::Poller.new.run }
    target.reload
    assert_equal 1, target.metrics_stage, "the stage is given up, not retried forever"
    assert_equal Metrics::Schedule.poll_at(target.social_account.plugin, target.published_at, 1), target.metrics_next_poll_at
    assert_equal 3, PostMetricPoll.where(outcome: "error").count
  end

  test "an account the provider throttled is not polled until the throttle ends" do
    target = published_target
    retry_at = 3.hours.from_now.change(usec: 0)
    ProviderThrottle.record!(target.social_account, scope: "account", retry_at: retry_at)
    assert_equal 0, Metrics::Poller.new.run
    assert_empty PostMetricPoll.all
    assert_equal retry_at, target.reload.metrics_next_poll_at
  end

  test "a rate limit is recorded as a throttle, not a failed poll" do
    use_fake_addon!("LimitedMetricsAddon")
    target = published_target
    Metrics::Poller.new.run
    assert_empty PostMetricPoll.all
    throttle_until = ProviderThrottle.blocking_until(target.social_account)
    assert_in_delta 2.hours.from_now, throttle_until, 5
    assert_in_delta 2.hours.from_now, target.reload.metrics_next_poll_at, 5
  end

  test "the poll ages come from the addon's config" do
    with_plugin_config("bluesky", metrics_poll_after: [7200, 172_800]) do
      assert_equal [2.hours, 2.days], Metrics::Schedule.ages(plugins(:bluesky))
    end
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
#   test "failed polls back off 1, 2 hours, and the third failure moves on to the next stage"
#   test "an account the provider throttled is not polled until the throttle ends"
#   test "a rate limit is recorded as a throttle, not a failed poll"
#   test "the poll ages come from the addon's config"
#   test "platforms without metrics, or past metrics_max_age_days, are not scheduled"
#
# MetricsPollerTest::FlakyMetricsAddon
#   fetch_metrics(context:, published_posts:)
#
# MetricsPollerTest::LimitedMetricsAddon
#   fetch_metrics(context:, published_posts:)  Raises RateLimited (account, two hours).
