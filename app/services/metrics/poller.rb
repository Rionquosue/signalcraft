# frozen_string_literal: true

module Metrics
  # Fetches metrics for published targets that are due (design
  # specifications/09, Polling schedule): up to 100 posts per account per
  # call, one snapshot row per reported metric, the poll's cost recorded and
  # counted against a paid provider's budget. A failed poll is retried after
  # 1, 2 and then 4 hours; after MAX_ERRORS failures at one stage the post
  # moves on to its next scheduled poll, so a provider that keeps failing is
  # not called every hour forever. Accounts the provider throttled
  # (ProviderThrottle) are not polled until the throttle ends. Polling never
  # changes the publish state.
  class Poller
    SP = SignalCraft::SocialPublisher
    BATCH = 100
    RETRY_DELAY = 1.hour
    MAX_ERRORS = 3

    def initialize(now: Time.current)
      @now = now
    end

    # Returns how many posts were polled.
    def run(limit: 500)
      due = PostTarget.where(state: "published").where("metrics_next_poll_at <= ?", @now)
                      .order(:metrics_next_poll_at).limit(limit).includes(social_account: :plugin)
      due.group_by(&:social_account).sum do |account, targets|
        targets.each_slice(BATCH).sum { |batch| poll(account, batch) }
      end
    end

    private

    def poll(account, targets)
      addon = Publishing::Addons.publisher_for(account.plugin)
      return 0 unless addon.respond_to?(:fetch_metrics) && account.connected?

      # The provider asked to wait: poll again when the throttle ends.
      if (retry_at = ProviderThrottle.blocking_until(account, now: @now))
        PostTarget.where(id: targets.map(&:id)).update_all(metrics_next_poll_at: retry_at)
        return 0
      end

      posts = targets.map { |t| SP::PublishedPost.new(remote_post_id: t.remote_post_id, published_at: t.published_at, target_id: t.id) }
      begin
        result = addon.fetch_metrics(context: Context.new(account), published_posts: posts)
      rescue SP::RateLimited => e
        rate_limited(account, targets, e)
        return 0
      rescue SP::Error, SignalCraft::HttpClient::Error => e
        targets.each { |target| record_error(target, e) }
        return targets.size
      end
      cost_share = targets.empty? ? 0 : result.cost_micros.to_i / targets.size
      record_cost(account, result.cost_micros.to_i)
      targets.each { |target| store(target, result, cost_share) }
      targets.size
    end

    def store(target, result, cost)
      values = Array((result.posts || {})[target.remote_post_id])
      reason = (result.unavailable || {})[target.remote_post_id]
      PostTarget.transaction do
        values.each do |value|
          next unless SP::METRIC_KEYS.include?(value.key.to_s) && value.value.to_f >= 0

          PostMetricSnapshot.upsert({ post_target_id: target.id, metric_key: value.key.to_s, captured_at: @now,
                                      value: value.value, provider_name: value.provider_name.to_s[0, 100] },
                                    unique_by: %i[post_target_id metric_key captured_at])
        end
        PostMetricPoll.create!(post_target: target, stage: target.metrics_stage, polled_at: @now, cost_micros: cost,
                               outcome: reason ? "unavailable" : "ok")
        next_stage = target.metrics_stage + 1
        # A post the provider no longer reports is not polled again.
        next_at = reason ? nil : Schedule.poll_at(target.social_account.plugin, target.published_at, next_stage)
        target.update_columns(metrics_stage: next_stage, metrics_next_poll_at: next_at)
      end
    end

    def record_error(target, error)
      code = (error.respond_to?(:provider_code) && error.provider_code.presence) || error.class.name.demodulize
      PostMetricPoll.create!(post_target: target, stage: target.metrics_stage, polled_at: @now, outcome: "error",
                             error_code: code.to_s[0, 64])
      errors = PostMetricPoll.where(post_target: target, stage: target.metrics_stage, outcome: "error").count
      if errors >= MAX_ERRORS
        # Give up on this stage; the next scheduled poll still happens.
        next_stage = target.metrics_stage + 1
        target.update_columns(metrics_stage: next_stage,
                              metrics_next_poll_at: Schedule.poll_at(target.social_account.plugin, target.published_at, next_stage))
      else
        target.update_columns(metrics_next_poll_at: @now + (RETRY_DELAY * (2**(errors - 1))))
      end
    end

    # A rate limit (the provider's, or SignalCraft's own from the addon's
    # config) is not a failure: record it for the account and wait.
    def rate_limited(account, targets, error)
      retry_at = [error.retry_at || (@now + RETRY_DELAY), @now + 1.minute].max
      ProviderThrottle.record!(account, scope: error.scope, retry_at: retry_at, now: @now)
      PostTarget.where(id: targets.map(&:id)).update_all(metrics_next_poll_at: retry_at)
    end

    # Paid reads count toward the provider's monthly usage (02-4, 09).
    def record_cost(account, micros)
      return if micros.zero?

      Publishing::Budget.record_spend!(account.plugin_id, micros, now: @now)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Metrics::Poller
# ============================================================================
#
# Metrics::Poller (this file)
#   SP
#   BATCH
#   RETRY_DELAY               The first retry after a failed poll; doubled after each further failure.
#   MAX_ERRORS                Failed polls at one stage before the post moves on to its next stage.
#   initialize(now: Time.current)
#   run(limit: 500)           Returns how many posts were polled.
#   (private)
#   poll(account, targets)
#   store(target, result, cost)
#   record_error(target, error)  Retries after 1, 2, 4 hours; after MAX_ERRORS moves on to the next stage.
#   rate_limited(account, targets, error)  Records the throttle and waits until it ends.
#   record_cost(account, micros)  Paid reads count toward the provider's monthly usage (02-4, 09).
