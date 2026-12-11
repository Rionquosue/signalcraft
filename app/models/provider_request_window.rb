# frozen_string_literal: true

# Requests counted against one rate-limit rule of an addon's config, for one
# scope (an account, or this deployment's provider app) and one fixed window
# (ProviderRateLimit). Rows expire after two windows.
class ProviderRequestWindow < ApplicationRecord
  self.primary_key = %i[plugin_id rule scope_key window_start]
end

#
# ============================================================================
# GLOSSARY: ProviderRequestWindow
# ============================================================================
#
# ProviderRequestWindow (this file)
#   primary key               plugin_id, rule, scope_key, window_start
