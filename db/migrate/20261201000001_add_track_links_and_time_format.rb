# frozen_string_literal: true

# Schema 1.5 (design specifications/08, Changes in 1.5): whether a
# platform's copy of a post uses tracked links (11-1), and each person's
# time format (11-6). Databases created from 0001_core_schema.sql at 1.5
# already have both columns.
class AddTrackLinksAndTimeFormat < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      ALTER TABLE post_targets ADD COLUMN IF NOT EXISTS track_links boolean NOT NULL DEFAULT true;
      ALTER TABLE users ADD COLUMN IF NOT EXISTS time_format text NOT NULL DEFAULT '24h'
        CHECK (time_format IN ('24h', '12h'));
    SQL
  end

  def down
    remove_column :users, :time_format, if_exists: true
    remove_column :post_targets, :track_links, if_exists: true
  end
end
