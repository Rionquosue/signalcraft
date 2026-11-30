# frozen_string_literal: true

class MediaChunk < ApplicationRecord
  self.primary_key = %i[media_asset_id seq]

  belongs_to :media_asset
end

#
# ============================================================================
# GLOSSARY: MediaChunk
# ============================================================================
#
# MediaChunk (this file)
#   Associations              belongs_to :media_asset
