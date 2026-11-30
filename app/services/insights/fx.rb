# frozen_string_literal: true

module Insights
  # Currency conversion through EUR with the European Central Bank's daily
  # reference rates (design specifications/09, Orders and profit). An order
  # without a rate for its date uses the most recent earlier rate up to 7
  # days old; beyond that it cannot be converted and is excluded and flagged.
  module Fx
    ECB_DAILY = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"
    ECB_90_DAYS = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist-90d.xml"
    MAX_STALENESS = 7
    ZERO_DECIMAL = %w[JPY KRW VND CLP ISK HUF TWD UGX].freeze

    module_function

    def exponent(currency) = ZERO_DECIMAL.include?(currency) ? 0 : 2

    # Fetches the ECB feed and stores every rate in it; returns how many.
    def refresh!(http: SignalCraft::HttpClient.new, url: ECB_90_DAYS)
      response = http.get(url)
      raise SignalCraft::HttpClient::Error, "ECB answered #{response.status}" unless response.success?

      rows = []
      # The feed's shape is fixed: <Cube time="..."> days holding <Cube currency="..." rate="..."/>.
      response.body.to_s.scan(%r{<Cube\s+time=['"](\d{4}-\d{2}-\d{2})['"]\s*>(.*?)</Cube>}m).each do |time, cubes|
        date = Date.iso8601(time)
        rows << { currency: "EUR", rate_date: date, per_eur: 1, source: "ecb", fetched_at: Time.current }
        cubes.scan(/<Cube\s+currency=['"]([A-Z]{3})['"]\s+rate=['"]([\d.]+)['"]\s*\/>/).each do |currency, rate|
          rows << { currency: currency, rate_date: date, per_eur: rate.to_d, source: "ecb", fetched_at: Time.current }
        end
      end
      FxRate.upsert_all(rows, unique_by: %i[currency rate_date]) if rows.any?
      rows.size
    end

    def rate(currency, date)
      return 1.to_d if currency == "EUR"

      FxRate.where(currency: currency, rate_date: (date - MAX_STALENESS)..date).order(rate_date: :desc).pick(:per_eur)
    end

    # Converts minor units on `date`; nil when either rate is missing.
    def convert(amount_minor, from, to, date)
      return amount_minor.to_d if from == to

      from_rate = rate(from, date)
      to_rate = rate(to, date)
      return nil unless from_rate && to_rate

      major = amount_minor.to_d / (10**exponent(from))
      major / from_rate * to_rate * (10**exponent(to))
    end
  end
end

#
# ============================================================================
# GLOSSARY: Insights::Fx
# ============================================================================
#
# Insights::Fx (this file)
#   ECB_DAILY
#   ECB_90_DAYS
#   MAX_STALENESS
#   ZERO_DECIMAL
#   exponent(currency)
#   refresh!(http:, url:)     Fetches the ECB feed and stores every rate in it; returns how many.
#   rate(currency, date)
#   convert(amount_minor, from, to, date)  Converts minor units on `date`; nil when either rate is missing.
