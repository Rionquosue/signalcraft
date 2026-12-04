# frozen_string_literal: true

module Stores
  # Connecting and disconnecting stores through commerce addons (04).
  module Connection
    SP = SignalCraft::SocialPublisher

    class Error < StandardError; end

    module_function

    def addon_for(plugin)
      Publishing::Addons.commerce_for(plugin) or raise Error, "This store addon is not available."
    end

    def credential_fields(plugin) = addon_for(plugin).credential_form(context: Context.new(plugin_id: plugin.plugin_id))

    # Returns [store account, warning or nil].
    def connect!(workspace:, plugin:, values:, by:)
      fields = credential_fields(plugin)
      payload = fields.to_h { |field| [field.key, values[field.key].to_s.strip] }
      missing = fields.select { |field| field.required && payload[field.key].empty? }
      raise Error, "Fill in #{missing.map(&:label).join(', ')}." if missing.any?

      addon = addon_for(plugin)
      credential_set = addon.exchange_authorization(context: Context.new(plugin_id: plugin.plugin_id), callback_payload: payload, callback_url: nil, pkce_verifier: nil)
      probe = Context.new(plugin_id: plugin.plugin_id)
      probe.define_singleton_method(:credentials) { credential_set.credentials }
      identity = addon.account_identity(context: probe)
      store = StoreAccount.find_or_initialize_by(workspace: workspace, plugin_id: plugin.plugin_id,
                                                 provider_store_id: identity.provider_store_id.to_s)
      store.assign_attributes(display_name: identity.display_name.to_s[0, 255], store_url: identity.store_url,
                              credentials: JSON.generate(credential_set.credentials), connection_status: "connected",
                              credentials_version: store.credentials_version.to_i + 1, connector: by, next_import_at: Time.current)
      store.save!
      AuditEvent.record!(action: "store.connected", workspace: workspace, subject: store, actor: by, details: { plugin_id: plugin.plugin_id })
      [store, addon.respond_to?(:credential_warning) ? addon.credential_warning(credential_set.credentials) : nil]
    end

    def disconnect!(store, by:)
      store.update!(credentials: nil, connection_status: "disconnected", next_import_at: nil)
      AuditEvent.record!(action: "store.disconnected", workspace: store.workspace, subject: store, actor: by)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Stores::Connection
# ============================================================================
#
# Stores::Connection (this file)
#   SP
#   addon_for(plugin)
#   credential_fields(plugin)
#   connect!(workspace:, plugin:, values:, by:)  Returns [store account, warning or nil].
#   disconnect!(store, by:)
