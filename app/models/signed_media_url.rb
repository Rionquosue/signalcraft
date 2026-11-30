# frozen_string_literal: true

# A temporary public URL for one validated asset, issued only when
# PUBLIC_MEDIA_BASE_URL is set, so a provider can fetch the media (design
# specifications/02, Signed provider fetches; 08 signed_media_urls). Only the
# token's digest is stored; revocation is checked on every fetch.
class SignedMediaUrl < ApplicationRecord
  include DigestedToken

  belongs_to :media_asset
  belongs_to :publish_attempt, optional: true

  # Kept this long after expiry for the fetch counters (08, retention).
  RETENTION = 7.days

  scope :live, ->(now = Time.current) { where(revoked_at: nil).where("expires_at > ?", now) }

  def self.available? = SignalCraft.settings.public_media_base_url.present?

  # Returns the URL. Raises when the server has no public media origin.
  def self.issue!(asset, publish_attempt: nil, expires_in: nil, now: Time.current)
    raise ArgumentError, "no public media origin is configured" unless available?
    raise ArgumentError, "only validated media can be shared" unless asset.ready?

    token = generate_token
    create!(media_asset: asset, workspace_id: asset.workspace_id, publish_attempt: publish_attempt,
            token_digest: digest(token), created_at: now,
            expires_at: now + (expires_in || SignalCraft.settings.signed_media_url_ttl_seconds.seconds))
    "#{SignalCraft.settings.public_media_base_url.to_s.chomp('/')}/fetch/#{token}"
  end

  def self.find_live(token, now: Time.current)
    return nil if token.blank?

    live(now).find_by(token_digest: digest(token))
  end

  def self.cleanup!(now: Time.current) = where("expires_at < ?", now - RETENTION).delete_all

  def revoke!(now: Time.current) = update!(revoked_at: now)
end

#
# ============================================================================
# GLOSSARY: SignedMediaUrl
# ============================================================================
#
# SignedMediaUrl (this file)
#   Associations              belongs_to :media_asset, belongs_to :publish_attempt
#   RETENTION                 Kept this long after expiry for the fetch counters (08, retention).
#   live (scope)
#   self.available?
#   self.issue!(asset, publish_attempt:, expires_in:, now:)  Returns the URL.
#   self.find_live(token, now: Time.current)
#   self.cleanup!(now: Time.current)
#   revoke!(now: Time.current)
