# frozen_string_literal: true

module Metrics
  # Account-level context for fetch_metrics (04, Context services).
  class Context
    include AddonEndpoints::Access

    attr_reader :social_account, :settings

    def initialize(account)
      @social_account = account
      @settings = WorkspacePlugin.find_by(workspace_id: account.workspace_id, plugin_id: account.plugin_id)&.resolved_settings || {}
    end

    def credentials
      JSON.parse(social_account.credentials.to_s)
    rescue JSON::ParserError
      {}
    end

    # With the addon's rate limits (ProviderRateLimit).
    def http
      @http ||= ProviderRateLimit.client(social_account.plugin_id, account_id: social_account.id,
                                                                   app_id: social_account.plugin_app_registration_id)
    end

    def endpoint_plugin_id = social_account.plugin_id
    def endpoint_instance_host = social_account.plugin_app_registration&.instance_host
  end
end

#
# ============================================================================
# GLOSSARY: Metrics::Context
# ============================================================================
#
# Metrics::Context (this file)
#   social_account, settings (readers)
#   initialize(account)
#   credentials
#   http                      The addon HTTP client with its rate limits (ProviderRateLimit).
#   endpoint_plugin_id, endpoint_instance_host  Which addon and server `endpoint(name)` resolves for
#                             (AddonEndpoints::Access).
