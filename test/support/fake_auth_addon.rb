# frozen_string_literal: true

require_relative "fake_social_addon"

# A stand-in addon for connecting accounts: OAuth with PKCE, a credential
# form, refresh and revocation. Tests script what the "provider" returns.
class FakeAuthAddon < FakeSocialAddon
  SP = SignalCraft::SocialPublisher

  class << self
    attr_accessor :identity, :refresh_behaviour, :exchanged

    def reset_auth!
      reset!
      @identity = SP::AccountIdentity.new(provider_account_id: "did:plc:new", display_name: "New account", handle: "new.test")
      @refresh_behaviour = ->(context) { SP::CredentialSet.new(credentials: { "token" => "refreshed-#{context.credentials['token']}" }, expires_at: 1.hour.from_now) }
      @exchanged = []
    end
  end

  def authorization_request(context:, callback_url:, state:, pkce_challenge:)
    FakeSocialAddon.calls << [:authorization_request, { state: state, pkce_challenge: pkce_challenge }]
    SP::AuthorizationRequest.new(url: "https://#{context.instance_host}/oauth/authorize?state=#{state}&redirect_uri=#{callback_url}")
  end

  def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
    FakeAuthAddon.exchanged << { payload: callback_payload, verifier: pkce_verifier }
    SP::CredentialSet.new(credentials: { "token" => callback_payload["code"] || callback_payload["app_password"] },
                          expires_at: 1.hour.from_now, scopes: %w[write])
  end

  def account_identity(context:, credentials:)
    FakeAuthAddon.identity
  end

  def credential_form(context:)
    [SP::CredentialField.new(key: "identifier", label: "Handle", type: "string", required: true),
     SP::CredentialField.new(key: "app_password", label: "App password", type: "secret", required: true)]
  end

  def refresh_credentials(context:)
    FakeAuthAddon.refresh_behaviour.call(context)
  end

  def revoke_credentials(context:)
    FakeSocialAddon.calls << [:revoke, { token: context.credentials["token"] }]
  end
end

#
# ============================================================================
# GLOSSARY: FakeAuthAddon
# ============================================================================
#
# FakeAuthAddon (this file)
#   SP
#   identity, refresh_behaviour, exchanged (accessors)
#   self.reset_auth!
#   authorization_request(context:, callback_url:, state:, pkce_challenge:)
#   exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
#   account_identity(context:, credentials:)
#   credential_form(context:)
#   refresh_credentials(context:)
#   revoke_credentials(context:)
