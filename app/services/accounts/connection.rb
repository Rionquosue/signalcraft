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

    # The registration for the server the user named (or the manifest's first
    # host), created on first use. App-password and API-key addons need no
    # provider app, so theirs is just the server; OAuth addons that register an
    # app per server (Mastodon) do it here through `register_app` and the
    # client credentials are stored encrypted (02-6, Requirements).
    def default_registration(plugin, instance_host = nil)
      named = instance_host.to_s.strip.downcase.chomp("/")
      host = named.sub(%r{\Ahttps?://}, "").presence || Array(plugin.manifest["hosts"]).find { |h| !h.include?("*") }
      return nil unless host&.match?(/\A[a-z0-9.-]+(:\d+)?\z/)

      # A plain-HTTP server (a LAN instance) keeps its scheme, and only when allowlisted.
      if named.start_with?("http://")
        return nil unless SignalCraft::HttpClient.for_addons.plain_http_allowed?(host.split(":").first)

        host = "http://#{host}"
      end

      existing = PluginAppRegistration.find_by(plugin_id: plugin.plugin_id, instance_host: host)
      return existing if existing

      redirect_uri = "#{SignalCraft.settings.public_base_url.to_s.chomp('/')}/integrations/#{plugin.plugin_id}/callback"
      addon = interactive?(plugin) && Publishing::Addons.publisher_for(plugin)
      if addon.respond_to?(:register_app)
        client = addon.register_app(http: SignalCraft::HttpClient.for_addons, redirect_uri: redirect_uri,
                                    api_url: AddonEndpoints.resolve(plugin.plugin_id, :api, instance_host: host))
        attributes = { credentials_source: "stored", client_credentials: JSON.generate(client) }
      elsif interactive?(plugin)
        # X, YouTube, TikTok, Instagram: the operator's app from deployment secrets (08).
        return nil unless operator_app?(plugin)

        attributes = { credentials_source: "operator_config" }
      else
        attributes = { credentials_source: "operator_config" }
      end
      PluginAppRegistration.create_or_find_by!(plugin_id: plugin.plugin_id, instance_host: host) do |registration|
        registration.assign_attributes(redirect_uri: redirect_uri, **attributes)
      end
    end

    # True when the deployment's provider_app_credentials name a client for this addon.
    def operator_app?(plugin)
      apps = JSON.parse(SignalCraft.settings.provider_app_credentials.to_s.presence || "{}")
      app = apps.is_a?(Hash) ? apps[plugin.plugin_id] : nil
      # TikTok configurations written before client_id was the shared name say client_key.
      app.is_a?(Hash) && (app["client_id"].presence || app["client_key"]).present?
    rescue JSON::ParserError
      false
    end

    def addon_for(registration)
      Publishing::Addons.publisher_for(registration.plugin) or raise Error, "This addon is not available."
    end

    # Starts an OAuth sign-in and returns the provider URL to redirect to.
    # `login_hint` (a handle) and `pkce` serve addons that offer a sign-in
    # alongside a credential form, such as Bluesky's atproto OAuth (11-9).
    def start_oauth!(registration:, workspace:, session:, callback_url:, reauthorize: nil, login_hint: nil, pkce: nil,
                     now: Time.current)
      state_token = OauthState.generate_token
      pkce = PKCE.include?(strategy(registration.plugin)) if pkce.nil?
      verifier = pkce ? SecureRandom.urlsafe_base64(48) : nil
      record = OauthState.create!(state_digest: OauthState.digest(state_token), session: session, user: session.user,
                                  workspace: workspace, plugin_app_registration: registration,
                                  reauthorize_social_account: reauthorize, pkce_verifier: verifier,
                                  created_at: now, expires_at: now + OauthState::LIFETIME)
      challenge = verifier && Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
      request = addon_for(registration).authorization_request(
        context: AuthContext.new(app_registration: registration, workspace: workspace, login_hint: login_hint),
        callback_url: callback_url, state: state_token, pkce_challenge: challenge
      )
      record.update!(addon_state: JSON.generate(request.state)) if request.respond_to?(:state) && request.state
      request.url
    end

    # Completes an OAuth sign-in from the provider's callback.
    def finish_oauth!(params:, session:, callback_url:)
      state = OauthState.consume!(params["state"], session: session)
      raise Error, "This sign-in link has expired. Start again." unless state

      yield state if block_given?
      registration = state.plugin_app_registration
      addon_state = state.addon_state.present? ? JSON.parse(state.addon_state) : nil
      context = AuthContext.new(app_registration: registration, workspace: state.workspace, oauth_state: addon_state)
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
        if account.persisted? && by && !Access::WorkspacePolicy.new(by, workspace.id).accounts.exists?(id: account.id)
        raise Error, "This connection cannot be updated with your workspace permissions."
      end
      account.assign_attributes(
          plugin_id: registration.plugin_id, display_name: identity.display_name.to_s[0, 255].presence || identity.provider_account_id.to_s,
          handle: identity.handle, profile_url: identity.profile_url, account_type: identity.account_type,
          credentials: JSON.generate(credential_set.credentials), credentials_expires_at: credential_set.expires_at,
          granted_scopes: Array(credential_set.scopes), connection_status: "connected",
          credentials_version: account.credentials_version.to_i + 1, connector: by, connected_at: Time.current
        )
        action = account.new_record? ? "account.connected" : "account.reconnected"
        account.save!
        refresh_capabilities(account, registration)
        AuditEvent.record!(action: action, workspace: workspace, subject: account, actor: by,
                           details: { plugin_id: registration.plugin_id })
        account
      end
    end

    # Per-account limits the addon reports, such as a server's character limit
    # (04, capabilities: may vary by account). Best effort; kept on failure.
    def refresh_capabilities(account, registration)
      addon = addon_for(registration)
      return unless addon.respond_to?(:capabilities)

      context = AuthContext.new(app_registration: registration, workspace: account.workspace, social_account: account)
      capabilities = addon.capabilities(context: context)
      account.update!(capabilities: capabilities, capabilities_fetched_at: Time.current) if capabilities.present?
    rescue SP::Error, SignalCraft::HttpClient::Error
      nil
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

#
# ============================================================================
# GLOSSARY: Accounts::Connection
# ============================================================================
#
# Accounts::Connection (this file)
#   SP
#   INTERACTIVE
#   PKCE
#   strategy(plugin)
#   interactive?(plugin)
#   operator_app?(plugin)     True when the deployment's provider_app_credentials name a client for this addon.
#   default_registration(plugin, instance_host = nil)  The registration for the server the user named (or the
#                             manifest's first host), created on first use.
#   addon_for(registration)
#   start_oauth!              Starts an OAuth sign-in and returns the provider URL to redirect to.
#   finish_oauth!(params:, session:, callback_url:)  Completes an OAuth sign-in from the provider's callback.
#   credential_fields(registration, workspace:)  The declarative credential form for API-key and app-password
#                             addons.
#   connect_with_form!(registration:, workspace:, values:, by:, reauthorize:)  Connects with submitted form
#                             values (never stored outside the account).
#   save!(registration:, workspace:, credential_set:, by:, reauthorize:)  Stores the credentials on the provider
#                             account they belong to.
#   refresh_capabilities(account, registration)  Per-account limits the addon reports, such as a server's
#                             character limit (04, capabilities: may vary by account).
#   disconnect!(account, by:)  Deletes the stored credentials at once; revocation at the provider is best effort
#                             (04: credential revocation is separate and explicit).
