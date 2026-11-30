# frozen_string_literal: true

module Links
  # Records one click and classifies it (design specifications/09, Click
  # logging and bot filtering): known preview agents, requests that do not
  # accept HTML, and bursts of distinct visitors right after publishing are
  # bots. Raw rows keep only a daily visitor digest and the referrer's host.
  module Clicks
    BURST_WINDOW = 120.seconds

    module_function

    def record!(link, ip:, user_agent:, accept:, referrer:, now: Time.current)
      digest = VisitorDigestSecret.digest(ip, user_agent, now: now)
      reason = bot_reason(link, user_agent.to_s, accept.to_s, digest, now)
      LinkClick.transaction do
        first_today = reason.nil? && !LinkClick.where(tracked_link_id: link.id, visitor_digest: digest, is_bot: false)
                                               .where("occurred_at >= ?", now.utc.beginning_of_day).exists?
        LinkClick.create!(tracked_link: link, occurred_at: now, visitor_digest: digest, is_bot: !reason.nil?,
                          bot_reason: reason, referrer_host: referrer_host(referrer))
        increment_daily!(link, now.utc.to_date, human: reason.nil?, unique: first_today)
      end
      reason
    end

    def bot_reason(link, user_agent, accept, digest, now)
      agents = Array(SignalCraft.settings.bot_user_agents)
      return "known_agent" if user_agent.empty? || agents.any? { |agent| user_agent.downcase.include?(agent.downcase) }
      return "not_browser" unless accept.include?("text/html")

      published = link.post_target&.published_at
      if published && now - published <= BURST_WINDOW
        visitors = LinkClick.where(tracked_link_id: link.id, occurred_at: published..now).distinct.count(:visitor_digest)
        visitors += 1 unless LinkClick.exists?(tracked_link_id: link.id, visitor_digest: digest, occurred_at: published..now)
        return "publish_burst" if visitors > SignalCraft.settings.bot_burst_threshold
      end
      nil
    end

    def referrer_host(referrer)
      URI(referrer.to_s).host&.downcase&.slice(0, 253)
    rescue URI::InvalidURIError
      nil
    end

    def increment_daily!(link, day, human:, unique:)
      LinkClick.connection.exec_update(<<~SQL, "link_click_daily", [link.id, day, human ? 1 : 0, unique ? 1 : 0, human ? 0 : 1])
        INSERT INTO link_click_daily (tracked_link_id, day, human_clicks, unique_visitors, bot_clicks)
        VALUES ($1, $2, $3, $4, $5)
        ON CONFLICT (tracked_link_id, day) DO UPDATE SET
          human_clicks = link_click_daily.human_clicks + EXCLUDED.human_clicks,
          unique_visitors = link_click_daily.unique_visitors + EXCLUDED.unique_visitors,
          bot_clicks = link_click_daily.bot_clicks + EXCLUDED.bot_clicks
      SQL
    end

    # Raw clicks after the retention period; totals stay (09, Privacy).
    def cleanup!(now: Time.current)
      LinkClick.where("occurred_at < ?", now - SignalCraft.settings.click_raw_retention_days.days).delete_all
    end
  end
end

#
# ============================================================================
# GLOSSARY: Links::Clicks
# ============================================================================
#
# Links::Clicks (this file)
#   BURST_WINDOW
#   record!(link, ip:, user_agent:, accept:, referrer:, now:)
#   bot_reason(link, user_agent, accept, digest, now)
#   referrer_host(referrer)
#   increment_daily!(link, day, human:, unique:)
#   cleanup!(now: Time.current)  Raw clicks after the retention period; totals stay (09, Privacy).
