# frozen_string_literal: true

class PostTargetMedia < ApplicationRecord
  self.table_name = "post_target_media"

  belongs_to :post_target, inverse_of: :post_target_media
  belongs_to :media_asset

  # Something uses this media again: clear any garbage-collection mark (11-5).
  after_create { MediaAsset.where(id: media_asset_id).where.not(gc_marked_at: nil).update_all(gc_marked_at: nil) }

  validates :position, inclusion: { in: 0..19 }
  validates :alt_text, length: { maximum: 5000 }
end

#
# ============================================================================
# GLOSSARY: PostTargetMedia
# ============================================================================
#
# PostTargetMedia (this file)
#   Associations              belongs_to :post_target, belongs_to :media_asset
