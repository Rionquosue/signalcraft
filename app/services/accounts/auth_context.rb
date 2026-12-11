# frozen_string_literal: true

module Accounts
  # Context handed to an addon while connecting or refreshing an account
  # (design specifications/04, Context services). Built per call.
  class AuthContext
    include AddonEndpoints::Access

    attr_reader :app_registration, :social_account, :settings, :login_hint, :oauth_state

    # `login_hint`: what the person typed to start a sign-in (a handle);
    # `oauth_state`: the addon's own state saved when the sign-in started.
    def initialize(app_registration:, workspace:, social_account: nil, login_hint: nil, oauth_state: nil)
      @app_registration = app_registration
      @social_account = social_account
      @login_hint = login_hint
      @oauth_state = oauth_state
      @settings = WorkspacePlugin.find_by(workspace: workspace, plugin_id: app_registration.plugin_id)&.resolved_settings || {}
    end

    def instance_host = app_registration.instance_host

    def endpoint_plugin_id = app_registration.plugin_id
    def endpoint_instance_host = instance_host

    def redirect_uri = app_registration.redirect_uri

    # The provider app's client credentials, decrypted only for this call:
    # the deployment's app from config/plugins/<id>.yml, or the app this
    # deployment registered on the server (Mastodon).
    def client_credentials
      if app_registration.operator_config?
        SignalCraft::Plugins::Config.for(app_registration.plugin_id)&.credentials || {}
      else
        JSON.parse(app_registration.client_credentials.to_s)
      end
    rescue JSON::ParserError
      {}
    end

    # The account's current credentials (refresh only).
    def credentials
      JSON.parse(social_account&.credentials.to_s)
    rescue JSON::ParserError
      {}
    end

    def http
      # With the addon's rate limits (ProviderRateLimit); account rules apply once there is an account.
      @http ||= ProviderRateLimit.client(app_registration.plugin_id, account_id: social_account&.id,
                                                                     app_id: app_registration.id)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Accounts::AuthContext
# ============================================================================
#
# Accounts::AuthContext (this file)
#   app_registration, social_account, settings, login_hint, oauth_state (readers)
#   initialize(app_registration:, workspace:, social_account:, login_hint:, oauth_state:)  `login_hint`: what
#                             the person typed to start a sign-in (a handle); `oauth_state`: the addon's own
#                             state saved when the sign-in started.
#   instance_host
#   endpoint_plugin_id, endpoint_instance_host  Which addon and server `endpoint(name)` resolves for
#                             (AddonEndpoints::Access).
#   redirect_uri
#   client_credentials        The provider app's client credentials (config/plugins/<id>.yml or the stored
#                             registration), decrypted only for this call.
#   credentials               The account's current credentials (refresh only).
#   http                      The addon HTTP client with its rate limits (ProviderRateLimit).
