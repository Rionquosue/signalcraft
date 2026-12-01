# frozen_string_literal: true

# Account status language (design specifications/05, Status language).
module AccountsHelper
  def account_status(account)
    case account.connection_status
    when "connected"
      expiry = account.respond_to?(:credentials_expires_at) && account.credentials_expires_at
      expiry ? "Connected · sign-in renews automatically" : "Connected"
    when "reauthorization_required" then "Sign-in expired · Reconnect to keep publishing"
    when "disconnected" then "Disconnected"
    when "plugin_unavailable" then "Provider addon unavailable"
    end
  end

  # The status as a badge: green when connected, amber when it needs action.
  def account_status_badge(account)
    tone = case account.connection_status
           when "connected" then "success"
           when "disconnected" then "neutral"
           else "warn"
           end
    tag.span(account_status(account), class: ["badge", tone])
  end

  def provider_summary(plugin)
    capabilities = plugin.manifest.fetch("capabilities", {})
    kinds = %w[text images video audio].select { |kind| capabilities[kind] == true }
    kinds.any? ? "Publishes #{kinds.to_sentence}" : "Publishing provider"
  end
end

#
# ============================================================================
# GLOSSARY: AccountsHelper
# ============================================================================
#
# AccountsHelper (this file)
#   account_status(account)
#   account_status_badge(account)  The status as a badge: green when connected, amber when it needs action.
#   provider_summary(plugin)
