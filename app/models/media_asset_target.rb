# frozen_string_literal: true

# A platform (addon ID) a modified version was made for (design
# specifications/02, Index of modified versions; 08, media_asset_targets).
class MediaAssetTarget < ApplicationRecord
  self.primary_key = %i[media_asset_id plugin_id]

  belongs_to :media_asset
  belongs_to :workspace
  belongs_to :plugin, primary_key: :plugin_id

  # Records that `asset` was used for `plugin_id`; once per pair.
  def self.record!(asset, plugin_id)
    insert_all([{ media_asset_id: asset.id, workspace_id: asset.workspace_id, plugin_id: plugin_id }],
               unique_by: %i[media_asset_id plugin_id])
  end
end

#
# ============================================================================
# GLOSSARY: MediaAssetTarget
# ============================================================================
#
# MediaAssetTarget (this file)
#   Associations              belongs_to :media_asset, belongs_to :workspace, belongs_to :plugin
#   self.record!(asset, plugin_id)  Records that `asset` was used for `plugin_id`; once per pair.
