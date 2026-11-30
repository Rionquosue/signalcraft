# frozen_string_literal: true

module Metrics
  # Account-level context for fetch_metrics (04, Context services).
  class Context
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

    def http = @http ||= SignalCraft::HttpClient.for_addons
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
#   http
