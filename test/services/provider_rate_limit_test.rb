# frozen_string_literal: true

require "test_helper"

# SignalCraft's own rate limits from each addon's config (rate_limits),
# counted before a request is sent (docs/plugins/configuration.md).
class ProviderRateLimitTest < ActiveSupport::TestCase
  SP = SignalCraft::SocialPublisher
  POSTS = { "name" => "posts", "limit" => 2, "per_seconds" => 60, "scope" => "account", "method" => "POST", "path" => "/2/tweets" }.freeze
  APP = { "name" => "app", "limit" => 3, "per_seconds" => 3600, "scope" => "app" }.freeze

  def limiter(account_id: "acct-1", app_id: "reg-1", rules: [POSTS, APP])
    ProviderRateLimit.new("x", rules, account_id: account_id, app_id: app_id)
  end

  def post!(limiter, path = "/2/tweets", now: Time.current) = limiter.check!("POST", URI("https://api.x.com#{path}"), now: now)

  test "a request over a rule's limit is refused before it is sent" do
    travel_to Time.utc(2026, 12, 11, 12, 0, 10) do
      2.times { post!(limiter) }
      error = assert_raises(SP::RateLimited) { post!(limiter) }
      assert_equal "account", error.scope
      assert_equal "not_submitted", error.delivery_state
      assert_equal Time.utc(2026, 12, 11, 12, 1, 0), error.retry_at
      assert_equal "local_rate_limit", error.provider_code
    end
  end

  test "rules count only the requests they match, per account" do
    travel_to Time.utc(2026, 12, 11, 12, 0, 10) do
      2.times { post!(limiter) }
      limiter.check!("GET", URI("https://api.x.com/2/tweets"), now: Time.current)
      assert_raises(SP::RateLimited) { post!(limiter) }
      post!(limiter(account_id: "acct-2", rules: [POSTS]))
    end
  end

  test "a refused request gives back what the other rules counted" do
    travel_to Time.utc(2026, 12, 11, 12, 0, 10) do
      # The app rule is counted first, then the posts rule refuses.
      2.times { post!(limiter(rules: [APP, POSTS])) }
      assert_raises(SP::RateLimited) { post!(limiter(rules: [APP, POSTS])) }
      assert_equal 2, ProviderRequestWindow.find_by(rule: "app").requests, "the refused request is not counted"
    end
  end

  test "an app rule covers every account, and account rules wait for an account" do
    travel_to Time.utc(2026, 12, 11, 12, 0, 10) do
      3.times { |i| limiter(account_id: nil, rules: [POSTS, APP]).check!("GET", URI("https://api.x.com/2/users/#{i}"), now: Time.current) }
      error = assert_raises(SP::RateLimited) { post!(limiter(account_id: "acct-9")) }
      assert_equal "provider_app", error.scope
      assert_nil ProviderRequestWindow.find_by(rule: "posts", scope_key: ""), "account rules skip requests without an account"
      assert_equal 0, ProviderRequestWindow.find_by(rule: "posts", scope_key: "acct-9").requests, "given back"
    end
  end

  test "the previous window still counts while it overlaps, so a boundary cannot double the rate" do
    travel_to Time.utc(2026, 12, 11, 12, 0, 50) do
      2.times { post!(limiter(rules: [POSTS])) }
    end
    travel_to Time.utc(2026, 12, 11, 12, 1, 5) do
      assert_raises(SP::RateLimited) { post!(limiter(rules: [POSTS])) }
    end
    travel_to Time.utc(2026, 12, 11, 12, 1, 40) do
      post!(limiter(rules: [POSTS]))
    end
  end

  test "the addon's client checks its config's rules before each request" do
    with_plugin_config("x", rate_limits: [POSTS.merge("limit" => 1)]) do
      client = ProviderRateLimit.client("x", account_id: "acct-1")
      hook = client.instance_variable_get(:@before_request)
      hook.call("POST", URI("https://api.x.com/2/tweets"))
      assert_raises(SP::RateLimited) { hook.call("POST", URI("https://api.x.com/2/tweets")) }
    end
    with_plugin_config("x", rate_limits: []) do
      assert_nil ProviderRateLimit.client("x").instance_variable_get(:@before_request)
    end
  end
end

#
# ============================================================================
# GLOSSARY: ProviderRateLimitTest
# ============================================================================
#
# ProviderRateLimitTest (this file)
#   SP, POSTS, APP
#   limiter(account_id:, app_id:, rules:)
#   post!(limiter, path, now:)
#   test "a request over a rule's limit is refused before it is sent"
#   test "rules count only the requests they match, per account"
#   test "a refused request gives back what the other rules counted"
#   test "an app rule covers every account, and account rules wait for an account"
#   test "the previous window still counts while it overlaps, so a boundary cannot double the rate"
#   test "the addon's client checks its config's rules before each request"
