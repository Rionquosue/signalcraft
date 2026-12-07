# frozen_string_literal: true

class AddPublicationFingerprints < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS published_fingerprints (
        publish_attempt_id uuid PRIMARY KEY REFERENCES publish_attempts ON DELETE CASCADE,
        workspace_id uuid NOT NULL REFERENCES workspaces ON DELETE CASCADE,
        social_account_id uuid NOT NULL REFERENCES social_accounts ON DELETE CASCADE,
        plugin_id text NOT NULL REFERENCES plugins(plugin_id),
        text_digest text,
        media_hashes text[] NOT NULL DEFAULT '{}'
      );
      CREATE INDEX IF NOT EXISTS published_fingerprints_scope ON published_fingerprints (workspace_id, plugin_id, text_digest);
      CREATE INDEX IF NOT EXISTS published_fingerprints_media ON published_fingerprints USING gin (media_hashes);

      CREATE TABLE IF NOT EXISTS media_fingerprints (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        workspace_id uuid NOT NULL REFERENCES workspaces ON DELETE CASCADE,
        sha256 text NOT NULL CHECK (length(sha256) = 64),
        media_kind text NOT NULL CHECK (media_kind IN ('image', 'video')),
        descriptor jsonb NOT NULL,
        similar_hashes text[] NOT NULL DEFAULT '{}',
        created_at timestamptz NOT NULL DEFAULT now(),
        UNIQUE (workspace_id, sha256)
      );
      CREATE INDEX IF NOT EXISTS media_fingerprints_candidates ON media_fingerprints (workspace_id, media_kind, created_at DESC);
      CREATE INDEX IF NOT EXISTS media_fingerprints_similar ON media_fingerprints USING gin (similar_hashes);
    SQL
  end

  def down
    drop_table :media_fingerprints
    drop_table :published_fingerprints
  end
end

# GLOSSARY: AddPublicationFingerprints
#   up    Adds local publication and perceptual fingerprint indexes.
#   down  Removes the derived indexes.
