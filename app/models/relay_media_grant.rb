# frozen_string_literal: true

# A single-delivery media URL for a relay (design specifications/10, POST
# /deliveries: fetch_url). Only the token's digest is stored.
class RelayMediaGrant < ApplicationRecord
  include DigestedToken

  self.primary_key = :token_digest

  LIFETIME = 1.hour

  belongs_to :relay_delivery
  belongs_to :media_asset

  def self.issue!(delivery, asset, now: Time.current)
    token = generate_token
    create!(token_digest: digest(token), relay_delivery: delivery, media_asset: asset, created_at: now,
            expires_at: now + LIFETIME)
    base = SignalCraft.settings.relay_media_base_url.presence || SignalCraft.settings.public_base_url
    ["#{base.to_s.chomp('/')}/integrations/#{delivery.social_account.plugin_id}/relay/media/#{token}", now + LIFETIME]
  end

  def self.find_live(token, now: Time.current)
    return nil if token.blank?

    where("expires_at > ?", now).find_by(token_digest: digest(token))
  end
end

#
# ============================================================================
# GLOSSARY: RelayMediaGrant
# ============================================================================
#
# RelayMediaGrant (this file)
#   Associations              belongs_to :relay_delivery, belongs_to :media_asset
#   LIFETIME
#   self.issue!(delivery, asset, now: Time.current)
#   self.find_live(token, now: Time.current)
