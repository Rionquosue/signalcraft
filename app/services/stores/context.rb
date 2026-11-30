# frozen_string_literal: true

module Stores
  # Context handed to a commerce addon (04, Context services): credentials
  # decrypted for this call only, the owner's fee settings, the addon's
  # import state and the host HTTP client.
  class Context
    attr_reader :store_account, :settings, :state

    def initialize(store_account: nil, settings: {}, state: {})
      @store_account = store_account
      @settings = store_account ? store_account.fees : settings
      @state = (store_account&.addon_state || state).deep_dup
    end

    def credentials
      JSON.parse(store_account&.credentials.to_s)
    rescue JSON::ParserError
      {}
    end

    def http = @http ||= SignalCraft::HttpClient.for_addons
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
#   http
