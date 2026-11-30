# frozen_string_literal: true

# Paid-API spending per addon per calendar month (design specifications/08,
# provider_usage), in micro-dollars.
class ProviderUsage < ApplicationRecord
  self.table_name = "provider_usage"
  self.primary_key = %i[plugin_id period_start]
end

#
# ============================================================================
# GLOSSARY: ProviderUsage
# ============================================================================
#
# ProviderUsage (this file)
#   (no methods)              Paid-API spending per addon per calendar month (design specifications/08,
#                             provider_usage), in micro-dollars.
