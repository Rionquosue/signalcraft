# frozen_string_literal: true

# Keeps addons under their providers' rate limits before a request is sent
# (design specifications/02, Retries and rate limits; docs/plugins/
# configuration.md). Each addon's config lists rules:
#
#   - { name: posts, limit: 100, per_seconds: 900, scope: account, method: POST, path: "/2/tweets" }
#
# A rule counts the requests that match its method and path pattern (all
# requests when neither is given) per account, or per provider app (`app`),
# in a sliding window: this window's count plus the previous window's,
# weighted by how much of it still overlaps. A request that would go over
# raises RateLimited before anything is sent (delivery_state not_submitted),
# with retry_at at the end of the window, so publishing, metrics and store
# imports wait instead of calling the provider.
#
# Counting is one statement per rule in PostgreSQL, so every worker and web
# process shares the same counts.
class ProviderRateLimit
  SP = SignalCraft::SocialPublisher

  # The HTTP client for an addon, with its rate limits checked before each
  # request (and each redirect). `account_id`: the social or store account
  # the request is for; `app_id`: the provider app registration, if any.
  def self.client(plugin_id, account_id: nil, app_id: nil)
    rules = SignalCraft::Plugins::Config.for(plugin_id)&.rate_limits.to_a
    limiter = new(plugin_id, rules, account_id: account_id, app_id: app_id) if rules.any?
    SignalCraft::HttpClient.for_addons(before_request: limiter && ->(method, uri) { limiter.check!(method, uri) })
  end

  def initialize(plugin_id, rules, account_id: nil, app_id: nil)
    @plugin_id = plugin_id.to_s
    @rules = rules
    @keys = { "account" => account_id&.to_s, "app" => app_id.to_s }
  end

  # Counts the request against every rule it matches, or raises RateLimited
  # (and gives back what it counted) when one of them is used up.
  def check!(method, uri, now: Time.current)
    path = uri.path.to_s.empty? ? "/" : uri.path
    taken = []
    ProviderRequestWindow.uncached { count_all(method, path, now, taken) }
    nil
  end

  private

  def count_all(method, path, now, taken)
    @rules.each do |rule|
      next unless matches?(rule, method, path)

      key = @keys[rule["scope"]] or next
      window_start = take(rule, key, now)
      if window_start
        taken << [rule, key, window_start]
      else
        taken.each { |args| give_back(*args) }
        raise limited(rule, now)
      end
    end
  end

  def matches?(rule, method, path)
    (rule["method"].nil? || rule["method"] == method.to_s.upcase) &&
      (rule["path"].nil? || File.fnmatch?(rule["path"], path, File::FNM_EXTGLOB))
  end

  # The window counted in, or nil when the rule is used up.
  def take(rule, key, now)
    window = rule["per_seconds"]
    start = Time.at((now.to_i / window) * window).utc
    previous = ProviderRequestWindow.where(plugin_id: @plugin_id, rule: rule["name"], scope_key: key,
                                           window_start: start - window).pick(:requests).to_i
    carried = previous * (1 - ((now.to_f - start.to_f) / window))
    return nil if 1 + carried > rule["limit"]

    # exec_query, not select_value: the query cache must never answer this.
    sql = ApplicationRecord.sanitize_sql_array([<<~SQL, @plugin_id, rule["name"], key, start, start + (2 * window), carried, rule["limit"]])
      INSERT INTO provider_request_windows (plugin_id, rule, scope_key, window_start, requests, expires_at)
      VALUES (?, ?, ?, ?, 1, ?)
      ON CONFLICT (plugin_id, rule, scope_key, window_start)
      DO UPDATE SET requests = provider_request_windows.requests + 1
      WHERE provider_request_windows.requests + 1 + ? <= ?
      RETURNING requests
    SQL
    count = ProviderRequestWindow.connection.exec_query(sql, "ProviderRateLimit").rows.first&.first
    return nil unless count

    ProviderRequestWindow.where("expires_at < ?", now).delete_all if count.to_i == 1
    start
  end

  def give_back(rule, key, window_start)
    ProviderRequestWindow.where(plugin_id: @plugin_id, rule: rule["name"], scope_key: key, window_start: window_start)
                         .where("requests > 0").update_all("requests = requests - 1")
  end

  def limited(rule, now)
    window = rule["per_seconds"]
    retry_at = Time.at(((now.to_i / window) + 1) * window).utc
    SP::RateLimited.new("SignalCraft's limit for this provider (#{rule['name']}: #{rule['limit']} per " \
                        "#{rule['per_seconds']} seconds) is used up; it waits until #{retry_at.iso8601}.",
                        scope: rule["scope"] == "app" ? "provider_app" : "account", retry_at: retry_at,
                        provider_code: "local_rate_limit", delivery_state: "not_submitted")
  end
end

#
# ============================================================================
# GLOSSARY: ProviderRateLimit
# ============================================================================
#
# ProviderRateLimit (this file)
#   SP
#   self.client(plugin_id, account_id:, app_id:)  The addon HTTP client with the addon's rate limits checked
#                             before each request.
#   initialize(plugin_id, rules, account_id:, app_id:)
#   check!(method, uri, now:)  Counts the request against every matching rule, or raises RateLimited
#                             (not_submitted) and gives back what it counted.
#   (private)
#   count_all(method, path, now, taken)
#   matches?(rule, method, path)  Method and fnmatch path pattern; a rule without them matches every request.
#   take(rule, key, now)      Sliding-window count in one upsert; nil when the rule is used up.
#   give_back(rule, key, window_start)
#   limited(rule, now)        The RateLimited error, retry_at at the end of the window.
