# frozen_string_literal: true

require "base64"

module Accounts
  # Connecting, reconnecting and disconnecting social accounts (design
  # specifications/04, OAuth, webhooks and lifecycle; 02, Credential
  # storage). The host owns OAuth state, PKCE and encrypted storage; the
  # addon owns the provider exchange.
  module Connection
    SP = SignalCraft::SocialPublisher
    INTERACTIVE = %w[oauth2 oauth2_pkce atproto_oauth].freeze
    PKCE = %w[oauth2_pkce atproto_oauth].freeze

    class Error < StandardError; end

    module_function

    def strategy(plugin) = plugin.manifest.dig("auth", "strategy")

    def interactive?(plugin) = INTERACTIVE.include?(strategy(plugin))

    # App-password and API-key addons need no provider app: their registration
    # is just the server to sign in to, created on first use from the server
    # the user named or the manifest's first host.
    def default_registration(plugin, instance_host = nil)
      return nil if interactive?(plugin)

      host = instance_host.to_s.strip.downcase.delete_prefix("https://").chomp("/").presence ||
             Array(plugin.manifest["hosts"]).find { |h| !h.include?("*") }
      return nil unless host&.match?(/\A[a-z0-9.-]+(:\d+)?\z/)

      PluginAppRegistration.create_or_find_by!(plugin_id: plugin.plugin_id, instance_host: host) do |registration|
        registration.credentials_source = "operator_config"
        registration.redirect_uri = "#{SignalCraft.settings.public_base_url.to_s.chomp('/')}/integrations/#{plugin.plugin_id}/callback"
      end
    end

    def addon_for(registration)
      Publishing::Addons.publisher_for(registration.plugin) or raise Error, "This addon is not available."
    end

    # Starts an OAuth sign-in and returns the provider URL to redirect to.
    def start_oauth!(registration:, workspace:, session:, callback_url:, reauthorize: nil, now: Time.current)
      state_token = OauthState.generate_token
      verifier = PKCE.include?(strategy(registration.plugin)) ? SecureRandom.urlsafe_base64(48) : nil
      OauthState.create!(state_digest: OauthState.digest(state_token), session: session, user: session.user,
                         workspace: workspace, plugin_app_registration: registration,
                         reauthorize_social_account: reauthorize, pkce_verifier: verifier,
                         created_at: now, expires_at: now + OauthState::LIFETIME)
      challenge = verifier && Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
      request = addon_for(registration).authorization_request(
        context: AuthContext.new(app_registration: registration, workspace: workspace),
        callback_url: callback_url, state: state_token, pkce_challenge: challenge
      )
      request.url
    end

    # Completes an OAuth sign-in from the provider's callback.
    def finish_oauth!(params:, session:, callback_url:)
      state = OauthState.consume!(params["state"], session: session)
      raise Error, "This sign-in link has expired. Start again." unless state

      registration = state.plugin_app_registration
      context = AuthContext.new(app_registration: registration, workspace: state.workspace)
      credential_set = addon_for(registration).exchange_authorization(
        context: context, callback_payload: params.except("state"), callback_url: callback_url,
        pkce_verifier: state.pkce_verifier
      )
      save!(registration: registration, workspace: state.workspace, credential_set: credential_set, by: state.user,
            reauthorize: state.reauthorize_social_account)
    end

    # The declarative credential form for API-key and app-password addons.
    def credential_fields(registration, workspace:)
      addon_for(registration).credential_form(context: AuthContext.new(app_registration: registration, workspace: workspace))
    end

    # Connects with submitted form values (never stored outside the account).
    def connect_with_form!(registration:, workspace:, values:, by:, reauthorize: nil)
      fields = credential_fields(registration, workspace: workspace)
      payload = fields.to_h { |field| [field.key, values[field.key].to_s.strip] }
      missing = fields.select { |field| field.required && payload[field.key].empty? }
      raise Error, "Fill in #{missing.map(&:label).join(', ')}." if missing.any?

      credential_set = addon_for(registration).exchange_authorization(
        context: AuthContext.new(app_registration: registration, workspace: workspace),
        callback_payload: payload, callback_url: nil, pkce_verifier: nil
      )
      save!(registration: registration, workspace: workspace, credential_set: credential_set, by: by,
            reauthorize: reauthorize)
    end

    # Stores the credentials on the provider account they belong to. A
    # reconnection must resolve to the same provider account.
    def save!(registration:, workspace:, credential_set:, by:, reauthorize: nil)
      context = AuthContext.new(app_registration: registration, workspace: workspace)
      identity = addon_for(registration).account_identity(context: context, credentials: credential_set.credentials)
      if reauthorize && reauthorize.provider_account_id != identity.provider_account_id.to_s
        raise Error, "You signed in as a different account. Sign in as #{reauthorize.display_name} to reconnect it."
      end

      SocialAccount.transaction do
        account = SocialAccount.lock.find_or_initialize_by(workspace: workspace, plugin_app_registration: registration,
                                                           provider_account_id: identity.provider_account_id.to_s)
        account.assign_attributes(
          plugin_id: registration.plugin_id, display_name: identity.display_name.to_s[0, 255].presence || identity.provider_account_id.to_s,
          handle: identity.handle, profile_url: identity.profile_url, account_type: identity.account_type,
          credentials: JSON.generate(credential_set.credentials), credentials_expires_at: credential_set.expires_at,
          granted_scopes: Array(credential_set.scopes), connection_status: "connected",
          credentials_version: account.credentials_version.to_i + 1, connector: by, connected_at: Time.current
        )
        action = account.new_record? ? "account.connected" : "account.reconnected"
        account.save!
        AuditEvent.record!(action: action, workspace: workspace, subject: account, actor: by,
                           details: { plugin_id: registration.plugin_id })
        account
      end
    end

    # Deletes the stored credentials at once; revocation at the provider is
    # best effort (04: credential revocation is separate and explicit).
    def disconnect!(account, by:)
      addon = Publishing::Addons.publisher_for(account.plugin)
      if addon.respond_to?(:revoke_credentials)
        begin
          addon.revoke_credentials(context: AuthContext.new(app_registration: account.plugin_app_registration,
                                                            workspace: account.workspace, social_account: account))
        rescue SP::Error, SignalCraft::HttpClient::Error
          nil
        end
      end
      account.update!(credentials: nil, credentials_expires_at: nil, connection_status: "disconnected",
                      credentials_version: account.credentials_version + 1)
      AuditEvent.record!(action: "account.disconnected", workspace: account.workspace, subject: account, actor: by)
    end
  end
end
