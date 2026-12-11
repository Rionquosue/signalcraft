# frozen_string_literal: true

# Request counts for the rate limits in each addon's config (rate_limits in
# config/plugins/<id>.yml): one row per rule, scope and window, counted
# before a request is sent so SignalCraft stays under a provider's limits
# instead of waiting to be told it went over (ProviderRateLimit).
class CreateProviderRequestWindows < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS provider_request_windows (
        plugin_id text NOT NULL,
        rule text NOT NULL,
        scope_key text NOT NULL,
        window_start timestamptz NOT NULL,
        requests integer NOT NULL DEFAULT 0 CHECK (requests >= 0),
        expires_at timestamptz NOT NULL,
        PRIMARY KEY (plugin_id, rule, scope_key, window_start)
      );
      CREATE INDEX IF NOT EXISTS provider_request_windows_expiry ON provider_request_windows (expires_at);
    SQL
  end

  def down
    drop_table :provider_request_windows
  end
end

# GLOSSARY: CreateProviderRequestWindows
#   up    Adds per-rule request counts for addon rate limits.
#   down  Removes them.
