# frozen_string_literal: true

module Accounts
  # Context handed to an addon while connecting or refreshing an account
  # (design specifications/04, Context services). Built per call.
  class AuthContext
    attr_reader :app_registration, :social_account, :settings

    def initialize(app_registration:, workspace:, social_account: nil)
      @app_registration = app_registration
      @social_account = social_account
      @settings = WorkspacePlugin.find_by(workspace: workspace, plugin_id: app_registration.plugin_id)&.resolved_settings || {}
    end

    def instance_host = app_registration.instance_host

    def redirect_uri = app_registration.redirect_uri

    # The provider app's client credentials, decrypted only for this call.
    def client_credentials
      if app_registration.operator_config?
        JSON.parse(SignalCraft.settings.provider_app_credentials.to_s.presence || "{}").fetch(app_registration.plugin_id, {})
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
      @http ||= SignalCraft::HttpClient.for_addons
    end
  end
end

#
# ============================================================================
# GLOSSARY: Accounts::AuthContext
# ============================================================================
#
# Accounts::AuthContext (this file)
#   app_registration, social_account, settings (readers)
#   initialize(app_registration:, workspace:, social_account:)
#   instance_host
#   redirect_uri
#   client_credentials        The provider app's client credentials, decrypted only for this call.
#   credentials               The account's current credentials (refresh only).
#   http
