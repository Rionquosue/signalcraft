# frozen_string_literal: true

# Schema 1.4 (design specifications/08, Changes in 1.4): media files move to
# the pooled media library (02, Media library). Adds each index row's file
# path and missing marker, and the platforms each modified version was made
# for. Media stored only as database chunks has no library file; it is
# expired and its chunks are removed (the owner chose not to migrate it).
# Databases created from 0001_core_schema.sql at 1.4 already have all of this.
class AddMediaLibrary < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      ALTER TABLE media_assets
        ADD COLUMN IF NOT EXISTS library_path text CHECK (length(library_path) BETWEEN 1 AND 1024
          AND left(library_path, 1) NOT IN ('/', '.')
          AND library_path !~ '(^|/)\\.\\.(/|$)'),
        ADD COLUMN IF NOT EXISTS missing_at timestamptz;

      UPDATE media_assets SET state = 'expired', updated_at = now()
      WHERE library_path IS NULL AND state IN ('uploaded', 'validating', 'ready');
      DELETE FROM media_chunks c USING media_assets a
      WHERE a.id = c.media_asset_id AND a.state <> 'uploading';

      DO $$ BEGIN
        IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'media_assets_ready_has_file') THEN
          ALTER TABLE media_assets ADD CONSTRAINT media_assets_ready_has_file
            CHECK (state <> 'ready' OR library_path IS NOT NULL);
        END IF;
      END $$;
      CREATE INDEX IF NOT EXISTS media_assets_library_path_idx ON media_assets (library_path) WHERE library_path IS NOT NULL;

      CREATE TABLE IF NOT EXISTS media_asset_targets (
        media_asset_id uuid NOT NULL,
        workspace_id   uuid NOT NULL,
        plugin_id      text NOT NULL REFERENCES plugins ON DELETE CASCADE,
        created_at     timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (media_asset_id, plugin_id),
        FOREIGN KEY (media_asset_id, workspace_id) REFERENCES media_assets (id, workspace_id) ON DELETE CASCADE
      );
    SQL
  end

  def down
    drop_table :media_asset_targets, if_exists: true
    execute "ALTER TABLE media_assets DROP CONSTRAINT IF EXISTS media_assets_ready_has_file"
    remove_index :media_assets, name: :media_assets_library_path_idx, if_exists: true
    remove_column :media_assets, :missing_at, if_exists: true
    remove_column :media_assets, :library_path, if_exists: true
  end
end
