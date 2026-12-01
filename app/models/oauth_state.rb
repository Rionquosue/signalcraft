# frozen_string_literal: true

# A pending OAuth sign-in (design specifications/04, OAuth, webhooks and
# lifecycle): single-use, bound to the browser session and user that started
# it, and valid for 10 minutes. Only the state's digest is stored; the PKCE
# verifier is encrypted.
class OauthState < ApplicationRecord
  include DigestedToken

  LIFETIME = 10.minutes

  belongs_to :session
  belongs_to :user
  belongs_to :workspace
  belongs_to :plugin_app_registration
  belongs_to :reauthorize_social_account, class_name: "SocialAccount", optional: true

  encrypts :pkce_verifier
  encrypts :addon_state

  # Marks the state used and returns it, or nil when it is unknown, expired,
  # already used or belongs to another session.
  def self.consume!(token, session:, now: Time.current)
    return nil if token.blank?

    transaction do
      state = lock.find_by(state_digest: digest(token))
      next nil unless state && state.consumed_at.nil? && state.expires_at > now && state.session_id == session.id

      state.update!(consumed_at: now)
      state
    end
  end
end

#
# ============================================================================
# GLOSSARY: OauthState
# ============================================================================
#
# OauthState (this file)
#   Associations              belongs_to :session, belongs_to :user, belongs_to :workspace, belongs_to
#                             :plugin_app_registration, belongs_to :reauthorize_social_account
#   LIFETIME
#   self.consume!(token, session:, now: Time.current)  Marks the state used and returns it, or nil when it is
#                             unknown, expired, already used or belongs to another session.
