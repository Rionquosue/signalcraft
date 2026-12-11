# frozen_string_literal: true

module Stores
  # Context handed to a commerce addon (04, Context services): credentials
  # decrypted for this call only, the owner's fee settings, the addon's
  # import state and the host HTTP client.
  class Context
    include AddonEndpoints::Access

    attr_reader :store_account, :settings, :state

    # `plugin_id` names the addon before a store account exists (connecting).
    def initialize(store_account: nil, plugin_id: nil, settings: {}, state: {})
      @store_account = store_account
      @plugin_id = plugin_id || store_account&.plugin_id
      @settings = store_account ? store_account.fees : settings
      @state = (store_account&.addon_state || state).deep_dup
    end

    def credentials
      JSON.parse(store_account&.credentials.to_s)
    rescue JSON::ParserError
      {}
    end

    # With the addon's rate limits (ProviderRateLimit), counted per store.
    def http = @http ||= ProviderRateLimit.client(@plugin_id, account_id: store_account&.id)

    def endpoint_plugin_id = @plugin_id
    def endpoint_instance_host = nil
  end
end

#
# ============================================================================
# GLOSSARY: Stores::Context
# ============================================================================
#
# Stores::Context (this file)
#   store_account, settings, state (readers)
#   initialize(store_account:, settings:, state:)
#   credentials
#   http                      The addon HTTP client with its rate limits (ProviderRateLimit).
#   endpoint_plugin_id, endpoint_instance_host  Which addon and server `endpoint(name)` resolves for
#                             (AddonEndpoints::Access).
