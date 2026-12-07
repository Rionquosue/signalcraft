# frozen_string_literal: true

class AddWorkspaceAccessGroups < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      ALTER TABLE users ADD COLUMN IF NOT EXISTS server_admin boolean NOT NULL DEFAULT false;
      ALTER TABLE memberships ADD COLUMN IF NOT EXISTS group_managed boolean NOT NULL DEFAULT false;
      CREATE UNIQUE INDEX IF NOT EXISTS memberships_id_workspace_key ON memberships (id, workspace_id);
      CREATE TABLE IF NOT EXISTS access_groups (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        workspace_id uuid NOT NULL REFERENCES workspaces ON DELETE CASCADE,
        name text NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
        rules jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(rules) = 'array' AND jsonb_array_length(rules) <= 1000),
        created_at timestamptz NOT NULL DEFAULT now(),
        updated_at timestamptz NOT NULL DEFAULT now(),
        UNIQUE (id, workspace_id),
        UNIQUE (workspace_id, name)
      );
      CREATE TABLE IF NOT EXISTS access_group_assignments (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        workspace_id uuid NOT NULL,
        access_group_id uuid NOT NULL,
        membership_id uuid NOT NULL,
        UNIQUE (access_group_id, membership_id),
        FOREIGN KEY (access_group_id, workspace_id) REFERENCES access_groups (id, workspace_id) ON DELETE CASCADE,
        FOREIGN KEY (membership_id, workspace_id) REFERENCES memberships (id, workspace_id) ON DELETE CASCADE
      );
      CREATE INDEX IF NOT EXISTS access_group_assignments_membership_idx ON access_group_assignments (membership_id);
    SQL
  end

  def down
    drop_table :access_group_assignments
    drop_table :access_groups
    remove_index :memberships, name: :memberships_id_workspace_key
    remove_column :memberships, :group_managed
    remove_column :users, :server_admin
  end
end

# GLOSSARY: AddWorkspaceAccessGroups
#   up    Adds workspace-scoped group assignments and server admin identity.
#   down  Removes the group data and flags.
