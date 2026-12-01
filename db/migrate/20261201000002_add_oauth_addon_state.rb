# frozen_string_literal: true

# Schema 1.6 (design specifications/08, Changes in 1.6): what an addon must
# keep between starting a sign-in and its callback, such as atproto OAuth's
# DPoP key and authorization server (11-9). Encrypted by the application.
# Databases created from 0001_core_schema.sql at 1.6 already have it.
class AddOauthAddonState < ActiveRecord::Migration[8.1]
  def up
    execute "ALTER TABLE oauth_states ADD COLUMN IF NOT EXISTS addon_state text"
  end

  def down
    remove_column :oauth_states, :addon_state, if_exists: true
  end
end
