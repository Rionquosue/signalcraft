# frozen_string_literal: true

# Schema 1.7 (design specifications/08, Changes in 1.7; 11-12): buyer details
# from stores. Encrypted by the application. Databases created from
# 0001_core_schema.sql at 1.7 already have all of this.
class AddCustomers < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS customers (
        id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        workspace_id    uuid NOT NULL REFERENCES workspaces,
        email           text,
        email_digest    bytea CHECK (octet_length(email_digest) = 32),
        name            text,
        responses       text,
        first_order_at  timestamptz,
        last_order_at   timestamptz,
        created_at      timestamptz NOT NULL DEFAULT now(),
        updated_at      timestamptz NOT NULL DEFAULT now(),
        UNIQUE (id, workspace_id),
        CHECK ((email IS NULL) = (email_digest IS NULL))
      );
      CREATE UNIQUE INDEX IF NOT EXISTS customers_email_digest_key ON customers (workspace_id, email_digest) WHERE email_digest IS NOT NULL;
      CREATE TABLE IF NOT EXISTS store_customers (
        id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        workspace_id         uuid NOT NULL,
        customer_id          uuid NOT NULL,
        store_account_id     uuid NOT NULL,
        provider_customer_id text NOT NULL CHECK (length(provider_customer_id) BETWEEN 1 AND 255),
        username             text,
        created_at           timestamptz NOT NULL DEFAULT now(),
        updated_at           timestamptz NOT NULL DEFAULT now(),
        UNIQUE (store_account_id, provider_customer_id),
        FOREIGN KEY (customer_id, workspace_id) REFERENCES customers (id, workspace_id) ON DELETE CASCADE,
        FOREIGN KEY (store_account_id, workspace_id) REFERENCES store_accounts (id, workspace_id)
      );
      CREATE INDEX IF NOT EXISTS store_customers_customer_idx ON store_customers (customer_id);
      ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS customer_id uuid REFERENCES customers ON DELETE SET NULL;
      ALTER TABLE store_orders ADD COLUMN IF NOT EXISTS responses text;
      ALTER TABLE store_order_items ADD COLUMN IF NOT EXISTS license_keys text;
      CREATE INDEX IF NOT EXISTS store_orders_customer_idx ON store_orders (customer_id) WHERE customer_id IS NOT NULL;
    SQL
  end

  def down
    execute <<~SQL
      ALTER TABLE store_order_items DROP COLUMN IF EXISTS license_keys;
      ALTER TABLE store_orders DROP COLUMN IF EXISTS responses;
      ALTER TABLE store_orders DROP COLUMN IF EXISTS customer_id;
      DROP TABLE IF EXISTS store_customers;
      DROP TABLE IF EXISTS customers;
    SQL
  end
end

#
# ============================================================================
# GLOSSARY: AddCustomers
# ============================================================================
#
# AddCustomers (this file)
#   up
#   down
