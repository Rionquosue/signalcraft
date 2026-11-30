# frozen_string_literal: true

# The day's random secret for visitor digests (design specifications/09,
# Privacy). Deleted after 48 hours, so a visitor cannot be followed across days.
class VisitorDigestSecret < ApplicationRecord
  self.primary_key = :day

  KEEP = 48.hours

  encrypts :secret

  def self.for(day)
    find_by(day: day)&.secret || begin
      create!(day: day, secret: SecureRandom.hex(32)).secret
    rescue ActiveRecord::RecordNotUnique
      find_by!(day: day).secret
    end
  end

  # 16 bytes of HMAC-SHA-256 over the IP address and user agent.
  def self.digest(ip, user_agent, now: Time.current)
    OpenSSL::HMAC.digest("SHA256", self.for(now.utc.to_date), "#{ip}\n#{user_agent}").byteslice(0, 16)
  end

  def self.cleanup!(now: Time.current) = where("day < ?", (now - KEEP).utc.to_date).delete_all
end

#
# ============================================================================
# GLOSSARY: VisitorDigestSecret
# ============================================================================
#
# VisitorDigestSecret (this file)
#   KEEP
#   self.for(day)
#   self.digest(ip, user_agent, now: Time.current)  16 bytes of HMAC-SHA-256 over the IP address and user agent.
#   self.cleanup!(now: Time.current)
