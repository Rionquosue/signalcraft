# frozen_string_literal: true

# Schema 1.3 (design specifications/08, Changes in 1.3): owner-approved
# tracked-link domains and the daily visitor-digest secrets (09). Databases
# created from 0001_core_schema.sql at 1.3 already have both tables.
class AddLinkDomainsAndVisitorSecrets < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS approved_link_domains (
        workspace_id uuid NOT NULL REFERENCES workspaces ON DELETE CASCADE,
        domain       text NOT NULL CHECK (domain = lower(domain) AND domain ~ '^[a-z0-9.-]{1,253}$'),
        created_by   uuid REFERENCES users ON DELETE SET NULL,
        created_at   timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (workspace_id, domain)
      );
      CREATE TABLE IF NOT EXISTS visitor_digest_secrets (
        day        date PRIMARY KEY,
        secret     text NOT NULL,
        created_at timestamptz NOT NULL DEFAULT now()
      );
    SQL
  end

  def down
    drop_table :visitor_digest_secrets, if_exists: true
    drop_table :approved_link_domains, if_exists: true
  end
end
