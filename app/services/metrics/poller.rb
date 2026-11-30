# frozen_string_literal: true

module Metrics
  # Fetches metrics for published targets that are due (design
  # specifications/09, Polling schedule): up to 100 posts per account per
  # call, one snapshot row per reported metric, the poll's cost recorded and
  # counted against a paid provider's budget. A failed poll delays that
  # post's next poll by an hour; it never changes the publish state.
  class Poller
    SP = SignalCraft::SocialPublisher
    BATCH = 100
    RETRY_DELAY = 1.hour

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

      posts = targets.map { |t| SP::PublishedPost.new(remote_post_id: t.remote_post_id, published_at: t.published_at, target_id: t.id) }
      begin
        result = addon.fetch_metrics(context: Context.new(account), published_posts: posts)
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
      target.update_columns(metrics_next_poll_at: @now + RETRY_DELAY)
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
#   RETRY_DELAY
#   initialize(now: Time.current)
#   run(limit: 500)           Returns how many posts were polled.
#   (private)
#   poll(account, targets)
#   store(target, result, cost)
#   record_error(target, error)
#   record_cost(account, micros)  Paid reads count toward the provider's monthly usage (02-4, 09).
